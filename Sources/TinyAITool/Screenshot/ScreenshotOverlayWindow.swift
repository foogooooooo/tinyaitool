import AppKit

/// 盖住一整块屏幕的透明面板：不激活本 App，但能收键盘
final class ScreenshotOverlayWindow: NSPanel {
    private let takesKeyboard: Bool

    init(frame: CGRect, content: NSView, level: NSWindow.Level, isInteractive: Bool) {
        takesKeyboard = isInteractive
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        self.level = level
        // 跟着到任何空间，包括别的 App 的全屏空间
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        // 透明底：万一画面还没贴上，露出的是真实屏幕，不会闪黑
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        isMovable = false
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = !isInteractive
        contentView = content
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { takesKeyboard }
    override var canBecomeMain: Bool { false }
    /// 系统默认会把窗口压到菜单栏下面
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// 遮罩窗口的唯一登记处。遮罩盖住整个屏幕，绝不能留在上面，所以只要还有窗口在，看门狗就每秒查一次
@MainActor
enum OverlayRegistry {
    private static var windows: [ScreenshotOverlayWindow] = []
    private static var watchdog: Timer?
    /// 淡出中的窗口最晚这时必须消失
    private static var deadline: CFTimeInterval = .infinity
    /// 流程是否还在进行；由 ScreenshotController 提供
    static var isSessionAlive: () -> Bool = { false }
    static var onTick: () -> Void = {}

    static var count: Int { windows.count }

    static func add(_ w: ScreenshotOverlayWindow) {
        windows.append(w)
        deadline = .infinity
        guard watchdog == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { inspect() } }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    /// 淡出放完之后关掉
    static func close(after delay: TimeInterval) {
        let closing = windows
        for w in closing {
            w.ignoresMouseEvents = true
            // 验收时遮罩压在壁纸下面，不能升上来
            if w.level > ScreenshotController.fadingLevel { w.level = ScreenshotController.fadingLevel }
        }
        deadline = CACurrentMediaTime() + delay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { remove(closing) }
    }

    static func purge() { remove(windows) }

    private static func remove(_ list: [ScreenshotOverlayWindow]) {
        for w in list {
            w.orderOut(nil)
            w.contentView = nil
            w.close()
        }
        windows.removeAll { w in list.contains { $0 === w } }
        if windows.isEmpty {
            watchdog?.invalidate()
            watchdog = nil
        }
    }

    private static func inspect() {
        if isSessionAlive() { onTick() } else if CACurrentMediaTime() > deadline || deadline == .infinity { purge() }
    }
}
