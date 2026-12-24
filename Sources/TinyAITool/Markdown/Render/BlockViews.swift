import AppKit
import SwiftUI

/// 文字画布：几段文字的行图层 + 选区底色。段落直接放在块里，代码和表格放在横向滚动区里。
@MainActor
final class TextCanvas: NSView {
    private struct Key: Hashable {
        var unit: Int
        var line: Int
        var tile: Int
    }

    private let context: RenderContext
    private var units: [TextUnit] = []
    private var layers: [Key: LineLayer] = [:]
    private let selectionLayer = QuietShapeLayer()
    private var selection: [Int: Range<Int>] = [:]
    /// 表格的横线
    private var rules: [QuietLayer] = []
    private var ruleRows: [CGFloat] = []
    var reveal: (Int) -> UnitReveal? = { _ in nil }
    private var hover: (unit: Int, link: Int)?

    init(context: RenderContext) {
        self.context = context
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer!.masksToBounds = false
        selectionLayer.zPosition = -1
        layer!.addSublayer(selectionLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    /// 离屏截图（cacheDisplay）和打印走这里；平时由图层自己画
    override func draw(_ dirtyRect: NSRect) { layer?.renderSublayers() }

    func bind(_ layout: BlockLayout) {
        units = layout.units
        if case .table(let t) = layout.body { ruleRows = t.rowTops.count > 2 ? Array(t.rowTops[1..<(t.rowTops.count - 1)]) : Array(t.rowTops.dropFirst().prefix(1)) } else { ruleRows = [] }
        while rules.count > ruleRows.count { rules.removeLast().removeFromSuperlayer() }
        while rules.count < ruleRows.count {
            let l = QuietLayer()
            l.zPosition = -0.5
            layer!.addSublayer(l)
            rules.append(l)
        }
        refreshRules()
    }

    /// 只保留看得见的行
    func sync(visible: CGRect) {
        var keep = Set<Key>()
        for (u, unit) in units.enumerated() {
            let area = CGRect(x: unit.origin.x, y: unit.origin.y, width: max(unit.size.width, 1), height: max(unit.size.height, 1))
            guard area.maxY >= visible.minY, area.minY <= visible.maxY, let first = unit.lineIndex(atY: visible.minY - unit.origin.y) else { continue }
            let shared = reveal(u)
            for k in first..<unit.lines.count {
                let line = unit.lines[k]
                let y = unit.origin.y + line.frame.minY
                if y > visible.maxY { break }
                for t in 0..<LineLayer.tiles(for: line) {
                    let x = unit.origin.x + line.frame.minX + CGFloat(t) * LineLayer.tile
                    if x > visible.maxX || x + LineLayer.tile < visible.minX { continue }
                    let key = Key(unit: u, line: k, tile: t)
                    keep.insert(key)
                    let l = layers[key] ?? {
                        let l = LineLayer()
                        layer!.addSublayer(l)
                        layers[key] = l
                        return l
                    }()
                    l.show(line, tile: t, origin: unit.origin, reveal: shared, context: context)
                    l.hoveredLink = hover?.unit == u ? hover!.link : -1
                }
            }
        }
        for (k, l) in layers where !keep.contains(k) {
            l.removeFromSuperlayer()
            layers[k] = nil
        }
    }

    /// 重画还没淡入完的行
    func tick() {
        for l in layers.values where l.isUnfinished { l.setNeedsDisplay() }
        refreshRules()
    }

    func redraw() {
        for l in layers.values {
            l.contentsScale = context.scale
            l.setNeedsDisplay()
        }
        refreshRules()
        refreshSelection()
    }

    private func refreshRules() {
        guard !ruleRows.isEmpty else { return }
        let columns = max(1, units.count / max(1, rowCount))
        for (k, y) in ruleRows.enumerated() {
            let l = rules[k]
            let f = CGRect(x: 0, y: y - (k == 0 ? 1 : 0.5), width: bounds.width, height: k == 0 ? 1 : 0.5)
            if l.frame != f {
                if context.glidesColumns, l.frame.width > 0 { l.glideWidth(from: l.frame.width, to: f.width) }
                l.frame = f
            }
            l.backgroundColor = k == 0 ? context.palette.lineStrong : context.palette.line
            // 横线跟着它下面那一行一起出现；表头线跟着表头
            let row = k == 0 ? 0 : k + 1
            var p: CGFloat = 1
            for u in (row * columns)..<min(units.count, (row + 1) * columns) where units[u].length > 0 {
                p = reveal(u)?.progress(0, context.now) ?? 1
                break
            }
            l.opacity = Float(p)
        }
    }

    /// 表格行数（含表头）
    var rowCount = 1

    // MARK: 选区

    func select(_ ranges: [Int: Range<Int>]) {
        guard ranges != selection else { return }
        selection = ranges
        refreshSelection()
    }

    private func refreshSelection() {
        guard !selection.isEmpty else {
            selectionLayer.path = nil
            return
        }
        let path = CGMutablePath()
        for (u, r) in selection where u < units.count {
            for rect in BlockLayout.rects(units[u], r) { path.addRect(rect) }
        }
        selectionLayer.path = path
        selectionLayer.fillColor = context.selectionIsActive ? context.palette.selection : context.palette.selectionInactive
    }

    func recolorSelection() { refreshSelection() }

    func hover(unit: Int?, link: Int) {
        hover = unit.map { ($0, link) }
        for (k, l) in layers { l.hoveredLink = k.unit == unit ? link : -1 }
    }

    // MARK: 测试 / 验收用

    var lineLayers: [LineLayer] { Array(layers.values) }
}

extension CALayer {
    /// 把手工加的子图层画进当前 NSGraphicsContext
    func renderSublayers() {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for l in (sublayers ?? []).filter({ $0 is QuietLayer || $0 is QuietShapeLayer }).sorted(by: { $0.zPosition < $1.zPosition }) where !l.isHidden && l.opacity > 0 {
            ctx.saveGState()
            ctx.translateBy(x: l.frame.minX, y: l.frame.minY)
            ctx.translateBy(x: -l.bounds.minX, y: -l.bounds.minY)
            l.render(in: ctx)
            ctx.restoreGState()
        }
    }
}

/// 只管横向的滚动区：竖着滚的手势原样交给外面。
final class HorizontalScrollView: NSScrollView {
    private var passesThrough = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = false
        hasHorizontalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        verticalScrollElasticity = .none
        horizontalScrollElasticity = .automatic
        automaticallyAdjustsContentInsets = false
        usesPredominantAxisScrolling = true
        contentView.drawsBackground = false
        contentView.postsBoundsChangedNotifications = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }

    var overflow: CGFloat { max(0, (documentView?.frame.width ?? 0) - contentView.bounds.width) }

    override func scrollWheel(with event: NSEvent) {
        // 手势开始时定方向，之后（含惯性）不再改
        if event.phase == .began || event.phase == .mayBegin || (event.phase == [] && event.momentumPhase == []) {
            passesThrough = overflow < 1 || abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
        }
        if event.phase == .changed, passesThrough, overflow >= 1, event.scrollingDeltaX != 0, event.scrollingDeltaY == 0 { passesThrough = false }
        if passesThrough { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}

/// 一块内容的视图：装饰（引用竖线、列表标记、代码底、分隔线）+ 文字画布
@MainActor
final class BlockView: NSView {
    let context: RenderContext
    private(set) var layout: BlockLayout
    private(set) var index: Int
    let canvas: TextCanvas
    private var scroll: HorizontalScrollView?
    private let fadeMask = CAGradientLayer()
    private var bars: [QuietShapeLayer] = []
    private let marker = MarkerLayer()
    private var plate: QuietLayer?
    private var title: LineLayer?
    private var titleLine: TextLine?
    private var titleText = ""
    private var copyButton: NSView?
    private var visible: CGRect = .zero
    private var observer: NSObjectProtocol?
    /// 从时间线里取某段文字的淡入进度，-1 = 装饰
    var reveal: (Int, Int) -> UnitReveal? = { _, _ in nil }

    init(_ layout: BlockLayout, index: Int, context: RenderContext, reveal: @escaping (Int, Int) -> UnitReveal?) {
        self.layout = layout
        self.index = index
        self.context = context
        self.reveal = reveal
        canvas = TextCanvas(context: context)
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer!.masksToBounds = false
        canvas.reveal = { [unowned self] u in self.reveal(self.index, u) }
        switch layout.body {
        case .code, .table, .math: makeScroll()
        default: addSubview(canvas)
        }
        update(layout, index: index)
    }

    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func draw(_ dirtyRect: NSRect) { layer?.renderSublayers() }

    /// 空白处的点击交给整篇去处理（跨块选中）
    override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === self || v === canvas && scroll == nil ? nil : v
    }

    private func makeScroll() {
        let s = HorizontalScrollView(frame: .zero)
        s.documentView = canvas
        s.wantsLayer = true
        addSubview(s)
        scroll = s
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: s.contentView, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrolled() }
        }
    }

