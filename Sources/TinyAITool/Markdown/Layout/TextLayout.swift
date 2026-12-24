import AppKit
import CoreText

extension NSAttributedString.Key {
    /// `ColorRole`
    static let mdRole = NSAttributedString.Key("md.role")
    /// 链接在本段里的下标
    static let mdLink = NSAttributedString.Key("md.link")
    /// `InlineStyle` 的原始值，画底色和删除线用
    static let mdStyle = NSAttributedString.Key("md.style")
    /// 公式盒子
    static let mdMath = NSAttributedString.Key("md.math")
}

/// 排好的一行。对象身份 = 画面身份：流式追加时没变的行还是同一个对象，对应的图层不会重画。
final class TextLine {
    struct Run {
        let run: CTRun
        let count: Int
        let role: ColorRole
        let link: Int
        let style: InlineStyle
        let math: MathBox?
        /// 相对行首
        let x: CGFloat
        let width: CGFloat
        /// 最后一个字后面加的字距（行内代码的内边距）
        let kern: CGFloat
        /// 本 run 在段落里的字符范围
        let start: Int
        let end: Int
    }

    let ct: CTLine
    /// CTLine 里的下标 + base = 段落里的下标
    let base: Int
    let start: Int
    let end: Int
    /// 段落坐标系，y 向下；高度 = 行高，行与行首尾相接
    var frame: CGRect
    /// 基线离行顶的距离
    let baseline: CGFloat
    let runs: [Run]
    /// 排版宽度（含行尾空格前的内容）
    let width: CGFloat

    init(ct: CTLine, base: Int, start: Int, end: Int, frame: CGRect, baseline: CGFloat, width: CGFloat) {
        self.ct = ct
        self.base = base
        self.start = start
        self.end = end
        self.frame = frame
        self.baseline = baseline
        self.width = width
        var list: [Run] = []
        let glyphRuns = CTLineGetGlyphRuns(ct) as! [CTRun]
        list.reserveCapacity(glyphRuns.count)
        for r in glyphRuns {
            let n = CTRunGetGlyphCount(r)
            guard n > 0 else { continue }
            let a = CTRunGetAttributes(r) as NSDictionary
            var p = CGPoint.zero
            CTRunGetPositions(r, CFRange(location: 0, length: 1), &p)
            let w = CTRunGetTypographicBounds(r, CFRange(location: 0, length: 0), nil, nil, nil)
            let range = CTRunGetStringRange(r)
            list.append(Run(
                run: r, count: n,
                role: ColorRole(rawValue: a[NSAttributedString.Key.mdRole] as? Int ?? 0) ?? .text,
                link: a[NSAttributedString.Key.mdLink] as? Int ?? -1,
                style: InlineStyle(rawValue: a[NSAttributedString.Key.mdStyle] as? UInt8 ?? 0),
                math: a[NSAttributedString.Key.mdMath] as? MathBox,
                x: p.x, width: w,
                kern: a[kCTKernAttributeName] as? CGFloat ?? 0,
                start: base + range.location, end: base + range.location + range.length))
        }
        runs = list
    }

    /// 段落下标 → 行内 x
    func x(at index: Int) -> CGFloat {
        if index <= start { return 0 }
        return CTLineGetOffsetForStringIndex(ct, min(index, end) - base, nil)
    }

    /// 行内 x → 段落下标（光标落在两个字之间）
    func index(at x: CGFloat) -> Int {
        let k = CTLineGetStringIndexForPosition(ct, CGPoint(x: x, y: 0))
        if k == kCFNotFound { return x <= 0 ? start : end }
        return min(max(k + base, start), end)
    }

    /// x 处的那个字（不是最近的缝）
    func character(at x: CGFloat) -> Int? {
        guard x >= 0, x < width else { return nil }
        var k = index(at: x)
        if k > start, self.x(at: k) > x { k -= 1 }
        return k < end ? k : nil
    }
}

/// 一段连续的文字：段落、标题、单元格或整块代码。选区和淡入都以它为单位。
final class TextUnit {
    let string: NSString
    let lines: [TextLine]
    /// 在块里的位置
    var origin: CGPoint
    let size: CGSize
    /// 复制时换掉的内容：公式占位符 → LaTeX 源码
    let replacements: [Int: String]
    let links: [String]

    init(string: NSString, lines: [TextLine], origin: CGPoint = .zero, size: CGSize, replacements: [Int: String] = [:], links: [String] = []) {
        self.string = string
        self.lines = lines
        self.origin = origin
        self.size = size
        self.replacements = replacements
        self.links = links
    }

    var length: Int { string.length }

    func text(in range: Range<Int>) -> String {
        let r = range.clamped(to: 0..<length)
        guard !r.isEmpty else { return "" }
        if replacements.isEmpty { return string.substring(with: NSRange(r)) }
        var out = ""
        var from = r.lowerBound
        for (k, t) in replacements.sorted(by: { $0.key < $1.key }) where r.contains(k) {
            out += string.substring(with: NSRange(from..<k)) + t
            from = k + 1
        }
        return out + string.substring(with: NSRange(from..<r.upperBound))
    }

