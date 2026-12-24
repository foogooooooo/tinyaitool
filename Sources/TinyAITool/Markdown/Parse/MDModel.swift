import Foundation

/// 行内样式
struct InlineStyle: OptionSet, Hashable {
    let rawValue: UInt8
    static let bold = InlineStyle(rawValue: 1)
    static let italic = InlineStyle(rawValue: 2)
    static let strike = InlineStyle(rawValue: 4)
    static let code = InlineStyle(rawValue: 8)
    static let sup = InlineStyle(rawValue: 16)
    static let sub = InlineStyle(rawValue: 32)
    static let underline = InlineStyle(rawValue: 64)
}

/// 一段样式相同的文字。范围按 UTF-16 计，和 CoreText 一致。
struct InlineRun: Equatable {
    var start: Int
    var end: Int
    var style: InlineStyle = []
    /// `InlineText.links` 的下标，-1 = 不是链接
    var link: Int = -1
    /// `InlineText.maths` 的下标，-1 = 不是公式；公式在文字里占一个 U+FFFC
    var math: Int = -1
}

/// 解析好的行内文字：纯文字 + 样式段
struct InlineText: Equatable {
    var units: [UInt16] = []
    var runs: [InlineRun] = []
    /// 空字符串 = 地址还没收完
    var links: [String] = []
    /// LaTeX 源码（不含定界符）
    var maths: [String] = []

    var isEmpty: Bool { units.isEmpty }
    var string: String { String(decoding: units, as: UTF16.self) }

    static let attachment: UInt16 = 0xFFFC

    /// 和另一段文字从头开始相同的长度（文字和样式都相同才算）
    func commonPrefix(with other: InlineText) -> Int {
        let n = min(units.count, other.units.count)
        var i = 0
        units.withUnsafeBufferPointer { a in
            other.units.withUnsafeBufferPointer { b in
                while i < n, a[i] == b[i] { i += 1 }
            }
        }
        for (x, y) in zip(runs, other.runs) {
            if x.start >= i { break }
            let sameLink = (x.link < 0) == (y.link < 0)
                && (x.link < 0 || links[x.link] == other.links[y.link])
            let sameMath = (x.math < 0) == (y.math < 0)
                && (x.math < 0 || maths[x.math] == other.maths[y.math])
            if x.style != y.style || !sameLink || !sameMath { return min(i, x.start) }
            if x.end != y.end { return min(i, x.end, y.end) }
        }
        return i
    }
}

struct TableData: Equatable {
    enum Align: UInt8 { case left, center, right }
    var aligns: [Align]
    /// 第 0 行是表头；每行格数都等于 `aligns.count`
    var rows: [[InlineText]]
}

struct CodeData: Equatable {
    /// 围栏后面写的语言名，原样
    var language: String
    /// 原样保留 tab
    var lines: [[UInt16]]

    var source: String {
        String(decoding: Array(lines.joined(separator: [0x0A])), as: UTF16.self)
    }
}

/// 列表项前面的标记
enum Marker: Equatable {
    /// depth：第几层无序列表，从 0 起，决定圆点形状
    case bullet(depth: Int)
    case number(Int, paren: Bool)
    case task(done: Bool)
}

/// 块外面套着的容器，从外到内
struct Nest: Equatable {
    enum Kind: Equatable { case quote, bullet, ordered, task }
    var kind: Kind
    /// 同一个引用 / 列表项里的块 id 相同：竖线据此连成一条
    var id: Int
    /// 只有该列表项的第一块带标记
    var marker: Marker?
    /// 序号位数，决定缩进
    var digits: Int = 1
}

/// 排版的最小单位：引用、列表已经拍平，嵌套信息放在 `nest`
struct MDBlock: Equatable {
    enum Kind: Equatable {
        case paragraph(InlineText)
        case heading(Int, InlineText)
        case code(CodeData)
        case table(TableData)
        case math(String)
        case rule
    }
    var kind: Kind
    var nest: [Nest] = []
}
