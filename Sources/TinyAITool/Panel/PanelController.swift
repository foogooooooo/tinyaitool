import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// 舞台窗口：和屏幕一样大、全透明、不激活本 App 但能接键盘。
final class StageWindow: NSPanel {
    var onKeyEquivalent: ((NSEvent) -> Bool)?
    var onFlagsChanged: ((NSEvent.ModifierFlags) -> Void)?
    var onCancel: (() -> Void)?

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        level = .statusBar + 1
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// 不让系统把窗口从菜单栏上推下来
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKeyEquivalent?(event) == true { return true }
        // 本 App 没有激活时主菜单不一定收得到，编辑类组合键自己派发
        if event.modifierFlags.intersection([.command, .option, .control]) == .command {
            let shift = event.modifierFlags.contains(.shift)
            let action: Selector? = switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": #selector(NSText.copy(_:))
            case "v": #selector(NSText.paste(_:))
            case "x": #selector(NSText.cut(_:))
            case "a": #selector(NSText.selectAll(_:))
            case "z": shift ? Selector(("redo:")) : Selector(("undo:"))
            default: nil
            }
            if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        onFlagsChanged?(event.modifierFlags)
        super.flagsChanged(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private final class StageHostingView: NSHostingView<PanelStage> {
    var onDrop: (([ImageAttachment]) -> Void)?
    var onDropTargeted: ((Bool) -> Void)?
    /// 舞台坐标里的一点是不是落在面板 / 弹出层上
    var isInsidePanel: ((CGPoint) -> Bool)?
    var onClickOutside: (() -> Void)?

    required init(rootView: PanelStage) {
        super.init(rootView: rootView)
        sizingOptions = []
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        // 投影上那一圈半透明像素也会收到点击，按「点在外面」处理
        let p = convert(event.locationInWindow, from: nil)
        if isInsidePanel?(p) == false { onClickOutside?() } else { super.mouseDown(with: event) }
    }

    // MARK: 拖图片进来

    private func accepts(_ info: NSDraggingInfo) -> Bool {
        let p = convert(info.draggingLocation, from: nil)
        return isInsidePanel?(p) == true
            && info.draggingPasteboard.canReadObject(forClasses: [NSURL.self, NSImage.self], options: [
                .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]
            ])
    }

    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation { draggingUpdated(info) }

    override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
        let ok = accepts(info)
        onDropTargeted?(ok)
        return ok ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onDropTargeted?(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { onDropTargeted?(false) }

    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        onDropTargeted?(false)
        let images = PasteboardImages.read(info.draggingPasteboard)
        guard !images.isEmpty else { return false }
        onDrop?(images)
        return true
    }
}

/// 舞台所在屏幕的几何。演示时换成一块假屏幕。
struct StageGeometry: Equatable {
    /// 舞台窗口的位置（Cocoa 全局坐标）
    var frame: CGRect
    /// 菜单栏高度
    var barHeight: CGFloat
    /// 程序坞等占掉的底部高度
    var bottomInset: CGFloat
    var leftInset: CGFloat = 0
    var rightInset: CGFloat = 0

    init(frame: CGRect, barHeight: CGFloat, bottomInset: CGFloat) {
        self.frame = frame
        self.barHeight = barHeight
        self.bottomInset = bottomInset
    }

    @MainActor init(screen: NSScreen) {
        frame = screen.frame
        let top = screen.frame.maxY - screen.visibleFrame.maxY
        // 菜单栏自动隐藏时 top 为 0，用刘海高度或系统厚度
        barHeight = top > 4 ? top : max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        bottomInset = screen.visibleFrame.minY - screen.frame.minY
        leftInset = screen.visibleFrame.minX - screen.frame.minX
        rightInset = screen.frame.maxX - screen.visibleFrame.maxX
    }

    /// 面板能待的范围（舞台坐标，y 向下）
    var usable: CGRect {
        CGRect(x: leftInset + 10, y: barHeight + 6, width: frame.width - leftInset - rightInset - 20,
               height: frame.height - barHeight - bottomInset - 16)
    }

    func toStage(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - frame.minX, y: frame.maxY - p.y) }
    func toStage(_ r: CGRect) -> CGRect { CGRect(x: r.minX - frame.minX, y: frame.maxY - r.maxY, width: r.width, height: r.height) }
}

/// 面板放在哪。纯计算，可单测。
enum PanelLayout {
    static let gap: CGFloat = 10