    /// 最近的那一行（超出上下边界时取首尾行）
    func lineIndex(atY y: CGFloat) -> Int? {
        guard !lines.isEmpty else { return nil }
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let m = (lo + hi) / 2
            if y < lines[m].frame.maxY { hi = m } else { lo = m + 1 }
        }
        return lo
    }
}

/// 段落排版：逐行贪心断行。流式追加时只重排最后两行。
@MainActor
struct TextLayout {
    let source: InlineText
    let unit: TextUnit
    let width: CGFloat
    /// 每行对应的那一行内容有多宽（最长的一行）
    let naturalWidth: CGFloat

    struct Spec: Equatable {
        var size: CGFloat
        var lineHeight: CGFloat
        var weight: NSFont.Weight = .regular
        var role: ColorRole = .text
        var align: TableData.Align = .left
    }

    static let codePadding: CGFloat = 4

    static func make(_ text: InlineText, width: CGFloat, spec: Spec, style: MDStyle, reuse old: TextLayout? = nil) -> TextLayout {
        let string = NSString(characters: text.units, length: text.units.count)
        var lines: [TextLine] = []
        var start = 0, y: CGFloat = 0
        var replacements: [Int: String] = [:]
        for r in text.runs where r.math >= 0 { replacements[r.start] = "$\(text.maths[r.math])$" }

        // 前面没变的行直接留用。断行会往后看几个字，所以留两行余量。
        var previous: [TextLine] = []
        if let old, old.width == width, !old.unit.lines.isEmpty {
            let same = text.commonPrefix(with: old.source)
            previous = old.unit.lines
            var keep = 0
            while keep + 2 < previous.count, previous[keep + 1].end < same { keep += 1 }
            lines.append(contentsOf: previous[0..<keep])
            if let last = lines.last {
                start = last.end
                if start < text.units.count, text.units[start] == 0x0A { start += 1 }
                y = last.frame.maxY
            }
        }

        let n = text.units.count
        var natural = lines.reduce(0) { max($0, $1.width) }
        while start < n {
            // 每个换行符之前是一条硬行，单独断行
            var hard = start
            while hard < n, text.units[hard] != 0x0A { hard += 1 }
            // 从段中间接着排时往前多带几个字：中英间距、标点挤压要看前一个字，不带就和整段排的差一点点
            var base = start
            while base > 0, start - base < 8, text.units[base - 1] != 0x0A { base -= 1 }
            if base > 0, text.units[base] & 0xFC00 == 0xDC00 { base -= 1 }
            let segment = attributed(text, base, hard, spec: spec, style: style, width: width)
            let setter = CTTypesetterCreateWithAttributedString(segment)
            var at = start - base
            let count = hard - base
            repeat {
                // 行首就是行内代码：底色要往外撑一点，文字跟着往里挪
                let inset = at < count && isCode(text, base + at) ? codePadding : 0
                let len = count == 0 ? 0 : max(1, min(count - at, CTTypesetterSuggestLineBreak(setter, at, Double(width - inset))))
                let line = CTTypesetterCreateLine(setter, CFRange(location: at, length: len))
                let a = base + at, isLast = at + len >= count
                let b = isLast ? hard : a + len
                var ascent: CGFloat = 0, descent: CGFloat = 0
                let full = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
                let w = CGFloat(full) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
                let (height, baseline) = metrics(spec, ascent: ascent, descent: descent, line: line, style: style)
                var x = inset
                if spec.align != .left { x += max(0, (width - w - inset) * (spec.align == .center ? 0.5 : 1)) }
                let made = TextLine(ct: line, base: base, start: a, end: b,
                                    frame: CGRect(x: x, y: y, width: w, height: height), baseline: baseline, width: w)
                natural = max(natural, w + inset)
                if lines.count < previous.count, isSame(previous[lines.count], made, text, old!.source) {
                    lines.append(previous[lines.count])
                } else {
                    lines.append(made)
                }
                y += height
                at += len
            } while at < count
            start = hard + 1
            if hard < n, start == n { break }
        }
        let unit = TextUnit(string: string, lines: lines, size: CGSize(width: width, height: y), replacements: replacements, links: text.links)
        return TextLayout(source: text, unit: unit, width: width, naturalWidth: natural)
    }

    /// 单行排完有多宽（表格算列宽用）
    static func naturalWidth(_ text: InlineText, spec: Spec, style: MDStyle) -> CGFloat {
        var best: CGFloat = 0
        var start = 0
        let n = text.units.count
        while start < n {
            var hard = start
            while hard < n, text.units[hard] != 0x0A { hard += 1 }
            if hard > start {
                let line = CTLineCreateWithAttributedString(attributed(text, start, hard, spec: spec, style: style, width: 100_000))
                let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
                best = max(best, w + (isCode(text, start) ? codePadding : 0))
            }
            start = hard + 1
        }
        return best
    }

