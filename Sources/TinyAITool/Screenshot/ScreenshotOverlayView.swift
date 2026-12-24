import AppKit
import QuartzCore
import SwiftUI

/// 选区界面收到的操作，坐标为 Cocoa 全局
@MainActor
protocol ScreenshotInput: AnyObject {
    func pointerMoved(to p: CGPoint)
    func pointerPressed(at p: CGPoint)
    func pointerReleased(at p: CGPoint)
    func cancelRequested()
    func confirmRequested()
    func nudged(dx: Int, dy: Int)
    func panChanged(_ on: Bool)
    func squareChanged(_ on: Bool)
}

/// 一块屏幕上的选区界面。真实全屏和演示用同一个视图。
///
/// 图层从下到上：定住的画面 → 压暗 → 亮出来的窗口 / 选区（同一张画面的局部，按 contentsRect 取）→ 边线和把手 → 放大镜。
/// 全是现成纹理的贴图，鼠标移动时只改位置，没有任何重画。
@MainActor
final class ScreenshotOverlayView: NSView {
    let space: ScreenSpace
    weak var input: ScreenshotInput?

    private let reducesMotion: Bool
    /// 全部画面所在的图层
    let canvas = NSView()
    private let base = CALayer()
    private let dim = CALayer()
    private let highlight = CALayer()
    private let highlightStroke = CALayer()
    private let selection = CALayer()
    private let selectionFrame = CALayer()
    private let innerLine = CALayer()
    private let outerLine = CALayer()
    private var handles: [CALayer] = []
    private let flash = CALayer()
    private let loupe: Loupe
    private let softwareCursor = CALayer()
    private let usesSystemCursor: Bool

    private let hintModel = ScreenshotHintModel()
    private var hintHost: NSView?
    private var hintTimer: DispatchWorkItem?
    private var topInset: CGFloat = 0

    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    /// 高亮框四条边 + 圆角
    private var edges = (0..<4).map { _ in SpringValue(0, spring: ScreenshotStyle.slide) }
    private var radius = SpringValue(0, spring: ScreenshotStyle.slide)
    private var isHighlighted = false
    private var loupeOffset = [SpringValue(0, spring: ScreenshotStyle.loupeFlip), SpringValue(0, spring: ScreenshotStyle.loupeFlip)]
    private var pointer: PixelPoint?
    private var side: LoupeSide?
    private var isClosing = false

    private var px: CGFloat { 1 / space.scale }

