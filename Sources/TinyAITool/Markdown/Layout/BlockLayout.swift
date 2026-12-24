import AppKit
import CoreText

/// 一块排好的内容。坐标：y 向下，原点在块左上角。
@MainActor
final class BlockLayout {
    enum Body {
        case text(TextLayout)
        case code(CodeLayout)
        case table(TableLayout)
        case math
        case rule
    }

    /// 一层容器占的竖列：引用竖线或列表标记
    struct Column {
        var nest: Nest
        var x: CGFloat
        var width: CGFloat
    }

    let block: MDBlock
    let body: Body
    let columns: [Column]
    /// 正文左边缩进
    let indent: CGFloat
    let height: CGFloat
    /// 文字画布露出来的区域；画布比它宽就横向滚动
    let viewport: CGRect
    let contentSize: CGSize
    let units: [TextUnit]
    /// 第一行的基线和行高，列表标记对齐用
    let firstBaseline: CGFloat

    /// 在整篇里的位置，由 `MarkdownDocument` 填
    var top: CGFloat = 0
    var gapAbove: CGFloat = 0
    /// 每层容器是否和上 / 下一块是同一个（引用竖线要连起来）
    var joinsAbove: [Bool] = []
    var joinsBelow: [Bool] = []

    var isScrollable: Bool { contentSize.width > viewport.width + 0.5 }
    var hasAdornment: Bool {
        if !columns.isEmpty { return true }
        if case .text = body { return false }
        if case .math = body { return false }
        return true
    }

    init(_ block: MDBlock, width: CGFloat, style: MDStyle, reuse old: BlockLayout? = nil) {
        self.block = block
        var x: CGFloat = 0
        var cols: [Column] = []
        var quoted = false
        for n in block.nest {
            let w: CGFloat
            switch n.kind {
            case .quote:
                w = style.quoteColumn
                quoted = true
            case .bullet: w = style.bulletColumn
            case .task: w = style.orderedColumn - 1
            case .ordered: w = style.orderedColumn + CGFloat(max(0, n.digits - 2)) * style.textSize * 0.62
            }
            cols.append(Column(nest: n, x: x, width: w))
            x += w
        }
        columns = cols
        // 嵌套太深时正文至少留 120pt
        let left = min(x, max(0, width - 120))
        indent = left
        let inner = max(40, width - left)
        let role: ColorRole = quoted ? .secondary : .text

        func textBody(_ t: InlineText, _ spec: TextLayout.Spec) -> TextLayout {
            var previous: TextLayout?
            if let old, old.indent == left, case .text(let l) = old.body { previous = l }
            return TextLayout.make(t, width: inner, spec: spec, style: style, reuse: previous)
        }

        switch block.kind {
        case .paragraph(let t):
            let l = textBody(t, .init(size: style.textSize, lineHeight: style.lineHeight, role: role))
            body = .text(l)
            units = [l.unit]
            let h = max(l.unit.size.height, style.lineHeight)
            viewport = CGRect(x: indent, y: 0, width: inner, height: h)
            contentSize = viewport.size
            height = h
            firstBaseline = l.unit.lines.first?.baseline ?? (style.lineHeight * 0.68).rounded()
        case .heading(let level, let t):
            let l = textBody(t, .init(size: style.headingSize(level), lineHeight: style.headingLineHeight(level),
                                      weight: level <= 2 ? .bold : .semibold, role: level >= 5 ? .secondary : role))
            body = .text(l)
            units = [l.unit]
            viewport = CGRect(x: indent, y: 0, width: inner, height: l.unit.size.height)
            contentSize = viewport.size
            height = l.unit.size.height
            firstBaseline = l.unit.lines.first?.baseline ?? 0
        case .code(let data):
            var previous: CodeLayout?
            if let old, case .code(let l) = old.body { previous = l }
            let l = CodeLayout(data, style: style, reuse: previous)
            body = .code(l)
            units = [l.unit]
            let bodyHeight = max(l.unit.size.height, style.codeLineHeight)
            viewport = CGRect(x: indent, y: CodeLayout.header, width: inner, height: bodyHeight + CodeLayout.padTop + CodeLayout.padBottom)
            contentSize = CGSize(width: l.unit.size.width + CodeLayout.padX * 2, height: viewport.height)
            height = viewport.maxY
            firstBaseline = 19
        case .table(let data):
            var previous: TableLayout?
            if let old, case .table(let l) = old.body { previous = l }
            let l = TableLayout(data, width: inner, role: role, style: style, reuse: previous)
            body = .table(l)
            units = l.units
            viewport = CGRect(x: indent, y: 0, width: inner, height: l.size.height)
            contentSize = l.size
            height = l.size.height
            firstBaseline = l.firstBaseline
        case .math(let source):
            let unit: TextUnit
            if let old, case .math = old.body, old.block.kind == block.kind, old.indent == indent, old.viewport.width == inner {
                unit = old.units[0]
            } else {
                unit = Self.mathUnit(source, width: inner, role: role, style: style)
            }
            body = .math
            units = [unit]
            viewport = CGRect(x: indent, y: 0, width: inner, height: unit.size.height)
            contentSize = unit.size
            height = unit.size.height
            firstBaseline = unit.lines[0].baseline
        case .rule:
            body = .rule
            units = []
            viewport = CGRect(x: indent, y: 0, width: inner, height: 1)
            contentSize = viewport.size
            height = 1
            firstBaseline = 1
        }
    }