    private static func isSame(_ a: TextLine, _ b: TextLine, _ new: InlineText, _ old: InlineText) -> Bool {
        // 从段中间开始排，宽度会差在浮点末位
        guard a.start == b.start, a.end == b.end, a.baseline == b.baseline, a.frame.minY == b.frame.minY, a.frame.height == b.frame.height,
              abs(a.frame.minX - b.frame.minX) < 0.01, abs(a.width - b.width) < 0.01 else { return false }
        return new.commonPrefix(with: old) >= a.end
    }

    private static func isCode(_ t: InlineText, _ i: Int) -> Bool {
        // 二分找 run
        var lo = 0, hi = t.runs.count - 1
        while lo < hi {
            let m = (lo + hi) / 2
            if i < t.runs[m].end { hi = m } else { lo = m + 1 }
        }
        return !t.runs.isEmpty && t.runs[lo].style.contains(.code)
    }

    /// 行高固定；只有放了高公式的行才撑开
    private static func metrics(_ spec: Spec, ascent: CGFloat, descent: CGFloat, line: CTLine, style: MDStyle) -> (CGFloat, CGFloat) {
        let font = style.font(size: spec.size, style: [], weight: spec.weight)
        let a = CTFontGetAscent(font), d = CTFontGetDescent(font)
        var base = ((spec.lineHeight - (a + d)) / 2 + a).rounded()
        var height = spec.lineHeight
        for r in CTLineGetGlyphRuns(line) as! [CTRun] {
            guard let m = (CTRunGetAttributes(r) as NSDictionary)[NSAttributedString.Key.mdMath] as? MathBox else { continue }
            let up = (m.ascent + 3).rounded(.up), down = (m.descent + 3).rounded(.up)
            if up > base { height += up - base; base = up }
            height = max(height, base + down)
        }
        return (height, base)
    }

    /// 一条硬行 → 带属性的文字
    private static func attributed(_ t: InlineText, _ lo: Int, _ hi: Int, spec: Spec, style: MDStyle, width: CGFloat) -> CFAttributedString {
        let whole = t.units.withUnsafeBufferPointer { p in
            NSString(characters: p.baseAddress! + lo, length: hi - lo)
        }
        let out = NSMutableAttributedString(string: whole as String)
        out.beginEditing()
        for (k, r) in t.runs.enumerated() where r.end > lo && r.start < hi {
            let a = max(r.start, lo), b = min(r.end, hi)
            let small: CGFloat = r.style.contains(.sup) || r.style.contains(.sub) ? 0.72 : 1
            let size = (r.style.contains(.code) ? ((spec.size * 0.92) * 2).rounded() / 2 : spec.size) * small
            var attrs: [NSAttributedString.Key: Any] = [
                .font: style.font(size: size, style: r.style, weight: spec.weight),
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
                .mdRole: (r.link >= 0 ? ColorRole.accent : spec.role).rawValue,
                .mdStyle: r.style.rawValue,
            ]
            if r.link >= 0 { attrs[.mdLink] = r.link }
            if r.style.contains(.sup) { attrs[NSAttributedString.Key(kCTBaselineOffsetAttributeName as String)] = Double(spec.size * 0.36) }
            if r.style.contains(.sub) { attrs[NSAttributedString.Key(kCTBaselineOffsetAttributeName as String)] = Double(-spec.size * 0.16) }
            if r.math >= 0 {
                let box = MathLayout.inline(t.maths[r.math], size: spec.size, weight: spec.weight, maxWidth: width, style: style)
                attrs[.mdMath] = box
                attrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = box.delegate
            }
            out.setAttributes(attrs, range: NSRange(location: a - lo, length: b - a))

            if r.style.contains(.italic), !r.style.contains(.code) {
                // 中文部分换成倾斜字体
                var i = a
                while i < b {
                    let cjk = CharClass.isCJK(t.units[i])
                    var j = i + 1
                    while j < b, CharClass.isCJK(t.units[j]) == cjk { j += 1 }
                    if cjk {
                        out.addAttribute(.font, value: style.font(size: size, style: r.style, weight: spec.weight, cjk: true),
                                         range: NSRange(location: i - lo, length: j - i))
                    }
                    i = j
                }
            }
            // 行内代码两边留出底色的内边距
            let kern = NSAttributedString.Key(kCTKernAttributeName as String)
            if r.style.contains(.code) {
                let nextIsCode = k + 1 < t.runs.count && t.runs[k + 1].style.contains(.code)
                if !nextIsCode, b == r.end, b <= hi { out.addAttribute(kern, value: codePadding + 1.5, range: NSRange(location: b - 1 - lo, length: 1)) }
            } else if k + 1 < t.runs.count, t.runs[k + 1].style.contains(.code), b == r.end, r.math < 0 {
                let gap: CGFloat = CharClass.isSpace(t.units[b - 1]) ? 0 : 1.5
                out.addAttribute(kern, value: codePadding + gap, range: NSRange(location: b - 1 - lo, length: 1))
            }
        }
        out.endEditing()
        return out
    }
}
