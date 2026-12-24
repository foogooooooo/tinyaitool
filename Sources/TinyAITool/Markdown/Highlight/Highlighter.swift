import Foundation

enum TokenKind: UInt8 {
    case plain, keyword, type, string, comment, number, function, attribute, property, tag, inserted, deleted
}

struct CodeToken: Equatable {
    var start: Int
    var end: Int
    var kind: TokenKind
}

/// 跨行的状态：上一行结束时是不是还在注释 / 多行字符串 / 标签里。按行缓存，所以流式时只重算最后一行。
struct HighlightState: Equatable {
    /// 正在多行注释里，嵌套层数
    var comment = 0
    /// 正在第几种多行字符串里，-1 = 不在
    var string = -1
    /// 标记语言：在 `<tag …` 里面
    var inTag = false
    var tagQuote: UInt16 = 0
    /// 标记语言里嵌着的 css / js
    var embed: Embed = .none
    /// css：在 `{}` 里面
    var braces = 0
    enum Embed: UInt8 { case none, css, js }
}

/// 轻量分词器：一行进、一串带类型的区间出。不求语法完全正确，只求看着舒服、不闪。
struct Highlighter {
    let language: Language?

    init(_ name: String) { language = Language.named(name) }

    func tokens(_ s: [UInt16], state: inout HighlightState) -> [CodeToken] {
        guard let language else { return [] }
        var scan = Scan(s: s, state: state)
        switch language.family {
        case .code: scan.code(language, from: 0, to: s.count)
        case .markup: scan.markup()
        case .css: scan.css(from: 0, to: s.count)
        case .keyValue: scan.keyValue(language)
        case .diff: scan.diff()
        }
        state = scan.state
        return scan.merged
    }
}

// MARK: - 扫描

private struct Scan {
    let s: [UInt16]
    var state: HighlightState
    var out: [CodeToken] = []

    /// 相邻同类合并，去掉 plain
    var merged: [CodeToken] {
        var r: [CodeToken] = []
        for t in out where t.end > t.start && t.kind != .plain {
            if let l = r.last, l.end == t.start, l.kind == t.kind { r[r.count - 1].end = t.end } else { r.append(t) }
        }
        return r
    }

    mutating func add(_ a: Int, _ b: Int, _ k: TokenKind) { if b > a { out.append(CodeToken(start: a, end: b, kind: k)) } }

    func match(_ p: [UInt16], at i: Int, to end: Int) -> Bool {
        guard !p.isEmpty, i + p.count <= end else { return false }
        for k in 0..<p.count where s[i + k] != p[k] { return false }
        return true
    }

    static func isIdentStart(_ c: UInt16) -> Bool { CharClass.isASCIILetter(c) || c == 0x5F || c >= 0x80 }
    static func isIdent(_ c: UInt16) -> Bool { CharClass.isASCIIAlnum(c) || c == 0x5F || c >= 0x80 }

    func text(_ a: Int, _ b: Int) -> String { String(decoding: s[a..<b], as: UTF16.self) }

    func nextNonSpace(_ i: Int, _ end: Int) -> UInt16? {
        var k = i
        while k < end, s[k] == 0x20 || s[k] == 0x09 { k += 1 }
        return k < end ? s[k] : nil
    }

    // MARK: 类 C 语言