    var scrollX: CGFloat { scroll?.contentView.bounds.minX ?? 0 }

    private func scrolled() {
        syncCanvas()
        updateFade()
    }

    // MARK: 内容

    /// 同一种块换内容；种类变了由外面重建
    func accepts(_ l: BlockLayout) -> Bool {
        switch (layout.body, l.body) {
        case (.text, .text), (.code, .code), (.table, .table), (.math, .math), (.rule, .rule): true
        default: false
        }
    }

    func update(_ l: BlockLayout, index k: Int) {
        layout = l
        index = k
        let v = l.viewport
        if case .table(let t) = l.body { canvas.rowCount = t.data.rows.count }
        if let scroll {
            if scroll.frame != v { scroll.frame = v }
            let size = CGSize(width: max(l.contentSize.width, v.width), height: v.height)
            let tableWidth = if case .table = l.body { l.contentSize.width } else { size.width }
            let f = CGRect(x: 0, y: 0, width: tableWidth, height: size.height)
            if canvas.frame != f { canvas.frame = f }
            updateFade()
        } else if canvas.frame != v {
            canvas.frame = v
        }
        canvas.bind(l)
        updateDecorations()
    }

    /// r：本块坐标系里看得见的区域
    func setVisible(_ r: CGRect) {
        visible = r
        syncCanvas()
    }