    /// 独立公式：放得下就居中，放不下横向滚动。整个公式算一个字，选区和淡入直接复用。
    private static func mathUnit(_ source: String, width: CGFloat, role: ColorRole, style: MDStyle) -> TextUnit {
        let box = MathLayout.display(source, size: style.textSize)
        var attrs: [NSAttributedString.Key: Any] = [
            .mdRole: role.rawValue, .mdMath: box,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        attrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = box.delegate
        let ct = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{FFFC}", attributes: attrs))
        let pad: CGFloat = 5
        let up = box.ascent.rounded(.up) + pad, down = box.descent.rounded(.up) + pad
        let x = max(0, ((width - box.width) / 2).rounded())
        let line = TextLine(ct: ct, base: 0, start: 0, end: 1, frame: CGRect(x: x, y: 0, width: box.width, height: up + down), baseline: up, width: box.width)
        return TextUnit(string: "\u{FFFC}", lines: [line], size: CGSize(width: max(width, box.width), height: up + down), formulas: [0: source])
    }

    // MARK: 坐标

    /// 块内坐标 → 第几段文字的第几个字。scroll = 画布已经横向滚了多少。
    func locate(_ p: CGPoint, scroll: CGFloat) -> (unit: Int, offset: Int)? {
        guard let k = unitIndex(at: CGPoint(x: p.x - viewport.minX + scroll, y: p.y - viewport.minY)) else { return nil }
        let u = units[k]
        let q = CGPoint(x: p.x - viewport.minX + scroll - u.origin.x, y: p.y - viewport.minY - u.origin.y)
        if q.y < 0 { return (k, 0) }
        if q.y >= u.size.height, !isTable { return (k, u.length) }
        guard let l = u.lineIndex(atY: q.y) else { return (k, 0) }
        return (k, u.lines[l].index(at: q.x - u.lines[l].frame.minX))
    }

    private var isTable: Bool { if case .table = body { true } else { false } }

    private func unitIndex(at p: CGPoint) -> Int? {
        if case .table(let t) = body { return t.cell(at: p) }
        return units.isEmpty ? nil : 0
    }

    /// 点中的那个字（双击选词用，不是最近的缝）。点在行尾空白处算这一行最后一个字。
    func character(_ p: CGPoint, scroll: CGFloat) -> (unit: Int, index: Int)? {
        guard let (k, near) = locate(p, scroll: scroll) else { return nil }
        let u = units[k]
        guard let l = u.lineIndex(atY: p.y - viewport.minY - u.origin.y), u.length > 0 else { return (k, near) }
        let line = u.lines[l]
        let x = p.x - viewport.minX + scroll - u.origin.x - line.frame.minX
        return (k, line.character(at: x) ?? min(near, max(line.start, line.end - 1)))
    }

    /// 画布坐标系里某段文字被选中的矩形
    static func rects(_ u: TextUnit, _ range: Range<Int>) -> [CGRect] {
        var out: [CGRect] = []
        for l in u.lines {
            if l.start >= range.upperBound, !(l.start == l.end && l.start < range.upperBound) { break }
            if l.end < range.lowerBound || (l.end == range.lowerBound && l.end != l.start) { continue }
            let a = l.x(at: max(range.lowerBound, l.start))
            var b = l.x(at: min(range.upperBound, l.end))
            // 选区越过行尾：多亮一小截，表示换行也选上了
            if range.upperBound > l.end { b = min(max(b, a), l.width) + 5 }
            guard b > a else { continue }
            out.append(CGRect(x: u.origin.x + l.frame.minX + a, y: u.origin.y + l.frame.minY, width: b - a, height: l.frame.height))
        }
        return out
    }
}

/// 代码块：不折行。每行单独分词、排版、缓存，流式时只动最后一行。
@MainActor
final class CodeLayout {
    static let header: CGFloat = 30
    static let padX: CGFloat = 12
    static let padTop: CGFloat = 1
    static let padBottom: CGFloat = 11