    mutating func code(_ l: Language, from: Int, to end: Int) {
        var i = from
        if state.comment > 0 { i = blockComment(l, from: i, contentAt: i, to: end) }
        if state.string >= 0, state.string < l.strings.count {
            let rule = l.strings[state.string]
            i = string(l, rule, index: state.string, from: i, contentAt: i, to: end)
        }
        var lineHead = !s[from..<min(i, end)].contains { $0 != 0x20 && $0 != 0x09 }
        /// 上一个有意义的字符是 `.`：后面是成员
        var afterDot = false
        /// 上一个关键字，用来认 `func 名字`、`class 名字`
        var previous = ""

        scan: while i < end {
            let c = s[i]
            if c == 0x20 || c == 0x09 { i += 1; continue }
            for p in l.lineComments where match(p, at: i, to: end) {
                // `#` 开头的注释要在行首或空格后面：`$#`、`a#b` 不算
                if p == [0x23], i > from, s[i - 1] != 0x20, s[i - 1] != 0x09, l.isShell { continue }
                add(i, end, .comment)
                break scan
            }
            if let b = l.blockComment, match(b.open, at: i, to: end) {
                state.comment = 1
                i = blockComment(l, from: i, contentAt: i + b.open.count, to: end)
                continue
            }
            if let k = l.strings.firstIndex(where: { match($0.open, at: i, to: end) }) {
                let rule = l.strings[k]
                if rule.isChar, !charLiteral(at: i, to: end) { // Rust 的生命周期 'a
                    var j = i + 1
                    while j < end, Self.isIdent(s[j]) { j += 1 }
                    add(i, j, .attribute)
                    i = max(j, i + 1)
                    continue
                }
                i = string(l, rule, index: k, from: i, contentAt: i + rule.open.count, to: end)
                afterDot = false
                lineHead = false
                continue
            }
            if l.isShell, lineHead, c == 0x2E || c == 0x2F || c == 0x7E { // ./run.sh、/usr/bin/env
                var j = i + 1
                while j < end, Self.isIdent(s[j]) || s[j] == 0x2E || s[j] == 0x2F || s[j] == 0x2D { j += 1 }
                add(i, j, .function)
                i = j
                lineHead = false
                continue
            }
            if CharClass.isDigit(c) || (c == 0x2E && i + 1 < end && CharClass.isDigit(s[i + 1]) && !afterDot) {
                var j = i + 1
                while j < end {
                    let d = s[j]
                    if Self.isIdent(d) || (d == 0x2E && j + 1 < end && CharClass.isDigit(s[j + 1])) { j += 1; continue }
                    if d == 0x2B || d == 0x2D, s[j - 1] | 32 == 0x65, c != 0x30 || i + 1 >= end || s[i + 1] | 32 != 0x78 { j += 1; continue }
                    break
                }
                add(i, j, .number)
                i = j
                afterDot = false
                lineHead = false
                continue
            }
            if l.isShell, c == 0x24 { // $VAR ${VAR} $1
                i = shellVariable(at: i, to: end)
                lineHead = false
                continue
            }
            if l.isShell, c == 0x2D, i > from, s[i - 1] == 0x20 || s[i - 1] == 0x09 { // --flag
                var j = i + 1
                while j < end, Self.isIdent(s[j]) || s[j] == 0x2D { j += 1 }
                if j > i + 1 { add(i, j, .attribute) }
                i = j
                continue
            }
            if c == 0x40 || (c == 0x23 && l.hashDirective) { // @attribute、#if
                var j = i + 1
                while j < end, Self.isIdent(s[j]) || (c == 0x40 && s[j] == 0x2E) { j += 1 }
                if c == 0x23, match([0x23, 0x5B], at: i, to: end) || match([0x23, 0x21, 0x5B], at: i, to: end) { // Rust #[derive(…)]
                    j = i + 1
                    var depth = 0
                    while j < end {
                        if s[j] == 0x5B { depth += 1 }
                        if s[j] == 0x5D { depth -= 1; if depth == 0 { j += 1; break } }
                        j += 1
                    }
                }
                if j > i + 1 {
                    add(i, j, .attribute)
                    let isInclude = text(i, j) == "#include" || text(i, j) == "#import"
                    if isInclude, let open = nextNonSpace(j, end), open == 0x3C {
                        add(j, end, .string)
                        break scan
                    }
                }
                i = max(j, i + 1)
                afterDot = false
                lineHead = false
                continue
            }
            if Self.isIdentStart(c) || (c == 0x24 && l.dollarIdent) {
                var j = i + 1
                while j < end, Self.isIdent(s[j]) || (s[j] == 0x24 && l.dollarIdent) || (l.isShell && (s[j] == 0x2D || s[j] == 0x2E || s[j] == 0x2F)) { j += 1 }
                let word = text(i, j)
                let key = l.ignoresCase ? word.lowercased() : word
                let next = j < end ? s[j] : 0
                var kind = TokenKind.plain
                if afterDot {
                    if next == 0x28 { kind = .function }
                } else if l.keywords.contains(key) {
                    kind = .keyword
                } else if l.constants.contains(key) {
                    kind = .number
                } else if l.types.contains(key) {
                    kind = .type
                } else if l.isShell {
                    if j < end, next == 0x3D { kind = .property } else if lineHead { kind = .function }
                } else if Language.declaresFunction.contains(previous) {
                    kind = .function
                } else if Language.declaresType.contains(previous) {
                    kind = .type
                } else if next == 0x28 || (next == 0x21 && l.bangMacro) {
                    kind = CharClass.isASCIILetter(c) && c < 0x61 && l.capitalTypes ? .type : .function
                    if next == 0x21 { j += 1 }
                } else if l.capitalTypes, c >= 0x41, c <= 0x5A, word.count > 1 || next == 0x3C {
                    // 全大写的当常量，不上色
                    if word.contains(where: \.isLowercase) || word.count == 1 { kind = .type }
                }
                add(i, j, kind)
                previous = kind == .keyword ? key : ""
                i = j
                afterDot = false
                lineHead = l.isShell && kind == .keyword && Language.shellHeads.contains(word)
                continue
            }
            afterDot = c == 0x2E || (l.arrowMember && c == 0x3E && i > from && s[i - 1] == 0x2D)
            if c != 0x2E, c != 0x3E, c != 0x3A { previous = "" }
            // 管道、分号后面又是命令
            lineHead = l.isShell && (c == 0x7C || c == 0x26 || c == 0x3B || (c == 0x28 && i > from && s[i - 1] == 0x24))
            i += 1
        }
    }