    private func syncCanvas() {
        var r = visible.offsetBy(dx: -layout.viewport.minX, dy: -layout.viewport.minY)
        if let scroll {
            r.origin.x = scroll.contentView.bounds.minX - 200
            r.size.width = scroll.contentView.bounds.width + 400
        }
        canvas.sync(visible: r)
    }

    func tick() {
        canvas.tick()
        updateDecorations()
    }

    func redraw() {
        canvas.redraw()
        marker.setNeedsDisplay()
        title?.setNeedsDisplay()
        updateDecorations()
    }

    // MARK: 装饰

    /// 内容随行淡入平滑长高：每行贡献 行高 × 该行进度。只影响底色和竖线，报给外面的高度一次到位。
    private var revealedHeight: CGFloat {
        guard let u = layout.units.first, let r = reveal(index, 0), !isTable else { return layout.height }
        var missing: CGFloat = 0
        for l in u.lines.reversed() {
            let p = r.progress(l.start, context.now)
            if p >= 1 { break }
            missing += l.frame.height * (1 - p)
        }
        if isCode { missing = min(missing, max(0, u.size.height - context.style.codeLineHeight)) }
        return layout.height - missing
    }

    private var isTable: Bool { if case .table = layout.body { true } else { false } }
    private var isCode: Bool { if case .code = layout.body { true } else { false } }

    private func updateDecorations() {
        let p = reveal(index, -1)?.progress(0, context.now) ?? 1
        let palette = context.palette
        let height = revealedHeight

        // 引用竖线
        var n = 0
        for (k, c) in layout.columns.enumerated() where c.nest.kind == .quote {
            if n == bars.count {
                let b = QuietShapeLayer()
                b.lineWidth = 2
                layer!.addSublayer(b)
                bars.append(b)
            }
            let b = bars[n]
            let above = k < layout.joinsAbove.count && layout.joinsAbove[k], below = k < layout.joinsBelow.count && layout.joinsBelow[k]
            // 和上下块相连的那一头是平的，正好接上；真正的端点是圆的
            let top = above ? -layout.gapAbove : 1.5, bottom = max(top, below ? height : height - 1.5)
            let path = CGMutablePath()
            let r: CGFloat = 1
            path.addRect(CGRect(x: 0, y: top + (above ? 0 : r), width: r * 2, height: max(0, bottom - top - (above ? 0 : r) - (below ? 0 : r))))
            if !above { path.addPath(CGPath(ellipseIn: CGRect(x: 0, y: top, width: r * 2, height: r * 2), transform: nil)) }
            if !below { path.addPath(CGPath(ellipseIn: CGRect(x: 0, y: bottom - r * 2, width: r * 2, height: r * 2), transform: nil)) }
            b.position = CGPoint(x: c.x + 1.5, y: 0)
            b.path = path
            b.fillColor = palette.quoteBar
            b.opacity = Float(p)
            n += 1
        }
        while bars.count > n { bars.removeLast().removeFromSuperlayer() }

        // 列表标记
        let marked = layout.columns.filter { $0.nest.marker != nil }
        if marked.isEmpty { marker.removeFromSuperlayer() } else {
            if marker.superlayer == nil { layer!.addSublayer(marker) }
            marker.show(marked, baseline: layout.firstBaseline, height: context.style.lineHeight, width: layout.indent, context: context)
            marker.opacity = Float(p)
        }

        switch layout.body {
        case .code(let code): updateCode(code, p, height)
        case .rule:
            let l = plate ?? newPlate()
            l.frame = CGRect(x: layout.indent, y: 0, width: layout.viewport.width, height: 1)
            l.backgroundColor = palette.line
            l.opacity = Float(p)
        default: break
        }
    }