    /// 从光标 / 选区旁边出现：优先右下方，放不下就往里收
    static func anchorNear(_ rect: CGRect, width: CGFloat, height: CGFloat, usable: CGRect) -> (centerX: CGFloat, top: CGFloat) {
        var top = rect.maxY + gap
        // 下面放不下、上面放得下 → 放上面
        if top + height > usable.maxY, rect.minY - gap - height >= usable.minY { top = rect.minY - gap - height }
        let centerX = rect.minX + width / 2 - 24
        return (clampX(centerX, width: width, usable: usable), max(usable.minY, min(top, usable.maxY - height)))
    }

    static func clampX(_ centerX: CGFloat, width: CGFloat, usable: CGRect) -> CGFloat {
        guard width < usable.width else { return usable.midX }
        return min(max(centerX, usable.minX + width / 2), usable.maxX - width / 2)
    }

    /// 内容长高时：上沿不动，直到碰到屏幕底，再往上顶
    static func rest(centerX: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat, usable: CGRect) -> ShellSimulation.Rest {
        ShellSimulation.Rest(centerX: centerX, top: max(usable.minY, min(top, usable.maxY - height)), width: width, height: height)
    }
}

@MainActor
final class PanelController {
    enum Placement {
        /// 从顶栏图标掉下来
        case icon
        /// 在这块区域（Cocoa 全局坐标）旁边绽开；nil = 光标处
        case near(CGRect?)
    }

    let context: PanelContext
    private let window: StageWindow
    private let host: StageHostingView
    private var geometry: StageGeometry

    private var session: ChatSession { context.session }
    private var ui: PanelUI { context.ui }
    private var motion: PanelMotion { context.motion }

    /// 上沿想待的位置（内容变高时可能临时被顶上去）
    private var wantedTop: CGFloat = 0
    private var centerX: CGFloat = 0
    private var outsideMonitor: Any?
    private var dragStart: (centerX: CGFloat, top: CGFloat)?
    private var resizeStart: (centerX: CGFloat, width: CGFloat)?
    private var isPickingFiles = false

    /// 图标在屏幕上的位置；nil = 看不见
    var iconFrame: () -> CGRect? = { nil }
    var onOpenSettings: ((MainPage) -> Void)?
    var onScreenshot: (() -> Void)?
    /// 水滴离开 / 回到图标
    var onDrop: (() -> Void)?
    var onAbsorbed: (() -> Void)?
    var onVisibilityChange: ((Bool) -> Void)?
    /// 演示时不抢键盘、不装全局监听
    private let isDemo: Bool

    private(set) var isVisible = false

    init(session: ChatSession, store: ConversationStore, config: ConfigStore, geometry: StageGeometry? = nil) {
        isDemo = AppEnvironment.isDemo
        let g = geometry ?? StageGeometry(screen: NSScreen.main ?? NSScreen.screens[0])
        self.geometry = g
        context = PanelContext(session: session, ui: PanelUI(), motion: PanelMotion(), store: store, config: config)
        window = StageWindow(frame: g.frame)
        host = StageHostingView(rootView: PanelStage(panel: context))
        window.contentView = host
        motion.hostView = host
        ui.width = config.config.panelWidth
        wire()
        observeLayout()
        applyTheme()
        config.observe { [weak self] old, new in
            if old.theme != new.theme { self?.applyTheme() }
        }
    }

    // MARK: - 开合

    /// 点图标：开着就收，收到一半就原地反向打开
    func toggle(_ placement: Placement = .icon) {
        if isVisible { close() } else { show(placement) }
    }

    func show(_ placement: Placement = .icon) {
        if isVisible {
            focusInput()
            return
        }
        isVisible = true
        session.panelWillShow()
        let reversing = motion.phase != .hidden
        if !reversing { place(placement) }
        relayout(animated: false)
        motion.open(from: origin(for: placement), to: currentRest())
        if !reversing, isIcon(placement) { onDrop?() }
        if isDemo {
            DemoHarness.present(window)
        } else {
            window.makeKeyAndOrderFront(nil)
            installOutsideMonitor()
        }
        focusInput()
        onVisibilityChange?(true)
    }

    /// 带着内容打开；面板已经开着就追加进去
    func show(_ content: CapturedContext, placement: Placement) {
        let wasOpen = isVisible
        session.apply(content, panelWasOpen: wasOpen)
        show(placement)
    }

    func close() {
        guard isVisible else { return }
        isVisible = false
        ui.closePopover()
        ui.closeZoom()
        ui.isPinned = false
        ui.isCommandHeld = false
        removeOutsideMonitor()
        session.panelDidHide()
        motion.close()
        // 键盘立刻还给原来的 App，不等动画
        if !isDemo { window.resignKey() }
        onVisibilityChange?(false)
    }

