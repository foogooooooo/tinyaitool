import AppKit
import CoreText

/// 排好的公式。坐标以基线左端为原点，y 向上。用当前填充色画，所以跟着正文颜色走。
final class MathBox: NSObject {
    enum Item {
        case line(CTLine, CGPoint)
        case rule(CGRect)
        case fill(CGPath)
        case stroke(CGPath, CGFloat)
    }

    var width: CGFloat = 0
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var items: [Item] = []

    var height: CGFloat { ascent + descent }

    func add(_ b: MathBox, x: CGFloat, y: CGFloat) {
        for i in b.items {
            switch i {
            case .line(let l, let p): items.append(.line(l, CGPoint(x: p.x + x, y: p.y + y)))
            case .rule(let r): items.append(.rule(r.offsetBy(dx: x, dy: y)))
            case .fill(let p):
                var m = CGAffineTransform(translationX: x, y: y)
                items.append(.fill(p.copy(using: &m)!))
            case .stroke(let p, let w):
                var m = CGAffineTransform(translationX: x, y: y)
                items.append(.stroke(p.copy(using: &m)!, w))
            }
        }
        ascent = max(ascent, b.ascent + y)
        descent = max(descent, b.descent - y)
    }

    /// ctx 的 y 轴向上，原点在基线左端
    func draw(in ctx: CGContext, at p: CGPoint, scale: CGFloat = 1) {
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y)
        if scale != 1 { ctx.scaleBy(x: scale, y: scale) }
        for i in items {
            switch i {
            case .line(let l, let at):
                ctx.textPosition = at
                CTLineDraw(l, ctx)
            case .rule(let r): ctx.fill(r)
            case .fill(let path):
                ctx.addPath(path)
                ctx.fillPath()
            case .stroke(let path, let w):
                ctx.addPath(path)
                ctx.setLineWidth(w)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    /// 缩放后的副本（行内公式太宽时整体缩小）
    func scaled(_ k: CGFloat) -> MathBox {
        let b = MathBox()
        b.width = width * k
        b.ascent = ascent * k
        b.descent = descent * k
        b.shrink = k * shrink
        b.items = items
        return b
    }

    var shrink: CGFloat = 1

    /// 让 CoreText 按盒子大小留位置
    lazy var delegate: CTRunDelegate? = {
        var cb = CTRunDelegateCallbacks(
            version: kCTRunDelegateVersion1,
            dealloc: { _ in },
            getAscent: { Unmanaged<MathBox>.fromOpaque($0).takeUnretainedValue().ascent },
            getDescent: { Unmanaged<MathBox>.fromOpaque($0).takeUnretainedValue().descent },
            getWidth: { Unmanaged<MathBox>.fromOpaque($0).takeUnretainedValue().width })
        // 盒子本身也存在同一段文字的属性里，活得比 delegate 久
        return CTRunDelegateCreate(&cb, Unmanaged.passUnretained(self).toOpaque())
    }()
}

/// 公式的二维排版：分数上下叠、根号带横线、上下标缩小、矩阵对齐。字形用系统自带的 STIX Two Math。
@MainActor
struct MathLayout {
    private enum Level: Int {
        case display, text, script, tiny
        var smaller: Level { self == .display || self == .text ? .script : .tiny }
        var fraction: Level { self == .display ? .text : smaller }
        var scale: CGFloat { self == .script ? 0.72 : self == .tiny ? 0.56 : 1 }
    }

    private struct Key: Hashable {
        var source: String
        var size: CGFloat
        var weight: CGFloat
        var display: Bool
    }

    private static var cache: [Key: MathBox] = [:]

    /// 行内公式；比一行还宽就整体缩小，不截断
    static func inline(_ source: String, size: CGFloat, weight: NSFont.Weight, maxWidth: CGFloat, style: MDStyle) -> MathBox {
        let b = box(source, size: size, weight: weight, display: false)
        return b.width > maxWidth && maxWidth > 20 ? b.scaled(maxWidth / b.width) : b
    }

    static func display(_ source: String, size: CGFloat) -> MathBox { box(source, size: size, weight: .regular, display: true) }

    private static func box(_ source: String, size: CGFloat, weight: NSFont.Weight, display: Bool) -> MathBox {
        let key = Key(source: source, size: size, weight: weight.rawValue, display: display)
        if let b = cache[key] { return b }
        // STIX 的字面比系统字体小一圈，放大一点才和正文齐
        var l = MathLayout(em: size * (display ? 1.2 : 1.1), bold: weight.rawValue >= NSFont.Weight.semibold.rawValue, body: size)
        let b = l.layout(LaTeXParser.parse(source), display ? .display : .text)
        b.width += l.em * 0.04
        if cache.count > 400 { cache.removeAll() }
        cache[key] = b
        return b
    }

    private let em: CGFloat
    private let bold: Bool
    private let body: CGFloat

    private init(em: CGFloat, bold: Bool, body: CGFloat) {
        self.em = em
        self.bold = bold
        self.body = body
    }

    // MARK: 字

    private static var fonts: [String: CTFont] = [:]

    private func mathFont(_ size: CGFloat) -> CTFont {
        let k = "m\(size)"
        if let f = Self.fonts[k] { return f }
        let f = CTFontCreateWithName("STIXTwoMath-Regular" as CFString, size, nil)
        Self.fonts[k] = f
        return f
    }

    private func line(_ s: String, _ font: CTFont) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
    }

    /// tight = 高度按字形实际轮廓算（括号、大算符），否则按字体里字母的高度
    private func glyphs(_ s: String, _ size: CGFloat, font: CTFont? = nil) -> MathBox {
        let l = line(s, font ?? mathFont(size))
        let b = MathBox()
        b.width = CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil))
        let r = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
        b.ascent = r.isNull ? 0 : max(0, r.maxY)
        b.descent = r.isNull ? 0 : max(0, -r.minY)
        b.items = [.line(l, .zero)]
        return b
    }

    /// 变量字母 → 数学斜体
    private static func italic(_ t: String) -> String {
        var o = ""
        for u in t.unicodeScalars {
            let v = u.value
            var m: UInt32?
            switch v {
            case 0x68: m = 0x210E
            case 0x41...0x5A: m = 0x1D434 + v - 0x41
            case 0x61...0x7A: m = 0x1D44E + v - 0x61
            case 0x3B1...0x3C9: m = 0x1D6FC + v - 0x3B1
            case 0x3D1: m = 0x1D717
            case 0x3D5: m = 0x1D719
            case 0x3F5: m = 0x1D716
            case 0x3F1: m = 0x1D71A
            case 0x3D6: m = 0x1D71B
            default: break
            }
            o.unicodeScalars.append(m.flatMap(Unicode.Scalar.init) ?? u)
        }
        return o
    }

    /// `\text{}`：汉字用系统字体，西文用衬线
    private func text(_ t: String, _ size: CGFloat) -> MathBox {
        let out = MathBox()
        var part = "", cjk = false
        func flush() {
            guard !part.isEmpty else { return }
            let b = cjk ? glyphs(part, size, font: NSFont.systemFont(ofSize: size / em * body, weight: bold ? .semibold : .regular) as CTFont) : glyphs(part, size)
            out.add(b, x: out.width, y: 0)
            out.width += b.width
            part = ""
        }
        for c in t {
            let k = (c.unicodeScalars.first?.value ?? 0) >= 0x2E80
            if k != cjk { flush(); cjk = k }
            part.append(c)
        }
        flush()
        return out
    }

    // MARK: 排版

    private var axis: CGFloat { em * 0.258 }

    private mutating func layout(_ n: MathNode, _ lv: Level) -> MathBox {
        let size = em * lv.scale
        switch n {
        case .symbol(let t, _, let isItalic):
            return glyphs(isItalic ? Self.italic(t) : t, size)
        case .text(let t):
            return text(t, size)
        case .op(let t, _, let large):
            guard large else { return text(t, size) }
            let isInt = "∫∬∭∮".contains(t)
            let k: CGFloat = lv == .display ? (isInt ? 1.9 : 1.55) : (isInt ? 1.3 : 1.15)
            let g = glyphs(t, size * k)
            // 以数学轴为中心
            let shift = axis * lv.scale - (g.ascent - g.descent) / 2
            let b = MathBox()
            b.add(g, x: 0, y: shift)
            b.width = g.width
            return b
        case .row(let list):
            return row(list, lv)
        case .frac(let a, let b, let hasLine):
            return fraction(a, b, hasLine, lv)
        case .root(let a, let index):
            return root(a, index, lv)
        case .scripts(let base, let sup, let sub):
            return scripts(base, sup, sub, lv)
        case .fenced(let l, let a, let r):
            let inner = layout(a, lv)
            return fence(inner, l, r, lv)
        case .accent(let m, let a):
            return accent(m, layout(a, lv), lv)
        case .overline(let a):
            let inner = layout(a, lv)
            let b = MathBox()
            b.add(inner, x: 0, y: 0)
            b.width = inner.width
            let t = rule(lv)
            b.items.append(.rule(CGRect(x: em * 0.03, y: inner.ascent + size * 0.13, width: max(0, inner.width - em * 0.03), height: t)))
            b.ascent = inner.ascent + size * 0.13 + t + size * 0.04
            return b
        case .underline(let a):
            let inner = layout(a, lv)
            let b = MathBox()
            b.add(inner, x: 0, y: 0)
            b.width = inner.width
            let t = rule(lv)
            b.items.append(.rule(CGRect(x: 0, y: -inner.descent - size * 0.13 - t, width: inner.width, height: t)))
            b.descent = inner.descent + size * 0.17 + t
            return b
        case .brace(let a, let over, let label):
            return brace(layout(a, lv), over, label.map { layout($0, lv.smaller) }, lv)
        case .stack(let base, let over, let under):
            let b = layout(base, lv)
            if case .symbol(let t, _, _) = base, t == "⟶" || t == "⟵" {
                return longArrow(t == "⟶", over.map { layout($0, lv.smaller) }, under.map { layout($0, lv.smaller) }, lv)
            }
            return limits(b, over.map { layout($0, lv.smaller) }, under.map { layout($0, lv.smaller) }, lv)
        case .grid(let rows, let l, let r, let align):
            return grid(rows, l, r, align, lv)
        case .boxed(let a):
            let inner = layout(a, lv)
            let pad = size * 0.3
            let b = MathBox()
            b.add(inner, x: pad, y: 0)
            b.width = inner.width + pad * 2
            b.ascent = inner.ascent + pad
            b.descent = inner.descent + pad
            b.items.append(.stroke(CGPath(rect: CGRect(x: 0.5, y: -b.descent, width: b.width - 1, height: b.ascent + b.descent), transform: nil), rule(lv)))
            return b
        case .space(let w):
            let b = MathBox()
            b.width = size * w
            return b
        case .unknown(let t):
            return glyphs(t, size, font: NSFont.monospacedSystemFont(ofSize: size * 0.82, weight: .regular) as CTFont)
        }
    }

    private func rule(_ lv: Level) -> CGFloat { max(0.75, em * lv.scale * 0.055) }

    private func kind(_ n: MathNode) -> MathNode.Class? {
        switch n {
        case .symbol(_, let k, _): k
        case .scripts(let b, _, _): kind(b)
        case .stack(let b, _, _): kind(b)
        case .space: nil
        default: .ordinary
        }
    }

    private func isOperator(_ n: MathNode) -> Bool {
        switch n {
        case .op: true
        case .scripts(let b, _, _): isOperator(b)
        default: false
        }
    }

    private mutating func row(_ list: [MathNode], _ lv: Level) -> MathBox {
        let out = MathBox()
        var previous: MathNode.Class?
        var previousIsOp = false
        let size = em * lv.scale
        for (k, n) in list.enumerated() {
            let b = layout(n, lv)
            var c = kind(n)
            // 开头或运算符后面的 +/− 是正负号
            if c == .binary, previous == nil || previous == .binary || previous == .relation || previous == .open || previous == .punct { c = .ordinary }
            if c == .binary, k + 1 == list.count { c = .ordinary }
            let op = isOperator(n)
            var gap: CGFloat = 0
            if let c, let p = previous {
                let loose = lv == .display || lv == .text
                if c == .relation || p == .relation {
                    gap = loose && !(c == .relation && p == .relation) ? 5 / 18 : 0
                } else if c == .binary || p == .binary {
                    gap = loose ? 4 / 18 : 0
                } else if p == .punct {
                    gap = loose ? 3 / 18 : 0
                } else if (op && p != .open) || (previousIsOp && c != .open && c != .close && c != .punct) {
                    gap = 3 / 18
                } else if case .frac = n, p == .ordinary {
                    gap = 1 / 18
                }
            }
            out.width += gap * size
            out.add(b, x: out.width, y: 0)
            out.width += b.width
            if c != nil { previous = c; previousIsOp = op } else if case .space(let w) = n, w > 0 { previousIsOp = false }
        }
        return out
    }

    private mutating func fraction(_ a: MathNode, _ d: MathNode, _ hasLine: Bool, _ lv: Level) -> MathBox {
        let size = em * lv.scale
        let top = layout(a, lv.fraction), bottom = layout(d, lv.fraction)
        let t = rule(lv), pad = size * 0.1
        let w = max(top.width, bottom.width) + pad * 2
        let gap = size * (lv == .display ? 0.17 : 0.11)
        let mid = axis * lv.scale
        // 分子至少离横线这么远，单个字母也不贴线
        let up = max(mid + t / 2 + gap + top.descent, size * (lv == .display ? 0.6 : 0.38))
        let down = max(gap + bottom.ascent + t / 2 - mid, size * (lv == .display ? 0.62 : 0.32))
        let b = MathBox()
        b.add(top, x: (w - top.width) / 2, y: up)
        b.add(bottom, x: (w - bottom.width) / 2, y: -down)
        if hasLine { b.items.append(.rule(CGRect(x: size * 0.03, y: mid - t / 2, width: w - size * 0.06, height: t))) }
        b.width = w
        return b
    }

    private mutating func root(_ a: MathNode, _ index: MathNode?, _ lv: Level) -> MathBox {
        let size = em * lv.scale
        let inner = layout(a, lv)
        let t = rule(lv)
        let gap = size * (lv == .display ? 0.14 : 0.1)
        let top = max(inner.ascent, size * 0.45) + gap + t
        let bottom = max(inner.descent, size * 0.02) + size * 0.06
        let h = top + bottom
        let sign = size * 0.52 + min(h * 0.06, size * 0.2)
        let b = MathBox()
        var x: CGFloat = 0
        if let index {
            let i = layout(index, .tiny)
            b.add(i, x: 0, y: -bottom + h * 0.52)
            x = max(0, i.width - sign * 0.42)
        }
        // 小钩（细）→ 下笔（粗）→ 上挑（细）→ 横线
        let foot = CGPoint(x: x + sign * 0.52, y: -bottom)
        let knee = CGPoint(x: x + sign * 0.22, y: -bottom + min(h * 0.5, size * 0.48))
        let thin = CGMutablePath()
        thin.move(to: CGPoint(x: x + sign * 0.03, y: knee.y - size * 0.07))
        thin.addLine(to: knee)
        let thick = CGMutablePath()
        thick.move(to: knee)
        thick.addLine(to: CGPoint(x: foot.x, y: foot.y + t))
        let rise = CGMutablePath()
        rise.move(to: CGPoint(x: foot.x, y: foot.y + t))
        rise.addLine(to: CGPoint(x: x + sign, y: top - t / 2))
        rise.addLine(to: CGPoint(x: x + sign + inner.width + size * 0.08, y: top - t / 2))
        b.items.append(.stroke(thin, t))
        b.items.append(.stroke(thick, t * 1.9))
        b.items.append(.stroke(rise, t))
        b.add(inner, x: x + sign + size * 0.03, y: 0)
        b.width = x + sign + inner.width + size * 0.12
        b.ascent = max(b.ascent, top + size * 0.05)
        b.descent = max(b.descent, bottom)
        return b
    }

    private mutating func scripts(_ base: MathNode, _ sup: MathNode?, _ sub: MathNode?, _ lv: Level) -> MathBox {
        let b = layout(base, lv)
        let up = sup.map { layout($0, lv.smaller) }, down = sub.map { layout($0, lv.smaller) }
        if case .op(_, let takesLimits, let large) = base, takesLimits, lv == .display || !large {
            return limits(b, up, down, lv)
        }
        let size = em * lv.scale
        let isBig: Bool = if case .op(_, _, true) = base { true } else { false }
        let tall = b.ascent > size * 0.95 || b.descent > size * 0.4
        let out = MathBox()
        out.add(b, x: 0, y: 0)
        var upShift = tall ? b.ascent - size * 0.32 : size * 0.38
        var downShift = tall ? b.descent + size * 0.12 : size * 0.18
        if let up { upShift = max(upShift, up.descent + size * 0.2) }
        if let down { downShift = max(downShift, down.ascent - size * 0.42) }
        if let up, let down { // 上下标之间至少留一条缝
            let gap = (upShift - up.descent) - (down.ascent - downShift)
            let need = size * 0.14
            if gap < need { downShift += need - gap }
        }
        // 斜体字右上角外伸，上标要让开一点
        let lean = up == nil ? 0 : size * 0.04
        let x = b.width + size * 0.02
        if let up { out.add(up, x: x + lean, y: upShift) }
        if let down { out.add(down, x: isBig ? x - size * 0.18 : x - size * 0.02, y: -downShift) }
        out.width = x + max((up?.width ?? 0) + lean, (down?.width ?? 0) - (isBig ? size * 0.18 : 0)) + size * 0.03
        return out
    }

    private func limits(_ b: MathBox, _ over: MathBox?, _ under: MathBox?, _ lv: Level) -> MathBox {
        let size = em * lv.scale
        let w = max(b.width, over?.width ?? 0, under?.width ?? 0)
        let out = MathBox()
        out.add(b, x: (w - b.width) / 2, y: 0)
        let gap = size * 0.14
        if let over { out.add(over, x: (w - over.width) / 2, y: b.ascent + gap + over.descent) }
        if let under { out.add(under, x: (w - under.width) / 2, y: -(b.descent + gap + under.ascent)) }
        out.width = w
        return out
    }

    private func longArrow(_ right: Bool, _ over: MathBox?, _ under: MathBox?, _ lv: Level) -> MathBox {
        let size = em * lv.scale
        let w = max(over?.width ?? 0, under?.width ?? 0, size) + size * 0.7
        let y = axis * lv.scale, h = size * 0.13
        let p = CGMutablePath()
        p.move(to: CGPoint(x: size * 0.1, y: y))
        p.addLine(to: CGPoint(x: w - size * 0.1, y: y))
        let tip = right ? w - size * 0.1 : size * 0.1, back = right ? -h * 1.3 : h * 1.3
        p.move(to: CGPoint(x: tip + back, y: y + h))
        p.addLine(to: CGPoint(x: tip, y: y))
        p.addLine(to: CGPoint(x: tip + back, y: y - h))
        let b = MathBox()
        b.items = [.stroke(p, rule(lv))]
        b.width = w
        b.ascent = y + h
        b.descent = 0
        if let over { b.add(over, x: (w - over.width) / 2, y: y + size * 0.16 + over.descent) }
        if let under { b.add(under, x: (w - under.width) / 2, y: y - size * 0.16 - under.ascent) }
        return b
    }

    private func accent(_ m: String, _ inner: MathBox, _ lv: Level) -> MathBox {
        let size = em * lv.scale
        let b = MathBox()
        b.add(inner, x: 0, y: 0)
        b.width = inner.width
        let y = inner.ascent + size * 0.1
        let mid = inner.width / 2 + size * 0.05
        let p = CGMutablePath()
        switch m {
        case "→":
            let half = max(inner.width / 2 - size * 0.02, size * 0.2), h = size * 0.07
            p.move(to: CGPoint(x: mid - half, y: y + h))
            p.addLine(to: CGPoint(x: mid + half, y: y + h))
            p.move(to: CGPoint(x: mid + half - h * 1.5, y: y + h * 2))
            p.addLine(to: CGPoint(x: mid + half, y: y + h))
            p.addLine(to: CGPoint(x: mid + half - h * 1.5, y: y))
        case "ˆ", "ˇ":
            let half = min(max(inner.width * 0.32, size * 0.14), size * 0.7), h = size * 0.13
            let edge = m == "ˆ" ? y : y + h, peak = m == "ˆ" ? y + h : y
            p.move(to: CGPoint(x: mid - half, y: edge))
            p.addLine(to: CGPoint(x: mid, y: peak))
            p.addLine(to: CGPoint(x: mid + half, y: edge))
        case "˜":
            let half = min(max(inner.width * 0.35, size * 0.17), size * 0.8), h = size * 0.07
            p.move(to: CGPoint(x: mid - half, y: y))
            p.addCurve(to: CGPoint(x: mid + half, y: y + h), control1: CGPoint(x: mid - half * 0.4, y: y + h * 3), control2: CGPoint(x: mid + half * 0.4, y: y - h * 2))
        default:
            let r = size * 0.055
            for dx in m == "¨" ? [-size * 0.12, size * 0.12] : [0] {
                b.items.append(.fill(CGPath(ellipseIn: CGRect(x: mid + dx - r, y: y + size * 0.03, width: r * 2, height: r * 2), transform: nil)))
            }
        }
        if !p.isEmpty { b.items.append(.stroke(p, rule(lv))) }
        b.ascent = y + size * 0.18
        return b
    }

    private func brace(_ inner: MathBox, _ over: Bool, _ label: MathBox?, _ lv: Level) -> MathBox {
        let size = em * lv.scale
        let w = max(inner.width, label?.width ?? 0)
        let x = (w - inner.width) / 2
        let b = MathBox()
        b.add(inner, x: x, y: 0)
        let h = size * 0.3
        let y = over ? inner.ascent + size * 0.1 : -(inner.descent + size * 0.1)
        let s: CGFloat = over ? 1 : -1
        let m = w / 2, l = x, r = x + inner.width
        let q = min(h, inner.width / 6)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: l, y: y))
        p.addQuadCurve(to: CGPoint(x: l + q, y: y + s * h / 2), control: CGPoint(x: l, y: y + s * h / 2))
        p.addLine(to: CGPoint(x: m - q, y: y + s * h / 2))
        p.addQuadCurve(to: CGPoint(x: m, y: y + s * h), control: CGPoint(x: m, y: y + s * h / 2))
        p.addQuadCurve(to: CGPoint(x: m + q, y: y + s * h / 2), control: CGPoint(x: m, y: y + s * h / 2))
        p.addLine(to: CGPoint(x: r - q, y: y + s * h / 2))
        p.addQuadCurve(to: CGPoint(x: r, y: y), control: CGPoint(x: r, y: y + s * h / 2))
        b.items.append(.stroke(p, rule(lv)))
        if over { b.ascent = y + h } else { b.descent = -y + h }
        if let label {
            if over { b.add(label, x: (w - label.width) / 2, y: b.ascent + size * 0.1 + label.descent) } else {
                b.add(label, x: (w - label.width) / 2, y: -(b.descent + size * 0.1 + label.ascent))
            }
        }
        b.width = w
        return b
    }

    private mutating func grid(_ rows: [[MathNode]], _ l: String, _ r: String, _ align: MathNode.GridAlign, _ lv: Level) -> MathBox {
        let size = em * lv.scale
        let inside: Level = lv == .display && align != .center ? .display : lv == .display ? .text : lv
        let cells = rows.map { $0.map { layout($0, inside) } }
        let columns = cells.map(\.count).max() ?? 0
        var widths = [CGFloat](repeating: 0, count: columns)
        for row in cells { for (k, c) in row.enumerated() { widths[k] = max(widths[k], c.width) } }
        func columnGap(_ k: Int) -> CGFloat {
            switch align {
            case .aligned: k % 2 == 1 ? size * 0.28 : size * 1.4
            case .left: size * 0.9
            case .center: size * 0.8
            }
        }
        let inner = MathBox()
        var y: CGFloat = 0
        var baselines: [CGFloat] = []
        for (k, row) in cells.enumerated() {
            let up = row.map(\.ascent).max() ?? 0, down = row.map(\.descent).max() ?? 0
            let a = max(up, size * 0.72), d = max(down, size * 0.26)
            if k > 0 { y -= a + size * 0.3 }
            baselines.append(y)
            y -= d
        }
        let firstAscent = max(cells.first?.map(\.ascent).max() ?? 0, size * 0.72)
        let shift = axis * lv.scale - (firstAscent + y) / 2
        for (k, row) in cells.enumerated() {
            var x: CGFloat = 0
            for (j, c) in row.enumerated() {
                if j > 0 { x += columnGap(j) }
                let free = widths[j] - c.width
                let dx = align == .center ? free / 2 : align == .left ? 0 : (j % 2 == 0 && columns > 1 ? free : 0)
                inner.add(c, x: x + dx, y: baselines[k] + shift)
                x += widths[j]
            }
            inner.width = max(inner.width, x)
        }
        inner.ascent = max(inner.ascent, firstAscent + shift)
        inner.descent = max(inner.descent, -(y + shift))
        return l.isEmpty && r.isEmpty ? inner : fence(inner, l, r, lv)
    }

    // MARK: 伸缩括号

    private func fence(_ inner: MathBox, _ l: String, _ r: String, _ lv: Level) -> MathBox {
        let size = em * lv.scale, mid = axis * lv.scale
        // 括号以数学轴为中心，上下对称地包住内容
        let half = max(inner.ascent - mid, inner.descent + mid) + size * 0.06
        let b = MathBox()
        let pad = half < size * 0.56 ? size * 0.02 : size * 0.09
        if let d = delimiter(l, half: half, mid: mid, size: size, right: false, lv) {
            b.add(d, x: 0, y: 0)
            b.width = d.width + pad
        }
        b.add(inner, x: b.width, y: 0)
        b.width += inner.width
        if let d = delimiter(r, half: half, mid: mid, size: size, right: true, lv) {
            b.width += pad
            b.add(d, x: b.width, y: 0)
            b.width += d.width
        }
        return b
    }

    private func delimiter(_ c: String, half: CGFloat, mid: CGFloat, size: CGFloat, right: Bool, _ lv: Level) -> MathBox? {
        guard !c.isEmpty else { return nil }
        if half < size * 0.56 { return glyphs(c, size) }
        let t = rule(lv)
        let top = mid + half, bottom = mid - half, h = half * 2
        let b = MathBox()
        b.ascent = top
        b.descent = -bottom
        let p = CGMutablePath()
        func flip(_ x: CGFloat) -> CGFloat { right ? b.width - x : x }
        switch c {
        case "(", ")":
            // 月牙形：中间粗两头细
            b.width = size * 0.3 + min(h * 0.045, size * 0.16)
            let w = b.width, out = size * 0.04, thick = size * 0.1
            p.move(to: CGPoint(x: flip(w - size * 0.03), y: top))
            p.addCurve(to: CGPoint(x: flip(w - size * 0.03), y: bottom), control1: CGPoint(x: flip(out - w * 0.25), y: top - h * 0.28), control2: CGPoint(x: flip(out - w * 0.25), y: bottom + h * 0.28))
            p.addCurve(to: CGPoint(x: flip(w - size * 0.03), y: top), control1: CGPoint(x: flip(out - w * 0.25 + thick * 1.35), y: bottom + h * 0.28), control2: CGPoint(x: flip(out - w * 0.25 + thick * 1.35), y: top - h * 0.28))
            b.items = [.fill(p)]
        case "[", "]", "⌊", "⌋", "⌈", "⌉":
            b.width = size * 0.3
            let x = flip(size * 0.09), e = flip(size * 0.27)
            let hasTop = !"⌊⌋".contains(c), hasBottom = !"⌈⌉".contains(c)
            p.move(to: CGPoint(x: hasTop ? e : x, y: top))
            p.addLine(to: CGPoint(x: x, y: top))
            p.addLine(to: CGPoint(x: x, y: bottom))
            if hasBottom { p.addLine(to: CGPoint(x: e, y: bottom)) }
            b.items = [.stroke(p, t * 1.15)]
        case "{", "}":
            b.width = size * 0.42
            let x0 = flip(size * 0.06), xm = flip(size * 0.21), x1 = flip(size * 0.37), q = min(h * 0.2, size * 0.32)
            p.move(to: CGPoint(x: x1, y: top))
            p.addQuadCurve(to: CGPoint(x: xm, y: top - q), control: CGPoint(x: xm, y: top))
            p.addLine(to: CGPoint(x: xm, y: mid + q))
            p.addQuadCurve(to: CGPoint(x: x0, y: mid), control: CGPoint(x: xm, y: mid))
            p.addQuadCurve(to: CGPoint(x: xm, y: mid - q), control: CGPoint(x: xm, y: mid))
            p.addLine(to: CGPoint(x: xm, y: bottom + q))
            p.addQuadCurve(to: CGPoint(x: x1, y: bottom), control: CGPoint(x: xm, y: bottom))
            b.items = [.stroke(p, t * 1.25)]
        case "|", "‖":
            b.width = c == "|" ? size * 0.26 : size * 0.4
            for x in c == "|" ? [0.5] : [0.32, 0.68] {
                p.move(to: CGPoint(x: b.width * x, y: top))
                p.addLine(to: CGPoint(x: b.width * x, y: bottom))
            }
            b.items = [.stroke(p, t)]
        case "⟨", "⟩":
            b.width = size * 0.36
            p.move(to: CGPoint(x: flip(size * 0.29), y: top))
            p.addLine(to: CGPoint(x: flip(size * 0.08), y: mid))
            p.addLine(to: CGPoint(x: flip(size * 0.29), y: bottom))
            b.items = [.stroke(p, t)]
        default:
            return glyphs(c, size)
        }
        return b
    }
}