    private func newPlate() -> QuietLayer {
        let l = QuietLayer()
        l.zPosition = -1
        layer!.insertSublayer(l, at: 0)
        plate = l
        return l
    }

    private func updateCode(_ code: CodeLayout, _ p: CGFloat, _ height: CGFloat) {
        let l = plate ?? newPlate()
        l.frame = CGRect(x: layout.indent, y: 0, width: layout.viewport.width, height: height)
        l.cornerRadius = Theme.radiusControl
        l.cornerCurve = .continuous
        l.backgroundColor = context.palette.slot
        l.opacity = Float(p)

        let t = title ?? {
            let t = LineLayer()
            layer!.addSublayer(t)
            title = t
            return t
        }()
        if titleLine == nil || titleText != code.title {
            titleText = code.title
            let font = NSFont.systemFont(ofSize: 11.5, weight: .medium) as CTFont
            let ct = CTLineCreateWithAttributedString(NSAttributedString(string: code.title, attributes: [
                .font: font, .mdRole: ColorRole.muted.rawValue,
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ]))
            let w = CGFloat(CTLineGetTypographicBounds(ct, nil, nil, nil))
            titleLine = TextLine(ct: ct, base: 0, start: 0, end: code.title.utf16.count, frame: CGRect(x: 0, y: 0, width: w, height: 18), baseline: 13, width: w)
        }
        t.show(titleLine!, tile: 0, origin: CGPoint(x: layout.indent + CodeLayout.padX, y: 7), reveal: nil, context: context)
        t.opacity = Float(p)

        let size: CGFloat = 24
        let f = CGRect(x: layout.viewport.maxX - size - 5, y: 3, width: size, height: size)
        if let host = copyButton as? CopyHost {
            host.source = code.data
            if host.frame != f { host.frame = f }
        } else {
            let host = CopyHost(source: code.data)
            host.frame = f
            addSubview(host)
            copyButton = host
        }
        copyButton?.alphaValue = p
    }

    /// 横向还有内容时，那一侧边缘淡出
    private func updateFade() {
        guard let scroll else { return }
        let w = scroll.frame.width, x = scrollX, over = layout.contentSize.width - w
        guard over > 1, w > 60 else {
            scroll.layer?.mask = nil
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if scroll.layer?.mask == nil { scroll.layer?.mask = fadeMask }
        let edge = min(22, w / 6) / w
        let left = min(1, max(0, x / 18)), right = min(1, max(0, (over - x) / 18))
        fadeMask.frame = CGRect(x: 0, y: 0, width: w, height: scroll.frame.height)
        fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMask.locations = [0, NSNumber(value: edge), NSNumber(value: 1 - edge), 1]
        fadeMask.colors = [CGColor(gray: 0, alpha: 1 - left), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1 - right)]
        CATransaction.commit()
    }

    var copyControl: NSView? { copyButton }
}

/// 列表标记：圆点、序号、任务框。和首行文字的基线对齐。
private final class MarkerLayer: QuietLayer {
    private var columns: [BlockLayout.Column] = []
    private var baseline: CGFloat = 0
    private var context: RenderContext?

    @MainActor
    func show(_ columns: [BlockLayout.Column], baseline: CGFloat, height: CGFloat, width: CGFloat, context: RenderContext) {
        let f = CGRect(x: 0, y: 0, width: max(1, width), height: max(height, baseline + 8))
        let changed = f != frame || baseline != self.baseline || self.context == nil || contentsScale != context.scale
            || self.columns.map(\.nest) != columns.map(\.nest) || self.columns.map(\.x) != columns.map(\.x)
        guard changed else { return }
        self.columns = columns
        self.baseline = baseline
        self.context = context
        frame = f
        contentsScale = context.scale
        setNeedsDisplay()
    }

