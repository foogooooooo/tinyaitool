import AppKit
import CoreText

/// 文字的颜色角色。排版时只记角色，画的时候再按浅色 / 深色取色，切换外观不用重新排版。
enum ColorRole: Int {
    case text, secondary, muted, accent, bad
    case keyword, type, string, comment, number, function, attribute, property, tag, inserted, deleted

    init(_ kind: TokenKind) {
        switch kind {
        case .plain: self = .text
        case .keyword: self = .keyword
        case .type: self = .type
        case .string: self = .string
        case .comment: self = .comment
        case .number: self = .number
        case .function: self = .function
        case .attribute: self = .attribute
        case .property: self = .property
        case .tag: self = .tag
        case .inserted: self = .inserted
        case .deleted: self = .deleted
        }
    }
}

/// 字号、行高、间距。全部由正文字号推出来，按字号缓存。
@MainActor
final class MDStyle {
    let textSize: CGFloat
    /// 正文行高：中文约 1.6 倍
    let lineHeight: CGFloat
    let codeSize: CGFloat
    let codeLineHeight: CGFloat
    let tableSize: CGFloat
    let tableLineHeight: CGFloat
    /// 一个制表位 = 4 个等宽字符
    let codeParagraph: NSParagraphStyle

    let bulletColumn: CGFloat
    let orderedColumn: CGFloat
    let quoteColumn: CGFloat

    private var fonts: [FontKey: CTFont] = [:]
    private struct FontKey: Hashable {
        var size: CGFloat
        var style: InlineStyle
        var weight: CGFloat
        var slanted: Bool
    }

    private static var cache: [Double: MDStyle] = [:]
    static func of(_ size: Double) -> MDStyle {
        let key = (min(max(size, 8), 40) * 2).rounded() / 2
        if let s = cache[key] { return s }
        let s = MDStyle(key)
        cache[key] = s
        return s
    }

    private init(_ size: Double) {
        textSize = size
        lineHeight = (size * 1.62).rounded()
        codeSize = ((size * 0.9) * 2).rounded() / 2
        codeLineHeight = (codeSize * 1.55).rounded()
        tableSize = ((size * 0.96) * 2).rounded() / 2
        tableLineHeight = (tableSize * 1.55).rounded()
        bulletColumn = (size * 1.35).rounded()
        orderedColumn = (size * 1.75).rounded()
        quoteColumn = (size * 1.05).rounded()
        let mono = NSFont.monospacedSystemFont(ofSize: codeSize, weight: .regular)
        let p = NSMutableParagraphStyle()
        p.tabStops = []
        p.defaultTabInterval = mono.maximumAdvancement.width * 4
        codeParagraph = p
    }

    func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: textSize + 3.5
        case 2: textSize + 2
        case 3: textSize + 0.5
        default: textSize
        }
    }

    func headingLineHeight(_ level: Int) -> CGFloat { (headingSize(level) * 1.45).rounded() }

    /// 普通 / 粗 / 斜 / 代码的组合字体。中文没有真斜体，用轻微倾斜代替。
    func font(size: CGFloat, style: InlineStyle, weight: NSFont.Weight = .regular, cjk: Bool = false) -> CTFont {
        let relevant = style.intersection([.bold, .italic, .code])
        let slanted = cjk && style.contains(.italic)
        let key = FontKey(size: size, style: relevant, weight: weight.rawValue, slanted: slanted)
        if let f = fonts[key] { return f }
        let w = style.contains(.bold) ? NSFont.Weight(max(NSFont.Weight.semibold.rawValue, weight.rawValue)) : weight
        var f: NSFont
        if style.contains(.code) {
            f = .monospacedSystemFont(ofSize: size, weight: w)
        } else {
            f = .systemFont(ofSize: size, weight: w)
        }
        if style.contains(.italic), !slanted {
            f = NSFont(descriptor: f.fontDescriptor.withSymbolicTraits(.italic), size: size) ?? f
        }
        var ct = f as CTFont
        if slanted {
            var m = CGAffineTransform(a: 1, b: 0, c: 0.17, d: 1, tx: 0, ty: 0)
            ct = CTFontCreateCopyWithAttributes(ct, size, &m, nil)
        }
        fonts[key] = ct
        return ct
    }

    // MARK: 间距

    /// 两块之间的空隙。只看前后两块本身，所以流式时已经定下的间距不会再变。
    func gap(_ a: MDBlock, _ b: MDBlock) -> CGFloat {
        let u = textSize / 13.5
        func isHeading(_ k: MDBlock.Kind) -> Int? { if case .heading(let l, _) = k { l } else { nil } }
        func isBox(_ k: MDBlock.Kind) -> Bool {
            switch k {
            case .code, .table, .math: true
            default: false
            }
        }
        let gap: CGFloat
        if case .rule = a.kind { gap = 15 } else if case .rule = b.kind { gap = 15 } else if let l = isHeading(b.kind) {
            gap = isHeading(a.kind) != nil ? 9 : l <= 2 ? 20 : 16
        } else if isHeading(a.kind) != nil {
            gap = 7
        } else if isBox(a.kind) || isBox(b.kind) {
            gap = 11
        } else {
            let inList = b.nest.contains { $0.kind != .quote }
            let fromList = a.nest.contains { $0.kind != .quote }
            if inList, fromList, let x = a.nest.first(where: { $0.kind != .quote }), let y = b.nest.first(where: { $0.kind != .quote }), y.marker != nil,
               x.kind != y.kind {
                gap = 10 // 紧挨着的另一个列表
            } else if inList {
                gap = b.nest.contains { $0.marker != nil } ? (fromList ? 5 : 7) : 6
            } else {
                gap = 11
            }
        }
        return (gap * u).rounded()
    }
}