    /// 截图前后临时撤下，不播动画、不算「收起」
    func setTemporarilyHidden(_ hidden: Bool) {
        guard isVisible else { return }
        if hidden {
            removeOutsideMonitor()
            window.orderOut(nil)
        } else {
            window.makeKeyAndOrderFront(nil)
            installOutsideMonitor()
            focusInput()
        }
    }

    func openConversation(id: String) {
        session.openConversation(id: id)
        show(.icon)
    }

    /// 截图：图片从屏幕原位置飞进附件位
    func receive(_ shot: ScreenshotResult) {
        guard let image = ImageAttachment(cgImage: shot.image, source: shot.sourceApp ?? "截图") else {
            ui.show(toast: "这张截图没法读取")
            return
        }
        let wasOpen = isVisible
        session.apply(CapturedContext(images: [image], sourceApp: shot.sourceApp), panelWasOpen: wasOpen)
        let landed = session.attachments.contains { $0.id == image.id }
        if wasOpen { setTemporarilyHidden(false) } else { show(.near(shot.screenRect)) }
        if landed, !Motion.isReduced {
            ui.fly(ImageFlight(id: image.id, image: shot.image, from: geometry.toStage(shot.screenRect)))
        }
    }

    func focusInput() {
        guard !isDemo, let view = context.textView else { return }
        window.makeFirstResponder(view)
    }

    private func isIcon(_ p: Placement) -> Bool { if case .icon = p { true } else { false } }

    // MARK: - 位置

    private func place(_ placement: Placement) {
        let icon = iconFrame()
        let mouse = NSEvent.mouseLocation
        if !isDemo {
            let point: CGPoint = switch placement {
            case .icon: icon.map { CGPoint(x: $0.midX, y: $0.midY) } ?? mouse
            case .near(let r): r.map { CGPoint(x: $0.midX, y: $0.midY) } ?? mouse
            }
            let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
            geometry = StageGeometry(screen: screen)
            if window.frame != geometry.frame { window.setFrame(geometry.frame, display: true) }
        }
        ui.maxHeight = (geometry.usable.height * 0.72).rounded()
        ui.width = min(context.config.config.panelWidth, geometry.usable.width)
        let height = naturalHeight()
        switch placement {
        case .icon:
            let x = icon.map { geometry.toStage($0).midX } ?? geometry.frame.width / 2
            centerX = PanelLayout.clampX(x, width: ui.width, usable: geometry.usable)
            wantedTop = geometry.barHeight + 8
        case .near(let rect):
            let target = geometry.toStage(rect ?? CGRect(x: mouse.x, y: mouse.y, width: 1, height: 1))
            (centerX, wantedTop) = PanelLayout.anchorNear(target, width: ui.width, height: max(height, 180), usable: geometry.usable)
        }
    }

    private func origin(for placement: Placement) -> ShellSimulation.Origin {
        switch placement {
        case .icon:
            let x = iconFrame().map { geometry.toStage($0).midX } ?? geometry.frame.width / 2
            return .menuBar(iconCenterX: x, barBottom: geometry.barHeight)
        case .near(let rect):
            if let rect {
                let r = geometry.toStage(rect)
                return .point(CGPoint(x: min(max(r.midX, 30), geometry.frame.width - 30), y: min(max(r.maxY, 30), geometry.frame.height - 60)))
            }
            return .point(geometry.toStage(NSEvent.mouseLocation))
        }
    }

    // MARK: - 高度跟随内容

    private func naturalHeight() -> CGFloat {
        let footer = ui.footerHeight > 0 ? ui.footerHeight : 128
        return PanelUI.headerHeight + min(ui.messagesHeight, ui.messagesMaxHeight) + footer
    }

    private func currentRest() -> ShellSimulation.Rest {
        PanelLayout.rest(centerX: centerX, top: wantedTop, width: ui.width, height: naturalHeight().rounded(), usable: geometry.usable)
    }

    private func relayout(animated: Bool = true) {
        if !animated { host.layoutSubtreeIfNeeded() }
        motion.setRest(currentRest(), animated: animated && isVisible)
    }