    private mutating func blockComment(_ l: Language, from: Int, contentAt: Int, to end: Int) -> Int {
        guard let b = l.blockComment else { state.comment = 0; return from }
        var i = contentAt
        while i < end {
            if match(b.close, at: i, to: end) {
                i += b.close.count
                state.comment -= 1
                if state.comment <= 0 {
                    state.comment = 0
                    add(from, i, .comment)
                    return i
                }
                continue
            }
            if b.nested, match(b.open, at: i, to: end) { state.comment += 1; i += b.open.count; continue }
            i += 1
        }
        add(from, end, .comment)
        return end
    }

    /// 从开引号扫到闭引号；里面的 `\(…)`、`${…}`、`{…}` 按代码上色
    private mutating func string(_ l: Language, _ r: StringRule, index: Int, from: Int, contentAt: Int, to end: Int) -> Int {
        var i = contentAt
        var mark = from
        state.string = -1
        while i < end {
            if match(r.close, at: i, to: end) {
                i += r.close.count
                add(mark, i, .string)
                return i
            }
            if let open = r.interpolation, match(open, at: i, to: end), !match([0x7B, 0x7B], at: i, to: end) || open != [0x7B] {
                let inner = i + open.count
                let closer: UInt16 = open.last == 0x28 ? 0x29 : 0x7D
                let opener = open.last!
                var depth = 1, j = inner
                while j < end {
                    if s[j] == opener { depth += 1 }
                    if s[j] == closer { depth -= 1; if depth == 0 { break } }
                    j += 1
                }
                if j < end {
                    add(mark, inner, .string)
                    let saved = state
                    state = HighlightState()
                    code(l, from: inner, to: j)
                    state = saved
                    mark = j
                    i = j + 1
                    continue
                }
            }
            if r.escapes, s[i] == 0x5C { i += 2; continue }
            if l.isShell, r.escapes, s[i] == 0x24, i + 1 < end, Self.isIdentStart(s[i + 1]) || s[i + 1] == 0x7B {
                add(mark, i, .string)
                i = shellVariable(at: i, to: end)
                mark = i
                continue
            }
            i += 1
        }
        add(mark, end, .string)
        if r.multiline { state.string = index }
        return end
    }

    /// `'a'`、`'\n'` 是字符；`'a` 是生命周期
    private func charLiteral(at i: Int, to end: Int) -> Bool {
        if i + 1 < end, s[i + 1] == 0x5C { return true }
        if i + 2 < end, s[i + 2] == 0x27 { return true }
        return i + 3 < end && s[i + 1] >= 0xD800 && s[i + 1] < 0xDC00 && s[i + 3] == 0x27
    }

    private mutating func shellVariable(at i: Int, to end: Int) -> Int {
        var j = i + 1
        guard j < end else { return j }
        if s[j] == 0x7B {
            while j < end, s[j] != 0x7D { j += 1 }
            j = min(end, j + 1)
        } else if s[j] == 0x28 {
            return j // $( 命令 )
        } else if Self.isIdentStart(s[j]) {
            while j < end, Self.isIdent(s[j]) { j += 1 }
        } else {
            j += 1
        }
        add(i, j, .property)
        return j
    }

