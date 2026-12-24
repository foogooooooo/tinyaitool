import AppKit

/// 一次框选：把鼠标键盘操作变成选区，再把选区交给各块屏幕的视图。
/// 不知道窗口、权限、截屏这些事，所以演示时可以用假画面驱动。
@MainActor
final class ScreenshotSession: ScreenshotInput {
    enum End {
        case picked(screen: Int, rect: PixelRect, app: String?)
        case cancelled
    }

    struct Pane {
        var view: ScreenshotOverlayView
        /// 各窗口在这块屏幕上的位置，与 `windows` 一一对应
        var rects: [PixelRect?]
        var space: ScreenSpace { view.space }
    }

    private let panes: [Pane]
    private let windows: [WindowInfo]
    private var radii: [CGWindowID: CGFloat] = [:]
    private var active: Int
    private var machine: SelectionMachine
    private var hovered: Hover?
    private var preferredSide = LoupeSide()
    private(set) var isOver = false

    /// 方向键微调后把系统光标挪到同一个像素
    var warpCursor: ((CGPoint) -> Void)?
    /// 去量某个窗口的真实圆角
    var probeRadius: ((CGWindowID, _ scale: CGFloat) async -> CGFloat?)?
    var onEnd: ((End) -> Void)?
    private(set) var lastActivity = CACurrentMediaTime()

    private enum Hover: Equatable {
        case window(Int)
        case screen
    }

    init(panes: [Pane], windows: [WindowInfo], pointer: CGPoint) {
        self.panes = panes
        self.windows = windows
        active = ScreenSpace.index(containing: pointer, in: panes.map(\.space)) ?? 0
        let space = panes[active].space
        machine = SelectionMachine(size: space.size, scale: space.scale, pointer: space.pixel(at: pointer))
        for p in panes { p.view.input = self }
    }

    func begin() {
        for p in panes { p.view.appear() }
        panes[active].view.showHint()
        refresh()
    }

    // MARK: 输入

    func pointerMoved(to p: CGPoint) {
        guard !isOver else { return }
        lastActivity = CACurrentMediaTime()
        // 按下之后锁定在起手的那块屏幕，拖出去就贴着边
        if machine.phase == .hovering, let i = ScreenSpace.index(containing: p, in: panes.map(\.space)), i != active {
            panes[active].view.setHighlight(nil, radius: 0)
            panes[active].view.setPointer(nil)
            panes[active].view.hideHint()
            hovered = nil
            active = i
            let square = machine.isSquare
            machine = SelectionMachine(size: space.size, scale: space.scale, pointer: space.pixel(at: p))
            machine.isSquare = square
        }
        advance { $0.move(to: space.pixel(at: p)) }
    }

    func pointerPressed(at p: CGPoint) {
        guard !isOver else { return }
        pointerMoved(to: p)
        machine.press()
    }

    func pointerReleased(at p: CGPoint) {
        guard !isOver else { return }
        // 平移时松手，或者夹在屏幕边上时，松手位置同样走一遍移动逻辑
        advance { $0.move(to: space.pixel(at: p)) }
        switch machine.release() {
        case .ignored: break
        case .click: confirmHover()
        case .selection(let r): finish(r, app: appName(for: r))
        case .misfire: returnToHover()
        }
    }

    func cancelRequested() {
        guard !isOver else { return }
        end(.cancelled)
    }

    func confirmRequested() {
        guard !isOver, machine.phase == .hovering else { return }
        confirmHover()
    }

    func nudged(dx: Int, dy: Int) {
        guard !isOver else { return }
        lastActivity = CACurrentMediaTime()
        advance { $0.nudge(dx: dx, dy: dy) }
        warpCursor?(space.cocoaPoint(centerOf: machine.pointer))
    }

    func panChanged(_ on: Bool) {
        guard !isOver else { return }
        machine.setPanning(on)
    }

    func squareChanged(_ on: Bool) {
        guard !isOver, machine.isSquare != on else { return }
        machine.isSquare = on
        refresh()
    }

    // MARK: 状态

    private var space: ScreenSpace { panes[active].space }
    private var view: ScreenshotOverlayView { panes[active].view }

    private func advance(_ step: (inout SelectionMachine) -> Void) {
        let wasDragging = machine.phase == .dragging
        step(&machine)
        if machine.phase == .dragging, !wasDragging {
            // 开始拖：窗口高亮淡掉，提示收起
            hovered = nil
            view.setHighlight(nil, radius: 0)
            for p in panes { p.view.hideHint() }
        }
        refresh()
    }

    private func refresh() {
        if let r = machine.selection {
            // 平移时选区整个跟着走，方向不变，放大镜不用换边
            if !machine.isPanning {
                preferredSide = LoupeMath.preferredSide(anchor: machine.anchor, head: machine.head, scale: space.scale,
                                                        current: preferredSide)
            }
            view.setPointer(machine.pointer, preferred: preferredSide, selection: r, label: r.size)
            view.setSelection(r)
            return
        }
        if machine.phase == .hovering { preferredSide = .init() }
        updateHover()
        view.setPointer(machine.pointer, preferred: preferredSide, label: hoverRect.size)
    }

    private func updateHover(fresh: Bool = false) {
        // 按下但还没拖动时不换窗口，单击截的就是按下时亮着的那个
        guard machine.phase == .hovering || hovered == nil else { return }
        let next: Hover = WindowPicking.topmost(at: machine.pointer, in: panes[active].rects).map { .window($0) } ?? .screen
        guard next != hovered || fresh else { return }
        hovered = next
        view.setHighlight(hoverRect, radius: hoverRadius, fresh: fresh)
        if case .window(let i) = next { measureRadius(of: windows[i]) }
    }

    private var hoverRect: PixelRect {
        if case .window(let i) = hovered, let r = panes[active].rects[i] { return r }
        return space.size.bounds
    }

    private var hoverRadius: CGFloat {
        guard case .window(let i) = hovered, hoverRect != space.size.bounds else { return 0 }
        return radii[windows[i].id] ?? CornerProbe.defaultRadius
    }

    private func measureRadius(of w: WindowInfo) {
        guard let probeRadius, radii[w.id] == nil, hoverRect != space.size.bounds else { return }
        let scale = space.scale
        Task { [weak self] in
            guard let r = await probeRadius(w.id, scale), let self, !self.isOver else { return }
            self.radii[w.id] = r
            if case .window(let i) = self.hovered, self.windows[i].id == w.id { self.view.setHighlightRadius(self.hoverRadius) }
        }
    }

    private func returnToHover() {
        view.setSelection(nil)
        hovered = nil
        updateHover(fresh: true)
        refresh()
    }

    private func appName(for r: PixelRect) -> String? {
        WindowPicking.topmost(at: r.center, in: panes[active].rects).flatMap { windows[$0].app }
    }

    private func confirmHover() {
        var app: String?
        if case .window(let i) = hovered { app = windows[i].app }
        let radius = hoverRadius
        finish(hoverRect, app: app, radius: radius)
    }

    private func finish(_ r: PixelRect, app: String?, radius: CGFloat = 0) {
        view.flash(r, radius: radius)
        end(.picked(screen: active, rect: r, app: app))
    }

    private func end(_ e: End) {
        isOver = true
        for p in panes {
            p.view.input = nil
            p.view.hideHint()
        }
        let done = onEnd
        onEnd = nil
        done?(e)
    }

    /// 外部原因收场（锁屏、换空间、屏幕变化）
    func abort() { cancelRequested() }

    func dissolve() { for p in panes { p.view.dissolve() } }
}