    private func observeLayout() {
        withObservationTracking {
            _ = (ui.footerHeight, ui.messagesHeight, ui.maxHeight)
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.relayout()
                self.observeLayout()
            }
        }
    }

    // MARK: - 接线

    private func applyTheme() {
        guard !isDemo else { return }
        window.appearance = (AppTheme(rawValue: context.config.config.theme) ?? .system).appearance
    }

    private func wire() {
        motion.onHidden = { [weak self] in
            guard let self, !self.isVisible else { return }
            self.window.orderOut(nil)
            self.onAbsorbed?()
        }

        window.onKeyEquivalent = { [weak self] in self?.context.handleKeyEquivalent($0) ?? false }
        window.onCancel = { [weak self] in self?.context.escape() }
        window.onFlagsChanged = { [weak self] flags in
            let held = flags.intersection([.command, .shift, .option, .control]) == .command
            if self?.ui.isCommandHeld != held { self?.ui.isCommandHeld = held }
        }

        host.onDrop = { [weak self] in
            self?.session.addImages($0)
            self?.focusInput()
        }
        host.onDropTargeted = { [weak self] in
            if self?.ui.isDropTarget != $0 { self?.ui.isDropTarget = $0 }
        }
        host.isInsidePanel = { [weak self] p in
            guard let self else { return false }
            if self.ui.zoomed != nil || self.ui.popover != nil { return true }
            return self.motion.shell.rect.insetBy(dx: -2, dy: -2).contains(p)
        }
        host.onClickOutside = { [weak self] in self?.clickedOutside() }

        context.actions = PanelActions(
            close: { [weak self] in self?.close() },
            togglePin: { [weak self] in
                guard let ui = self?.ui else { return }
                withAnimation(Motion.resolve(Motion.slide)) { ui.isPinned.toggle() }
            },
            openSettings: { [weak self] page in
                self?.close()
                self?.onOpenSettings?(page)
            },
            startScreenshot: { [weak self] in self?.onScreenshot?() },
            pickImages: { [weak self] in self?.pickImages() },
            focusInput: { [weak self] in self?.focusInput() },
            dragBegan: { [weak self] in
                guard let self else { return }
                self.dragStart = (self.centerX, self.currentRest().top)
            },
            dragMoved: { [weak self] in self?.drag($0) },
            dragEnded: { [weak self] in self?.endDrag() },
            resizeWidth: { [weak self] in self?.resize($0, $1) },
            resizeEnded: { [weak self] in
                guard let self else { return }
                self.resizeStart = nil
                self.context.config.mutate { $0.panelWidth = Double(self.ui.width) }
            }
        )
    }

    private func clickedOutside() {
        guard !ui.isPinned, !isPickingFiles, isVisible else { return }
        close()
    }

    private func installOutsideMonitor() {
        guard outsideMonitor == nil else { return }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        }
    }

    private func removeOutsideMonitor() {
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        outsideMonitor = nil
    }

    // MARK: - 拖动和改宽度

    private func drag(_ t: CGSize) {
        guard let dragStart else { return }
        centerX = dragStart.centerX + t.width
        wantedTop = max(geometry.barHeight, dragStart.top + t.height)
        if !ui.isPinned, hypot(t.width, t.height) > 24 {
            withAnimation(Motion.resolve(Motion.slide)) { ui.isPinned = true }
        }
        // 跟手：不夹边、不缓动
        motion.setRest(.init(centerX: centerX, top: wantedTop, width: ui.width, height: naturalHeight().rounded()), animated: false)
    }

    private func endDrag() {
        dragStart = nil
        centerX = PanelLayout.clampX(centerX, width: ui.width, usable: geometry.usable)
        let rest = currentRest()
        wantedTop = rest.top
        motion.setRest(rest)
        // 拖走以后收起时缩回自己中间，不再飞回图标
        if ui.isPinned {
            motion.setOrigin(.point(CGPoint(x: rest.centerX, y: rest.top + 40)))
        }
    }

    private func resize(_ edge: HorizontalEdge, _ dx: CGFloat) {
        if resizeStart == nil { resizeStart = (centerX, ui.width) }
        guard let start = resizeStart else { return }
        let limit = min(PanelUI.maxWidth, geometry.usable.width)
        let width = min(limit, max(PanelUI.minWidth, start.width + (edge == .leading ? -dx : dx))).rounded()
        // 对面那条边不动
        centerX = start.centerX + (width - start.width) / 2 * (edge == .leading ? -1 : 1)
        ui.width = width
        relayout(animated: false)
    }

    private func pickImages() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.image]
        open.allowsMultipleSelection = true
        open.message = "选择要提问的图片"
        open.level = window.level + 1
        isPickingFiles = true
        NSApp.activate()
        open.begin { [weak self] response in
            guard let self else { return }
            self.isPickingFiles = false
            if response == .OK { self.session.addImages(open.urls.compactMap(PasteboardImages.load)) }
            self.window.makeKeyAndOrderFront(nil)
            self.focusInput()
        }
    }
}

private func + (level: NSWindow.Level, n: Int) -> NSWindow.Level { NSWindow.Level(level.rawValue + n) }