    init(space: ScreenSpace, frozen: FrozenFrame, topInset: CGFloat, reducesMotion: Bool = Motion.isReduced, usesSystemCursor: Bool) {
        self.space = space
        self.reducesMotion = reducesMotion
        self.usesSystemCursor = usesSystemCursor
        loupe = Loupe(frame: frozen, scale: space.scale)
        super.init(frame: CGRect(origin: .zero, size: space.frame.size))
        // 图层自己托管的画布单独放一层子视图，提示胶囊（SwiftUI）放在它上面
        canvas.frame = bounds
        canvas.layer = CALayer()
        canvas.wantsLayer = true
        addSubview(canvas)
        self.topInset = topInset
        buildLayers(frozen)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("框选截图：拖动框选，单击截窗口，Esc 取消")
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: 搭图层

    private func buildLayers(_ frozen: FrozenFrame) {
        let root = canvas.layer!
        root.frame = bounds
        // 增删子图层默认会让整个画面交叉淡化一次
        root.actions = ["sublayers": NSNull()]
        for l in [base, highlight, selection] {
            l.contents = frozen.layerContents
            l.contentsGravity = .resize
            l.contentsScale = space.scale
            l.isOpaque = true
        }
        base.frame = bounds
        dim.frame = bounds
        dim.backgroundColor = NSColor.black.withAlphaComponent(ScreenshotStyle.dim).cgColor
        dim.opacity = 0

        highlight.masksToBounds = true
        highlight.isOpaque = false
        highlight.cornerCurve = .continuous
        highlight.opacity = 0
        highlightStroke.cornerCurve = .continuous
        highlightStroke.borderWidth = ScreenshotStyle.highlightWidth
        highlightStroke.borderColor = ScreenshotStyle.accent.cgColor
        highlightStroke.opacity = 0

        selection.isHidden = true
        selectionFrame.isHidden = true
        innerLine.borderColor = .white
        innerLine.borderWidth = px
        outerLine.borderColor = NSColor.black.withAlphaComponent(0.45).cgColor
        outerLine.borderWidth = px
        // 深色外线 → 把手 → 白线：把手的投影不弄脏白线
        selectionFrame.addSublayer(outerLine)
        for corner in 0..<4 {
            let h = CALayer()
            h.contents = Self.handleTexture(corner: corner, scale: space.scale)
            h.contentsScale = space.scale
            h.bounds = CGRect(x: 0, y: 0, width: Self.handleSide, height: Self.handleSide)
            // 贴图里角尖在正中，锚点就是选区的角
            handles.append(h)
            selectionFrame.addSublayer(h)
        }
        selectionFrame.addSublayer(innerLine)

        flash.backgroundColor = .white
        flash.opacity = 0
        flash.cornerCurve = .continuous

        loupe.root.opacity = 0
        softwareCursor.contents = usesSystemCursor ? nil : CrosshairCursor.texture(scale: space.scale)
        softwareCursor.contentsScale = space.scale
        softwareCursor.bounds = CGRect(x: 0, y: 0, width: CrosshairCursor.side, height: CrosshairCursor.side)
        softwareCursor.isHidden = true

        // 边线和把手整个在选区外面，所以垫在选区画面下面，投影不会渗进内容
        root.sublayers = [base, dim, highlight, highlightStroke, selectionFrame, selection, flash, loupe.root, softwareCursor]
    }

    private static let handleSide: CGFloat = 32

    /// 四角的 L 形把手，贴着边线外侧。corner：0 左上 1 右上 2 左下 3 右下
    private static func handleTexture(corner: Int, scale: CGFloat) -> CGImage? {
        drawTexture(.init(width: handleSide, height: handleSide), scale: scale) { ctx in
            let c = handleSide / 2, arm: CGFloat = 11, thick: CGFloat = 3
            // 先画右上角的形状，再镜像
            ctx.translateBy(x: c, y: c)
            ctx.scaleBy(x: corner % 2 == 1 ? 1 : -1, y: corner < 2 ? 1 : -1)
            let path = CGMutablePath()
            path.addLines(between: [.init(x: thick, y: thick), .init(x: thick, y: thick - arm), .init(x: 0, y: thick - arm),
                                    .init(x: 0, y: 0), .init(x: thick - arm, y: 0), .init(x: thick - arm, y: thick)])
            path.closeSubpath()
            ctx.setShadow(offset: .init(width: 0, height: -0.5 * scale), blur: 2.5 * scale, color: NSColor.black.withAlphaComponent(0.5).cgColor)
            ctx.setFillColor(.white)
            ctx.addPath(path)
            ctx.fillPath()
        }
    }

    private func buildHint() {
        hintModel.reducesMotion = reducesMotion
        let host = NSHostingView(rootView: ScreenshotHint(model: hintModel))
        host.sizingOptions = []
        let size = host.fittingSize, margin = ScreenshotHint.margin
        host.frame = CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: bounds.height - topInset - 12 + margin - size.height,
                            width: size.width, height: size.height)
        addSubview(host)
        hintHost = host
    }

    /// 第一次用 SwiftUI 和画光标要几十毫秒，提前做掉
    static func prewarm() {
        _ = NSHostingView(rootView: ScreenshotHint(model: .init())).fittingSize
        _ = CrosshairCursor.system
    }

    // MARK: 出现与收场

    func appear() {
        dim.fade(to: 1, ScreenshotStyle.dimIn)
    }

    /// 晚一点点再建提示胶囊，不拖慢界面出现的那一帧
    func showHint() {
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isClosing else { return }
            self.buildHint()
            withAnimation(self.reducesMotion ? Motion.reduced : Motion.popIn) { self.hintModel.isVisible = true }
            let hide = DispatchWorkItem { [weak self] in self?.hideHint() }
            self.hintTimer = hide
            DispatchQueue.main.asyncAfter(deadline: .now() + ScreenshotStyle.hintSeconds, execute: hide)
        }
        hintTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    func hideHint() {
        hintTimer?.cancel()
        hintTimer = nil
        guard hintModel.isVisible else { return }
        withAnimation(reducesMotion ? Motion.reduced : Motion.content) { hintModel.isVisible = false }
    }

