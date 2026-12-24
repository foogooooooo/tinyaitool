import AppKit
import ScreenCaptureKit

struct ScreenshotResult {
    /// sRGB，可以直接编码给模型
    var image: CGImage
    /// 选区在屏幕上的位置（Cocoa 全局坐标，左下为原点），飞入动画用
    var screenRect: CGRect
    /// 截到的窗口所属 App；自由框选时是选区中心所在窗口的 App
    var sourceApp: String?
    private var encoded: Data?

    init(image: CGImage, pngData: Data? = nil, screenRect: CGRect, sourceApp: String?) {
        self.image = image
        self.screenRect = screenRect
        self.sourceApp = sourceApp
        encoded = pngData
    }

    /// 用到时才编码，截图不等它。整屏约 100ms，别在主线程取
    var pngData: Data { encoded ?? FrozenFrame.png(image) ?? Data() }
}

enum ScreenshotOutcome {
    case captured(ScreenshotResult)
    case cancelled
    /// 没权限或系统截图失败，附给用户看的说明
    case failed(String)
}

/// 自己的选区界面：先定住每块屏幕的画面，再在上面选。
///
/// 返回时机：`capture()` 在界面**开始淡出**时就返回（淡出还剩约 150ms），后续动画可以直接接上。
/// 淡出时遮罩降到 `fadingLevel`（刚好盖住菜单栏），浮窗比它高一级，马上就能露在上面，飞入动画不会被挡住。
@MainActor
final class ScreenshotController {
    static let shared = ScreenshotController()
    nonisolated static let overlayLevel = NSWindow.Level.screenSaver
    static let fadingLevel = NSWindow.Level.statusBar
    /// 没人动超过这么久就自动取消，避免遮罩一直挂着
    private static let idleLimit: TimeInterval = 180

    private(set) var isActive = false
    private var session: ScreenshotSession?
    /// 上一次从调用到界面出现的耗时
    private(set) var lastTimings = Timings()

    struct Timings {
        var freeze = 0.0
        var present = 0.0
        var finish = 0.0
    }

    /// 一次流程的外部条件。验收时换成「只截自己、压在壁纸下面」，走的仍是同一套代码
    struct Conditions {
        var scope = ScreenFreezer.Scope.everythingButSelf
        var level = ScreenshotController.overlayLevel
        var isInteractive = true
        var pointer: CGPoint?
        /// 验收时用来代替系统窗口列表
        var windows: [WindowInfo]?
        var onSession: ((ScreenshotSession) -> Void)?
    }

    /// 提前向系统问好屏幕列表、备好界面，真正截图时更快。可在启动后、菜单打开时调用；没权限时什么都不做
    func prewarm() {
        guard !AppEnvironment.isDemo, !AppEnvironment.isRunningTests, CGPreflightScreenCaptureAccess() else { return }
        ScreenFreezer.prewarm()
        ScreenshotOverlayView.prewarm()
    }

    func capture() async -> ScreenshotOutcome {
        // 演示和测试时绝不碰用户的屏幕
        guard !AppEnvironment.isDemo, !AppEnvironment.isRunningTests else { return .cancelled }
        guard !isActive else { return .cancelled }
        guard CGPreflightScreenCaptureAccess() else { return .failed(Self.permissionMessage) }
        return await run(.init())
    }

    static let permissionMessage = "需要「屏幕录制」权限才能截图。在系统设置的「隐私与安全性」里允许 TinyAITool，再重新打开它。"

    static func message(for error: Error) -> String {
        if let e = error as? SCStreamError, e.code == .userDeclined { return permissionMessage }
        switch error {
        case FreezeError.timeout: return "系统截屏没有响应，请再试一次。"
        case FreezeError.noDisplay: return "没找到可以截取的屏幕，请再试一次。"
        default: return "没能截下屏幕，请再试一次。"
        }
    }