    override func draw(in ctx: CGContext) { MainActor.assumeIsolated { paint(ctx) } }

    @MainActor
    private func paint(_ ctx: CGContext) {
        guard let context else { return }
        if contentsAreFlipped() {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        let size = context.style.textSize, u = size / 13.5
        let y = bounds.height - baseline
        ctx.setFillColor(context.palette.marker)
        ctx.setStrokeColor(context.palette.marker)
        for c in columns {
            guard let m = c.nest.marker else { continue }
            let right = c.x + c.width - 5 * u
            switch m {
            case .bullet(let depth):
                let center = CGPoint(x: c.x + 7 * u, y: y + size * 0.345)
                switch depth % 3 {
                case 0:
                    let r = 2.3 * u
                    ctx.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                case 1:
                    let r = 2.1 * u
                    ctx.setLineWidth(1)
                    ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                default:
                    let r = 1.9 * u
                    ctx.fill(CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                }
            case .number(let n, let paren):
                let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(n)\(paren ? ")" : ".")", attributes: [
                    .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
                ]))
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: max(c.x, right - CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))), y: y)
                CTLineDraw(line, ctx)
            case .task(let done):
                let s = (size * 0.96).rounded()
                let box = CGRect(x: c.x + 1.5, y: (y + size * 0.36 - s / 2).rounded(), width: s, height: s)
                let path = CGPath(roundedRect: done ? box : box.insetBy(dx: 0.6, dy: 0.6), cornerWidth: 3.6 * u, cornerHeight: 3.6 * u, transform: nil)
                ctx.addPath(path)
                if done {
                    ctx.setFillColor(context.palette[.accent])
                    ctx.fillPath()
                    ctx.setStrokeColor(CGColor(gray: context.isDark ? 0.12 : 1, alpha: 1))
                    ctx.setLineWidth(1.6 * u)
                    ctx.setLineCap(.round)
                    ctx.setLineJoin(.round)
                    ctx.move(to: CGPoint(x: box.minX + s * 0.26, y: box.midY - s * 0.02))
                    ctx.addLine(to: CGPoint(x: box.minX + s * 0.44, y: box.midY - s * 0.2))
                    ctx.addLine(to: CGPoint(x: box.minX + s * 0.75, y: box.midY + s * 0.2))
                    ctx.strokePath()
                    ctx.setFillColor(context.palette.marker)
                    ctx.setStrokeColor(context.palette.marker)
                } else {
                    ctx.setLineWidth(1.2)
                    ctx.strokePath()
                }
            }
        }
    }
}

// MARK: - 复制按钮

/// 复制后图标变对勾 1.2 秒。演示和测试时写进私有剪贴板，不碰用户的。
@MainActor @Observable
final class CopyModel {
    var data: CodeData
    private(set) var copied = false
    @ObservationIgnored private var reset: Task<Void, Never>?

    init(_ data: CodeData) { self.data = data }

    func copy() {
        let board = MarkdownPasteboard.current
        board.clearContents()
        board.setString(data.source, forType: .string)
        copied = true
        reset?.cancel()
        reset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.copied = false
        }
    }
}

enum MarkdownPasteboard {
    static let isPrivate = AppEnvironment.isDemo || AppEnvironment.isRunningTests
    static var current: NSPasteboard { isPrivate ? NSPasteboard(name: .init("TinyAITool.markdown.demo")) : .general }
}

private struct CodeCopyButton: View {
    let model: CopyModel

    var body: some View {
        GlassIconButton(symbol: model.copied ? "checkmark" : "doc.on.doc", help: model.copied ? "已复制" : "复制代码", isOn: model.copied, size: 24, symbolSize: 11) {
            withAnimation(Motion.resolve(Motion.hoverIn)) { model.copy() }
        }
    }
}

final class CopyHost: NSView {
    let model: CopyModel
    var source: CodeData {
        get { model.data }
        set { model.data = newValue }
    }

    init(source: CodeData) {
        model = CopyModel(source)
        super.init(frame: .zero)
        let host = FirstMouseHost(rootView: CodeCopyButton(model: model))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        host.frame = bounds
        addSubview(host)
    }

    required init?(coder: NSCoder) { fatalError() }
}

private final class FirstMouseHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