    /// 选中的地方亮一下
    func flash(_ rect: PixelRect, radius: CGFloat) {
        freeze()
        CALayer.still {
            flash.frame = space.localRect(rect)
            flash.cornerRadius = radius
        }
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [0, 0.26, 0]
        a.keyTimes = [0, 0.4, 1]
        a.timingFunctions = [.init(name: .easeOut), .init(name: .easeIn)]
        a.duration = ScreenshotStyle.flash
        flash.add(a, forKey: "flash")
        for l in [selectionFrame, highlightStroke, loupe.root, softwareCursor] { l.fade(to: 0, ScreenshotStyle.flash) }
    }

    /// 整个界面淡出，露出下面真实的屏幕
    func dissolve() {
        freeze()
        hideHint()
        for l in [selectionFrame, highlightStroke, loupe.root, softwareCursor] { l.fade(to: 0, ScreenshotStyle.flash) }
        canvas.layer?.fade(to: 0, ScreenshotStyle.fadeOut, .easeInEaseOut)
    }

    /// 不再响应后续变化
    private func freeze() {
        isClosing = true
        link?.invalidate()
        link = nil
    }

    // MARK: 状态 → 图层

    /// 亮出某个窗口；nil = 都不亮。`fresh` 为真时原地淡入，不从旧位置滑过来
    func setHighlight(_ rect: PixelRect?, radius r: CGFloat, fresh: Bool = false) {
        guard !isClosing else { return }
        guard let rect else {
            isHighlighted = false
            highlight.fade(to: 0, ScreenshotStyle.highlightOut)
            highlightStroke.fade(to: 0, ScreenshotStyle.highlightOut)
            return
        }
        let f = space.localRect(rect)
        let targets = [f.minX, f.minY, f.maxX, f.maxY]
        let snaps = reducesMotion || fresh || !isHighlighted
        if snaps {
            // 减弱动态效果：换窗口时不滑动，旧的原地淡出、新的原地淡入
            var start: Float?
            if isHighlighted, edges[0].target != targets[0] || edges[1].target != targets[1]
                || edges[2].target != targets[2] || edges[3].target != targets[3] {
                leaveGhost()
                start = 0
            }
            for i in 0..<4 { edges[i].snap(to: targets[i]) }
            radius.snap(to: r)
            CALayer.still { layoutHighlight() }
            if let start {
                highlight.fade(to: 1, ScreenshotStyle.fadeOut, from: start)
                highlightStroke.fade(to: 1, ScreenshotStyle.fadeOut, from: start)
            }
        } else {
            for i in 0..<4 { edges[i].target = targets[i] }
            radius.target = r
            startLink()
        }
        isHighlighted = true
        highlight.fade(to: 1, ScreenshotStyle.highlightIn)
        highlightStroke.fade(to: 1, ScreenshotStyle.highlightIn)
    }

    private func leaveGhost() {
        for l in [highlight, highlightStroke] {
            let g = CALayer()
            g.frame = l.frame
            g.contents = l.contents
            g.contentsRect = l.contentsRect
            g.cornerRadius = l.cornerRadius
            g.cornerCurve = l.cornerCurve
            g.masksToBounds = l.masksToBounds
            g.borderColor = l.borderColor
            g.borderWidth = l.borderWidth
            CATransaction.begin()
            CATransaction.setCompletionBlock { CALayer.still { g.removeFromSuperlayer() } }
            CALayer.still { canvas.layer?.insertSublayer(g, below: highlight) }
            g.fade(to: 0, ScreenshotStyle.fadeOut)
            CATransaction.commit()
        }
    }

    /// 量到了真实圆角
    func setHighlightRadius(_ r: CGFloat) {
        guard !isClosing, isHighlighted, radius.target != r else { return }
        radius.target = r
        if reducesMotion {
            radius.snap(to: r)
            CALayer.still { layoutHighlight() }
        } else {
            startLink()
        }
    }

