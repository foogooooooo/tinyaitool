import Foundation

/// UTF-16 单元的分类。行内解析只在定界符两侧查，不需要很快。
enum CharClass {
    @inline(__always) static func isSpace(_ c: UInt16) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xA0 || c == 0x3000 || (c >= 0x2000 && c <= 0x200A) || c == 0x202F
    }

    @inline(__always) static func isDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }

    @inline(__always) static func isASCIILetter(_ c: UInt16) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) }

    @inline(__always) static func isASCIIAlnum(_ c: UInt16) -> Bool { isDigit(c) || isASCIILetter(c) }

    @inline(__always) static func isASCIIPunct(_ c: UInt16) -> Bool {
        (c >= 0x21 && c <= 0x2F) || (c >= 0x3A && c <= 0x40) || (c >= 0x5B && c <= 0x60) || (c >= 0x7B && c <= 0x7E)
    }

    /// 中日韩文字和全角标点。CommonMark 的 flanking 规则默认单词之间有空格，中文没有，要单独放行。
    @inline(__always) static func isCJK(_ c: UInt16) -> Bool {
        (c >= 0x2E80 && c <= 0x9FFF) || (c >= 0xAC00 && c <= 0xD7AF) || (c >= 0xF900 && c <= 0xFAFF)
            || (c >= 0xFF00 && c <= 0xFFEF) || (c >= 0xD840 && c <= 0xD88F)
            || c == 0x2018 || c == 0x2019 || c == 0x201C || c == 0x201D || c == 0x2014 || c == 0x2026 || c == 0xB7
    }

    /// 汉字、假名、谚文（不含标点）
    @inline(__always) static func isCJKLetter(_ c: UInt16) -> Bool {
        (c >= 0x3040 && c <= 0x30FF) || (c >= 0x3400 && c <= 0x9FFF) || (c >= 0xAC00 && c <= 0xD7AF) || (c >= 0xF900 && c <= 0xFAFF)
            || (c >= 0xD840 && c <= 0xD88F)
    }

    static func isPunct(_ c: UInt16) -> Bool {
        if c < 0x80 { return isASCIIPunct(c) }
        guard let u = Unicode.Scalar(c) else { return false }
        switch u.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
             .finalPunctuation, .otherPunctuation, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            return true
        default:
            return false
        }
    }
}