    let data: CodeData
    let title: String
    let unit: TextUnit
    /// 每行开头时的分词状态
    private let states: [HighlightState]
    private let textSize: CGFloat

    init(_ data: CodeData, style: MDStyle, reuse old: CodeLayout?) {
        self.data = data
        textSize = style.textSize
        let h = style.codeLineHeight
        let highlighter = Highlighter(data.language)
        var state = HighlightState()
        var states: [HighlightState] = []
        var lines: [TextLine] = []
        states.reserveCapacity(data.lines.count)
        lines.reserveCapacity(data.lines.count)
        let base = style.font(size: style.codeSize, style: .code)
        let a = CTFontGetAscent(base), d = CTFontGetDescent(base)
        let baseline = ((h - a - d) / 2 + a).rounded()
        let old = old.flatMap { $0.data.language == data.language && $0.textSize == style.textSize ? $0 : nil }

        // 开头没变的行整段留用；数组共用存储，比较几乎不花时间
        var k = 0
        if let old {
            let n = min(old.data.lines.count, data.lines.count)
            while k < n, old.data.lines[k] == data.lines[k] { k += 1 }
            lines.append(contentsOf: old.unit.lines[0..<k])
            states.append(contentsOf: old.states[0..<k])
            if k > 0 {
                state = old.states[k - 1]
                _ = highlighter.tokens(data.lines[k - 1], state: &state)
            }
        }
        var offset = lines.last.map { $0.end + 1 } ?? 0
        var y = CGFloat(k) * h
        var width = lines.reduce(0) { max($0, $1.width) }
        while k < data.lines.count {
            let s = data.lines[k]
            states.append(state)
            let tokens = highlighter.tokens(s, state: &state)
            let ct = Self.line(s, tokens, font: base, style: style)
            let w = CGFloat(CTLineGetTypographicBounds(ct, nil, nil, nil))
            lines.append(TextLine(ct: ct, base: offset, start: offset, end: offset + s.count,
                                  frame: CGRect(x: 0, y: y, width: w, height: h), baseline: baseline, width: w))
            width = max(width, w)
            offset += s.count + 1
            y += h
            k += 1
        }
        self.states = states
        let joined = Array(data.lines.joined(separator: [0x0A]))
        unit = TextUnit(string: NSString(characters: joined, length: joined.count), lines: lines,
                        origin: CGPoint(x: Self.padX, y: Self.padTop), size: CGSize(width: width.rounded(.up), height: y))
        title = Language.displayName(data.language)
    }