    private func layoutHighlight() {
        let l = edges[0].value, b = edges[1].value
        let f = CGRect(x: l, y: b, width: max(edges[2].value - l, 1), height: max(edges[3].value - b, 1)).intersection(bounds)
        guard !f.isNull else { return }
        highlight.frame = f
        highlight.contentsRect = CGRect(x: f.minX / bounds.width, y: f.minY / bounds.height,
                                        width: f.width / bounds.width, height: f.height / bounds.height)
        highlight.cornerRadius = max(radius.value, 0)
        highlightStroke.frame = f
        highlightStroke.cornerRadius = max(radius.value, 0)
    }

    /// 先 `setPointer` 再调它：把手要避开光标
    func setSelection(_ rect: PixelRect?) {
        guard !isClosing else { return }
        CALayer.still {
            selection.isHidden = rect == nil
            selectionFrame.isHidden = rect == nil
            guard let rect else { return }
            let f = space.localRect(rect)
            selection.frame = f
            selection.contentsRect = unitContentsRect(rect, in: space.size)
            // 边线画在选区外面，不盖住内容；屏幕边上那一侧自然看不见
            innerLine.frame = f.insetBy(dx: -px, dy: -px)
            outerLine.frame = f.insetBy(dx: -2 * px, dy: -2 * px)
            let corners = [CGPoint(x: f.minX, y: f.maxY), CGPoint(x: f.maxX, y: f.maxY), CGPoint(x: f.minX, y: f.minY), CGPoint(x: f.maxX, y: f.minY)]
            // 选区很小时把手会挤成一团，淡掉
            let visible = Float(min(max((min(f.width, f.height) - 20) / 16, 0), 1))
            let tip = pointer.map { space.localPoint(centerOf: $0) }
            for (h, c) in zip(handles, corners) {
                h.position = c
                // 光标正捏着的那个角让给十字线，不叠把手
                let clear = tip.map { Float(min(max((hypot($0.x - c.x, $0.y - c.y) - 14) / 10, 0), 1)) } ?? 1
                h.opacity = visible * clear
            }
        }
    }

    /// 光标和放大镜；nil = 光标不在这块屏幕上
    func setPointer(_ p: PixelPoint?, preferred: LoupeSide = .init(), selection: PixelRect? = nil, label: PixelSize = .init(width: 0, height: 0)) {
        guard !isClosing else { return }
        guard let p else {
            pointer = nil
            side = nil
            loupe.root.fade(to: 0, ScreenshotStyle.loupeIn)
            CALayer.still { softwareCursor.isHidden = true }
            return
        }
        let first = pointer == nil
        var fadeStart: Float?
        pointer = p
        let block = ScreenshotStyle.loupeBlock, gap = ScreenshotStyle.loupeGap
        let next = LoupeMath.side(pointer: space.localPoint(centerOf: p), bounds: bounds.size, block: block, gap: gap,
                                  preferred: preferred, current: side)
        let o = LoupeMath.offset(for: next, block: block, gap: gap)
        if first || reducesMotion {
            loupeOffset[0].snap(to: o.x)
            loupeOffset[1].snap(to: o.y)
            // 减弱动态效果：换边不滑，在新位置淡入
            if !first, next != side { fadeStart = 0 }
        } else if next != side {
            loupeOffset[0].target = o.x
            loupeOffset[1].target = o.y
            startLink()
        }
        side = next
        CALayer.still {
            layoutLoupe()
            loupe.show(p, selection: selection, size: label)
            if !usesSystemCursor {
                softwareCursor.isHidden = false
                softwareCursor.position = space.localPoint(centerOf: p)
            }
        }
        loupe.root.fade(to: 1, ScreenshotStyle.loupeIn, from: fadeStart)
    }

    var currentLoupeSide: LoupeSide { side ?? .init() }