    // MARK: HTML / XML

    mutating func markup() {
        var i = 0
        let n = s.count
        while i < n {
            if state.comment > 0 {
                let from = i
                while i < n, !match([0x2D, 0x2D, 0x3E], at: i, to: n) { i += 1 }
                if i < n { i += 3; state.comment = 0 }
                add(from, i, .comment)
                continue
            }
            if state.embed != .none, !state.inTag {
                // 嵌入的 css / js 到 `</` 为止
                var e = i
                while e < n, !(match([0x3C, 0x2F], at: e, to: n) && e + 2 < n && s[e + 2] | 32 == 0x73) { e += 1 }
                if state.embed == .css { css(from: i, to: e) } else { code(Language.javascript, from: i, to: e) }
                if e < n { state.embed = .none; state.comment = 0; state.string = -1; state.braces = 0 }
                i = e
                if e >= n { return }
            }
            if state.inTag {
                i = tagBody(i)
                continue
            }
            if match([0x3C, 0x21, 0x2D, 0x2D], at: i, to: n) {
                state.comment = 1
                add(i, min(n, i + 4), .comment)
                i += 4
                continue
            }
            if s[i] == 0x3C, i + 1 < n, CharClass.isASCIILetter(s[i + 1]) || s[i + 1] == 0x2F || s[i + 1] == 0x21 || s[i + 1] == 0x3F {
                var j = i + 1
                while j < n, CharClass.isASCIIAlnum(s[j]) || [0x2F, 0x21, 0x3F, 0x2D, 0x3A, 0x5F, 0x2E].contains(s[j]) { j += 1 }
                add(i, j, .tag)
                let name = text(i + 1, j).lowercased()
                state.embed = name == "style" ? .css : name == "script" ? .js : .none
                state.inTag = true
                i = j
                continue
            }
            if s[i] == 0x26 { // &nbsp;
                var j = i + 1
                while j < n, CharClass.isASCIIAlnum(s[j]) || s[j] == 0x23 { j += 1 }
                if j < n, s[j] == 0x3B { add(i, j + 1, .number); i = j + 1; continue }
            }
            i += 1
        }
    }

    private mutating func tagBody(_ start: Int) -> Int {
        var i = start
        let n = s.count
        while i < n {
            if state.tagQuote != 0 {
                let from = i
                while i < n, s[i] != state.tagQuote { i += 1 }
                if i < n { i += 1; state.tagQuote = 0 }
                add(from, i, .string)
                continue
            }
            let c = s[i]
            if c == 0x3E || match([0x2F, 0x3E], at: i, to: n) {
                let len = c == 0x3E ? 1 : 2
                add(i, i + len, .tag)
                if len == 2 { state.embed = .none }
                state.inTag = false
                return i + len
            }
            if c == 0x22 || c == 0x27 {
                add(i, i + 1, .string)
                state.tagQuote = c
                i += 1
                continue
            }
            if Self.isIdentStart(c) || c == 0x3A || c == 0x40 {
                var j = i + 1
                while j < n, Self.isIdent(s[j]) || s[j] == 0x2D || s[j] == 0x3A || s[j] == 0x2E { j += 1 }
                add(i, j, .property)
                i = j
                continue
            }
            i += 1
        }
        return i
    }

    // MARK: CSS