    private static func line(_ s: [UInt16], _ tokens: [CodeToken], font: CTFont, style: MDStyle) -> CTLine {
        let out = NSMutableAttributedString(string: NSString(characters: s, length: s.count) as String, attributes: [
            .font: font, .paragraphStyle: style.codeParagraph, .mdRole: ColorRole.text.rawValue,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            NSAttributedString.Key(kCTLigatureAttributeName as String): 0,
        ])
        for t in tokens { out.addAttribute(.mdRole, value: ColorRole(t.kind).rawValue, range: NSRange(location: t.start, length: min(t.end, s.count) - t.start)) }
        return CTLineCreateWithAttributedString(out)
    }
}

/// 表格：列宽按内容。总宽放不下时，只压最宽的几列让它们折行；压到下限还放不下就横向滚动。
///
/// 流式时内容只增不减，这套「水位」分配保证某一行的高度只会变大，不会来回跳。
@MainActor
final class TableLayout {
    static let gap: CGFloat = 24
    static let padY: CGFloat = 6
    static let minColumn: CGFloat = 112

    let data: TableData
    let size: CGSize
    let units: [TextUnit]
    let widths: [CGFloat]
    /// 每行的上沿，最后多一个 = 表格下沿
    let rowTops: [CGFloat]
    let firstBaseline: CGFloat
    private let cells: [[TextLayout]]
    private let naturals: [[CGFloat]]
    private let available: CGFloat

    init(_ data: TableData, width: CGFloat, role: ColorRole, style: MDStyle, reuse old: TableLayout?) {
        self.data = data
        available = width
        let columns = data.aligns.count
        func spec(_ row: Int, _ column: Int) -> TextLayout.Spec {
            .init(size: style.tableSize, lineHeight: style.tableLineHeight, weight: row == 0 ? .semibold : .regular,
                  role: role, align: data.aligns[column])
        }
        func same(_ r: Int, _ c: Int) -> Bool {
            guard let old, r < old.data.rows.count, c < old.data.rows[r].count else { return false }
            return old.data.rows[r][c] == data.rows[r][c]
        }

        var naturals: [[CGFloat]] = []
        var need = [CGFloat](repeating: 28, count: columns)
        for (r, row) in data.rows.enumerated() {
            var line: [CGFloat] = []
            for (c, cell) in row.enumerated() {
                let w = same(r, c) ? old!.naturals[r][c] : TextLayout.naturalWidth(cell, spec: spec(r, c), style: style).rounded(.up) + 1
                line.append(w)
                need[c] = max(need[c], w)
            }
            naturals.append(line)
        }
        let widths = Self.distribute(need, available: width - Self.gap * CGFloat(max(0, columns - 1)))

        var cells: [[TextLayout]] = []
        var units: [TextUnit] = []
        var tops: [CGFloat] = [0]
        var y: CGFloat = 0
        for (r, row) in data.rows.enumerated() {
            var line: [TextLayout] = []
            var h = style.tableLineHeight
            for (c, cell) in row.enumerated() {
                let previous = old.flatMap { r < $0.cells.count && c < $0.cells[r].count ? $0.cells[r][c] : nil }
                let l: TextLayout
                if let previous, previous.width == widths[c], same(r, c) { l = previous } else {
                    // 右对齐、居中的行会整体平移，不能复用旧行的位置
                    let reusable = data.aligns[c] == .left ? previous : nil
                    l = TextLayout.make(cell, width: widths[c], spec: spec(r, c), style: style, reuse: reusable)
                }
                line.append(l)
                h = max(h, l.unit.size.height)
            }
            var x: CGFloat = 0
            for (c, l) in line.enumerated() {
                l.unit.origin = CGPoint(x: x, y: y + Self.padY)
                units.append(l.unit)
                x += widths[c] + Self.gap
            }
            cells.append(line)
            y += h + Self.padY * 2
            tops.append(y)
        }
        self.naturals = naturals
        self.widths = widths
        self.cells = cells
        self.units = units
        rowTops = tops
        size = CGSize(width: widths.reduce(0, +) + Self.gap * CGFloat(max(0, columns - 1)), height: y)
        firstBaseline = Self.padY + (units.first?.lines.first?.baseline ?? 14)
    }