    private func layoutLoupe() {
        guard let p = pointer else { return }
        // 以像素左下角为基准，静止时镜片正好落在物理像素上
        let corner = space.localRect(.init(x: p.x, y: p.y, width: 1, height: 1)).origin
        func snap(_ v: CGFloat) -> CGFloat { (v * space.scale).rounded() / space.scale }
        let size = loupe.root.bounds.size
        loupe.root.position = CGPoint(x: snap(corner.x + loupeOffset[0].value - size.width / 2) + size.width / 2,
                                      y: snap(corner.y + loupeOffset[1].value - size.height / 2) + size.height / 2)
    }

    // MARK: 弹簧时钟：只在有东西在动时走

    private func startLink() {
        if link == nil {
            let l = displayLink(target: self, selector: #selector(tick(_:)))
            l.preferredFrameRateRange = .init(minimum: 60, maximum: 120, preferred: 120)
            l.add(to: .main, forMode: .common)
            link = l
            lastTick = 0
        } else if link?.isPaused == true {
            link?.isPaused = false
            lastTick = 0
        }
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.targetTimestamp
        let dt = lastTick == 0 ? l.duration : min(now - lastTick, 1 / 30)
        lastTick = now
        if !advance(dt) { l.isPaused = true }
    }

    /// 弹簧走一步，返回还有没有东西在动。离屏渲染时由外部逐帧调用
    @discardableResult
    func advance(_ dt: Double) -> Bool {
        guard !isClosing else { return false }
        for i in 0..<4 { edges[i].step(dt) }
        radius.step(dt)
        for i in 0..<2 { loupeOffset[i].step(dt) }
        CALayer.still {
            layoutHighlight()
            layoutLoupe()
        }
        return !(edges.allSatisfy(\.isSettled) && radius.isSettled && loupeOffset.allSatisfy(\.isSettled))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { freeze() }
    }

    // MARK: 输入

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { input == nil ? nil : self }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        guard input != nil else { return }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate], owner: self))
    }

    override func resetCursorRects() {
        if usesSystemCursor { addCursorRect(bounds, cursor: CrosshairCursor.system) }
    }

    override func cursorUpdate(with event: NSEvent) { useCrosshair() }

    func useCrosshair() {
        if usesSystemCursor, NSCursor.current !== CrosshairCursor.system { CrosshairCursor.system.set() }
    }

    private func location(_ e: NSEvent) -> CGPoint { window?.convertPoint(toScreen: e.locationInWindow) ?? NSEvent.mouseLocation }

    /// 键盘焦点被别的 App 抢走时，用户一碰鼠标就拿回来，保证 Esc 有用
    private func regainKeyboard() {
        guard let window, !window.isKeyWindow, window.canBecomeKey else { return }
        window.makeKey()
        window.makeFirstResponder(self)
    }

    override func mouseEntered(with event: NSEvent) {
        regainKeyboard()
        useCrosshair()
        input?.pointerMoved(to: location(event))
    }

    override func mouseMoved(with event: NSEvent) {
        useCrosshair()
        input?.pointerMoved(to: location(event))
    }

    override func mouseDragged(with event: NSEvent) { input?.pointerMoved(to: location(event)) }

    override func mouseDown(with event: NSEvent) {
        regainKeyboard()
        input?.pointerPressed(at: location(event))
    }

    override func mouseUp(with event: NSEvent) { input?.pointerReleased(at: location(event)) }
    override func rightMouseDown(with event: NSEvent) { input?.cancelRequested() }

    override func keyDown(with event: NSEvent) {
        // 不交给系统：没人处理的键会「咚」一声
        let step = event.modifierFlags.contains(.shift) ? 10 : 1
        switch Int(event.keyCode) {
        case 53: input?.cancelRequested()
        case 49: if !event.isARepeat { input?.panChanged(true) }
        case 36, 76: input?.confirmRequested()
        case 123: input?.nudged(dx: -step, dy: 0)
        case 124: input?.nudged(dx: step, dy: 0)
        case 125: input?.nudged(dx: 0, dy: step)
        case 126: input?.nudged(dx: 0, dy: -step)
        default: break
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { input?.panChanged(false) }
    }

    override func flagsChanged(with event: NSEvent) { input?.squareChanged(event.modifierFlags.contains(.shift)) }
    override func cancelOperation(_ sender: Any?) { input?.cancelRequested() }
}