    func run(_ conditions: Conditions) async -> ScreenshotOutcome {
        guard !isActive else { return .cancelled }
        isActive = true
        // 上一次还在淡出就立刻清掉，不能拍进来，也不能叠两层
        OverlayRegistry.purge()
        let start = CACurrentMediaTime()
        let layout = ScreenLayout.current()
        let interruption = Interruption(layout: layout, watchesKeyboard: conditions.isInteractive)
        defer {
            isActive = false
            session = nil
            interruption.stop()
        }

        let frames: [FrozenFrame]
        let windows: [WindowInfo]
        do {
            async let list = Self.windowList(layout, given: conditions.windows)
            frames = try await ScreenFreezer.freeze(layout, scope: conditions.scope)
            windows = await list
        } catch {
            ScreenFreezer.invalidate()
            return .failed(Self.message(for: error))
        }
        lastTimings.freeze = CACurrentMediaTime() - start
        // 定住画面的这几十毫秒里锁屏、换空间、拔屏幕了：画面已经对不上，作罢
        guard !interruption.happened else { return .cancelled }

        let end = await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<ScreenshotSession.End, Never>) in
                present(layout: layout, frames: frames, windows: windows, conditions: conditions, interruption: interruption) {
                    c.resume(returning: $0)
                }
                lastTimings.present = CACurrentMediaTime() - start
            }
        } onCancel: {
            Task { @MainActor in self.session?.abort() }
        }
        return await wrapUp(end, layout: layout, frames: frames, interruption: interruption)
    }

    private static func windowList(_ layout: ScreenLayout, given: [WindowInfo]?) async -> [WindowInfo] {
        if let given { return given }
        let height = layout.primaryHeight, screens = layout.items.map(\.space.frame)
        let pid = ProcessInfo.processInfo.processIdentifier
        return await Task.detached(priority: .userInitiated) {
            WindowPicking.selectable(WindowCatalog.snapshot(primaryHeight: height), screens: screens, ownPID: pid)
        }.value
    }

    private func present(layout: ScreenLayout, frames: [FrozenFrame], windows: [WindowInfo], conditions: Conditions,
                         interruption: Interruption, onEnd: @escaping (ScreenshotSession.End) -> Void) {
        var panes: [ScreenshotSession.Pane] = []
        var overlays: [ScreenshotOverlayWindow] = []
        for (item, frame) in zip(layout.items, frames) {
            let view = ScreenshotOverlayView(space: item.space, frozen: frame, topInset: item.topInset,
                                             usesSystemCursor: conditions.isInteractive)
            overlays.append(ScreenshotOverlayWindow(frame: item.space.frame, content: view, level: conditions.level,
                                                    isInteractive: conditions.isInteractive))
            panes.append(.init(view: view, rects: windows.map { item.space.pixelRect(fromCocoa: $0.frame) }))
        }
        let pointer = conditions.pointer ?? NSEvent.mouseLocation
        let session = ScreenshotSession(panes: panes, windows: windows, pointer: pointer)
        self.session = session
        session.onEnd = onEnd
        let probe = CornerProbe()
        session.probeRadius = { await probe.radius(of: $0, scale: $1) }
        if conditions.isInteractive {
            session.warpCursor = { p in
                CGWarpMouseCursorPosition(ScreenSpace.cgPoint(fromCocoa: p, primaryHeight: layout.primaryHeight))
                // 挪完光标系统会忽略鼠标 0.25 秒，立刻恢复
                CGAssociateMouseAndMouseCursorPosition(1)
            }
        }
        interruption.onHappen = { [weak session] in session?.abort() }
        OverlayRegistry.isSessionAlive = { [weak self] in self?.isActive ?? false }
        OverlayRegistry.onTick = { [weak session] in
            if let session, CACurrentMediaTime() - session.lastActivity > Self.idleLimit { session.abort() }
        }

        // 画面先贴好再露面，露面的那一帧和真实屏幕一模一样，随后才开始压暗
        overlays.forEach { $0.contentView?.layoutSubtreeIfNeeded() }
        CATransaction.flush()
        for w in overlays {
            OverlayRegistry.add(w)
            w.orderFrontRegardless()
        }
        if conditions.isInteractive {
            let active = ScreenSpace.index(containing: pointer, in: layout.items.map(\.space)) ?? 0
            overlays[active].makeKey()
            overlays[active].makeFirstResponder(panes[active].view)
            panes[active].view.useCrosshair()
        }
        session.begin()
        conditions.onSession?(session)
    }

    private func wrapUp(_ end: ScreenshotSession.End, layout: ScreenLayout, frames: [FrozenFrame], interruption: Interruption) async -> ScreenshotOutcome {
        // 锁屏、换空间这些情况不放动画，直接撤
        func leave() {
            if interruption.happened {
                OverlayRegistry.purge()
            } else {
                session?.dissolve()
                OverlayRegistry.close(after: ScreenshotStyle.fadeOut + 0.03)
            }
            NSCursor.arrow.set()
        }

        guard case .picked(let i, let rect, let app) = end else {
            leave()
            return .cancelled
        }
        let start = CACurrentMediaTime()
        let frame = frames[i]
        async let output = Task.detached(priority: .userInitiated) { frame.crop(rect) }.value
        try? await Task.sleep(for: .seconds(ScreenshotStyle.flash))
        let cropped = await output
        lastTimings.finish = CACurrentMediaTime() - start
        leave()
        guard let cropped else { return .failed("这张截图没能取出来，请再试一次。") }
        return .captured(.init(image: cropped, screenRect: layout.items[i].space.cocoaRect(rect), sourceApp: app))
    }
}

/// 盯着会让定住的画面失效的事：屏幕增减或改分辨率、切换空间、锁屏、睡眠、切换用户
@MainActor
private final class Interruption {
    private(set) var happened = false
    var onHappen: (() -> Void)?
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var keyMonitor: Any?

    init(layout: ScreenLayout, watchesKeyboard: Bool) {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification] {
            watch(workspace, name) { [weak self] in self?.trip() }
        }
        watch(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")) { [weak self] in self?.trip() }
        watch(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in
            ScreenFreezer.invalidate()
            if !ScreenLayout.current().isSameGeometry(as: layout) { self?.trip() }
        }
        // 键盘焦点万一不在我们这边，Esc 也要管用（有辅助功能权限时才收得到）
        guard watchesKeyboard else { return }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53 { MainActor.assumeIsolated { self?.onHappen?() } }
        }
    }

    private func watch(_ center: NotificationCenter, _ name: Notification.Name, _ body: @escaping @MainActor () -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { body() } }
        tokens.append((center, token))
    }

    private func trip() {
        guard !happened else { return }
        happened = true
        onHappen?()
    }

    func stop() {
        onHappen = nil
        tokens.forEach { $0.0.removeObserver($0.1) }
        tokens = []
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}