    /// 找一条水位线：比它窄的列保持原宽，比它宽的都压到水位
    static func distribute(_ need: [CGFloat], available: CGFloat) -> [CGFloat] {
        guard need.reduce(0, +) > available else { return need }
        var left = available
        var level = CGFloat.greatestFiniteMagnitude
        for (k, w) in need.sorted().enumerated() {
            let share = left / CGFloat(need.count - k)
            if w <= share { left -= w } else { level = share; break }
        }
        let cap = max(minColumn, level.rounded(.down))
        return need.map { min($0, cap) }
    }

    func cell(at p: CGPoint) -> Int? {
        guard !units.isEmpty, !widths.isEmpty else { return nil }
        var r = 0
        while r + 1 < data.rows.count, p.y >= rowTops[r + 1] { r += 1 }
        var c = 0, x: CGFloat = 0
        while c + 1 < widths.count, p.x >= x + widths[c] + Self.gap / 2 { x += widths[c] + Self.gap; c += 1 }
        return r * widths.count + c
    }
}

/// 整篇排版：解析 + 每块的排版结果 + 位置。和界面无关，可以单测。
@MainActor
final class MarkdownDocument {
    private var parser = MDParser()
    private(set) var blocks: [BlockLayout] = []
    private(set) var width: CGFloat = 0
    private(set) var style = MDStyle.of(13.5)
    private(set) var text = ""
    private(set) var isOpen = false

    var height: CGFloat { blocks.last.map { $0.top + $0.height } ?? 0 }

    /// 换文字。返回从第几块开始变了（= blocks.count 表示没变）。
    @discardableResult
    func setText(_ new: String, isOpen open: Bool) -> Int {
        let from = parser.update(new, isOpen: open)
        text = new
        isOpen = open
        guard from < parser.count || from < blocks.count else { return blocks.count }
        guard width > 0 else { return 0 }
        return layout(from: from)
    }

    /// 换宽度 / 字号：整篇重排
    func setWidth(_ w: CGFloat, textSize: Double) {
        let s = MDStyle.of(textSize)
        guard w != width || s !== style else { return }
        width = w
        style = s
        blocks.removeAll(keepingCapacity: true)
        layout(from: 0)
    }

    @discardableResult
    private func layout(from: Int) -> Int {
        let count = parser.count
        var first = count
        for k in from..<max(from, count) {
            let b = parser[k]
            if k < blocks.count, blocks[k].block == b { continue }
            first = min(first, k)
            let l = BlockLayout(b, width: width, style: style, reuse: k < blocks.count ? blocks[k] : nil)
            if k < blocks.count { blocks[k] = l } else { blocks.append(l) }
        }
        if blocks.count > count {
            blocks.removeLast(blocks.count - count)
            first = min(first, count)
        }
        place(from: first)
        return first
    }

    private func place(from: Int) {
        for k in from..<max(from, blocks.count) {
            let b = blocks[k]
            guard k > 0 else {
                b.top = 0
                b.gapAbove = 0
                b.joinsAbove = b.columns.map { _ in false }
                b.joinsBelow = b.joinsAbove
                continue
            }
            let p = blocks[k - 1]
            b.gapAbove = style.gap(p.block, b.block)
            b.top = p.top + p.height + b.gapAbove
            b.joinsAbove = b.columns.enumerated().map { i, c in i < p.columns.count && p.columns[i].nest.id == c.nest.id }
            p.joinsBelow = p.columns.enumerated().map { i, c in i < b.columns.count && b.columns[i].nest.id == c.nest.id }
            b.joinsBelow = b.columns.map { _ in false }
        }
    }

    /// 离 y 最近的块
    func blockIndex(atY y: CGFloat) -> Int? {
        guard !blocks.isEmpty else { return nil }
        var lo = 0, hi = blocks.count - 1
        while lo < hi {
            let m = (lo + hi) / 2
            if y < blocks[m].top + blocks[m].height + (blocks[m + 1].gapAbove / 2) { hi = m } else { lo = m + 1 }
        }
        return lo
    }
}