    mutating func css(from: Int, to end: Int) {
        var i = from
        /// 在值里（冒号后面）
        var inValue = false
        while i < end {
            if state.comment > 0 {
                let a = i
                while i < end, !match([0x2A, 0x2F], at: i, to: end) { i += 1 }
                if i < end { i += 2; state.comment = 0 }
                add(a, i, .comment)
                continue
            }
            let c = s[i]
            if match([0x2F, 0x2A], at: i, to: end) {
                state.comment = 1
                add(i, i + 2, .comment)
                i += 2
                continue
            }
            if c == 0x22 || c == 0x27 {
                var j = i + 1
                while j < end, s[j] != c { j += s[j] == 0x5C ? 2 : 1 }
                j = min(end, j + 1)
                add(i, j, .string)
                i = j
                continue
            }
            if c == 0x7B { state.braces += 1; inValue = false; i += 1; continue }
            if c == 0x7D { state.braces = max(0, state.braces - 1); inValue = false; i += 1; continue }
            if c == 0x3B { inValue = false; i += 1; continue }
            if c == 0x3A, state.braces > 0 { inValue = true; i += 1; continue }
            if c == 0x40 {
                var j = i + 1
                while j < end, Self.isIdent(s[j]) || s[j] == 0x2D { j += 1 }
                add(i, j, .keyword)
                i = j
                continue
            }
            if c == 0x23 || CharClass.isDigit(c) || (c == 0x2E && i + 1 < end && CharClass.isDigit(s[i + 1])) || (c == 0x2D && inValue && i + 1 < end && CharClass.isDigit(s[i + 1])) {
                var j = i + 1
                while j < end, Self.isIdent(s[j]) || s[j] == 0x2E || s[j] == 0x25 || (c == 0x23 && s[j] == 0x2D) { j += 1 }
                add(i, j, state.braces > 0 && (inValue || c != 0x23) ? .number : .type)
                i = j
                continue
            }
            if Self.isIdentStart(c) || c == 0x2D || c == 0x2E {
                var j = i + 1
                while j < end, Self.isIdent(s[j]) || s[j] == 0x2D { j += 1 }
                if inValue {
                    add(i, j, j < end && s[j] == 0x28 ? .function : .plain)
                } else {
                    // 大括号里、后面跟冒号的是属性名，其余是选择器
                    let isProperty = state.braces > 0 && nextNonSpace(j, end) == 0x3A
                    add(i, j, isProperty ? .property : .type)
                }
                i = j
                continue
            }
            i += 1
        }
    }

    // MARK: JSON / YAML / TOML

    mutating func keyValue(_ l: Language) {
        let n = s.count
        var i = 0
        // YAML / TOML 的键：行首到 `:` / `=`
        if l.name != "JSON" {
            var a = 0
            while a < n, s[a] == 0x20 || s[a] == 0x09 || (s[a] == 0x2D && a + 1 < n && s[a + 1] == 0x20) { a += 1 }
            if a < n, s[a] == 0x5B, l.name == "TOML" {
                add(a, n, .type)
                return
            }
            var b = a
            while b < n, Self.isIdent(s[b]) || [0x2D, 0x2E, 0x2F, 0x22, 0x27].contains(s[b]) { b += 1 }
            if b > a, let e = nextNonSpace(b, n), e == 0x3A || e == 0x3D {
                add(a, b, .property)
                i = b + 1
            }
        }
        while i < n {
            let c = s[i]
            if l.lineComments.contains(where: { match($0, at: i, to: n) }), i == 0 || s[i - 1] == 0x20 || l.name == "JSON" {
                add(i, n, .comment)
                return
            }
            if c == 0x22 || (c == 0x27 && l.name != "JSON") {
                var j = i + 1
                while j < n, s[j] != c { j += s[j] == 0x5C ? 2 : 1 }
                j = min(n, j + 1)
                add(i, j, nextNonSpace(j, n) == 0x3A ? .property : .string)
                i = j
                continue
            }
            if CharClass.isDigit(c) || (c == 0x2D && i + 1 < n && CharClass.isDigit(s[i + 1])) {
                var j = i + 1
                while j < n, Self.isIdent(s[j]) || s[j] == 0x2E || s[j] == 0x2B || (s[j] == 0x2D && s[j - 1] | 32 == 0x65) { j += 1 }
                if i == 0 || !Self.isIdent(s[i - 1]) { add(i, j, .number) }
                i = j
                continue
            }
            if Self.isIdentStart(c) {
                var j = i + 1
                while j < n, Self.isIdent(s[j]) { j += 1 }
                add(i, j, l.constants.contains(text(i, j).lowercased()) ? .keyword : .plain)
                i = j
                continue
            }
            i += 1
        }
    }

    mutating func diff() {
        guard let f = s.first else { return }
        switch f {
        case 0x2B: add(0, s.count, .inserted)
        case 0x2D: add(0, s.count, .deleted)
        case 0x40: add(0, s.count, .attribute)
        default: if text(0, min(5, s.count)) == "diff " || text(0, min(6, s.count)) == "index " { add(0, s.count, .comment) }
        }
    }
}
