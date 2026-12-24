import Foundation

/// 行内解析：强调、行内代码、链接、裸 URL、公式、少量 HTML。
///
/// `isOpen` = 这段文字还在流式生成：未闭合的样式按「会闭合」处理，还看不出是什么的符号先不给，
/// 这样同一个字一旦显示出来就不会再变样。
struct InlineParser {
    static func parse(_ source: [UInt16], isOpen: Bool = false) -> InlineText {
        var p = InlineParser(source, isOpen: isOpen)
        return p.run()
    }

    // MARK: 内部结构

    private enum Tok {
        /// `out` 里的一段普通文字
        case text(Int, Int)
        /// 强调定界符，`delims` 的下标
        case delim(Int)
        /// 样式开关：+1 / -1
        case style(InlineStyle, Int)
        case link(Int)
        case linkEnd
        case math(Int)
        /// `[` 占位，配对成功后改成 `.link`
        case bracket(isImage: Bool)
    }

    private struct Delim {
        var ch: UInt16
        var count: Int
        let original: Int
        let canOpen: Bool
        let canClose: Bool
        /// 流式时没等到闭合也按强调显示
        let canGuess: Bool
        var tok: Int
        var active = true
        /// 该位置开始 / 结束的样式次数：粗、斜、删
        var opens = (0, 0, 0)
        var closes = (0, 0, 0)
    }

    private struct Bracket {
        var tok: Int
        var source: Int
        var delimBase: Int
        var active = true
    }

    private let s: [UInt16]
    private var n: Int
    private let isOpen: Bool
    private var i = 0
    private var out: [UInt16] = []
    private var toks: [Tok] = []
    private var delims: [Delim] = []
    private var brackets: [Bracket] = []
    private var links: [String] = []
    private var maths: [String] = []

    /// 还没闭合的 `[`、公式最多憋这么多字，再长就当普通文字放出来
    private static let holdLink = 100
    private static let holdMath = 400

    private init(_ source: [UInt16], isOpen: Bool) {
        s = source
        n = source.count
        self.isOpen = isOpen
    }

    // MARK: 主循环

    private mutating func run() -> InlineText {
        if isOpen { n = Self.trimmedOpenEnd(s) }
        // 绝大多数段落没有特殊符号，直接返回
        if !s[0..<n].contains(where: Self.isSpecial) {
            if n == 0 { return InlineText() }
            return InlineText(units: Array(s[0..<n]), runs: [InlineRun(start: 0, end: n)])
        }
        out.reserveCapacity(n)
        loop: while i < n {
            let c = s[i]
            switch c {
            case 0x5C: if backslash() { break loop } // \
            case 0x60: if codeSpan() { break loop } // `
            case 0x2A, 0x5F, 0x7E: delimiter(c) // * _ ~
            case 0x5B: openBracket(isImage: false) // [
            case 0x21 where peek(1) == 0x5B: openBracket(isImage: true) // ![
            case 0x5D: if closeBracket() { break loop } // ]
            case 0x24: if dollar() { break loop } // $
            case 0x3C: angle() // <
            case 0x26: entity() // &
            case 0x68, 0x77: bareURL(c) // h w
            case 0x0A: newline()
            default:
                var j = i + 1
                while j < n, !Self.isSpecial(s[j]) { j += 1 }
                literal(i, j)
                i = j
            }
        }
        if isOpen { holdOpenBracket() }
        processEmphasis(from: 0, isLast: true)
        return assemble()
    }

    private static func isSpecial(_ c: UInt16) -> Bool {
        switch c {
        case 0x5C, 0x60, 0x2A, 0x5F, 0x7E, 0x5B, 0x5D, 0x21, 0x24, 0x3C, 0x26, 0x68, 0x77, 0x0A: true
        default: false
        }
    }

    /// 流式：结尾那几个符号还看不出是什么，先不显示，下一批字到了再说
    private static func trimmedOpenEnd(_ s: [UInt16]) -> Int {
        var n = s.count
        func escaped(_ k: Int) -> Bool {
            var c = 0, j = k - 1
            while j >= 0, s[j] == 0x5C { c += 1; j -= 1 }
            return c % 2 == 1
        }
        while n > 0 {
            let c = s[n - 1]
            if c == 0x2A || c == 0x5F || c == 0x7E || c == 0x60 || c == 0x24 || c == 0x5C || c == 0x3C || c == 0x0A {
                if c != 0x0A, escaped(n - 1) { break }
                n -= 1
            } else {
                break
            }
        }
        // 半个标签 `<br`、半个实体 `&nbs`、半个 `https:/`
        let tail = Array(s[max(0, n - 12)..<n])
        if let k = tail.lastIndex(of: 0x3C) {
            let rest = tail[(k + 1)...]
            if rest.allSatisfy({ CharClass.isASCIIAlnum($0) || $0 == 0x2F || $0 == 0x21 || $0 == 0x2D }) { return n - (tail.count - k) }
        }
        if let k = tail.lastIndex(of: 0x26) {
            let rest = tail[(k + 1)...]
            if rest.count <= 8, rest.allSatisfy({ CharClass.isASCIIAlnum($0) || $0 == 0x23 }) { return n - (tail.count - k) }
        }
        for len in stride(from: min(8, n), through: 1, by: -1) where n == len || !CharClass.isASCIIAlnum(s[n - len - 1]) {
            if urlStarts.contains(where: { $0.count >= len && $0.prefix(len).elementsEqual(s[(n - len)..<n]) }) { return n - len }
        }
        return n
    }

    private static let urlStarts = ["https://", "http://", "www."].map { Array($0.utf16) }

    private func peek(_ k: Int) -> UInt16? { i + k < n ? s[i + k] : nil }

    private mutating func literal(_ a: Int, _ b: Int) {
        guard b > a else { return }
        let lo = out.count
        out.append(contentsOf: s[a..<b])
        extendText(lo)
    }

    private mutating func literal(_ units: some Sequence<UInt16>) {
        let lo = out.count
        out.append(contentsOf: units)
        extendText(lo)
    }

    private mutating func extendText(_ lo: Int) {
        if case .text(let a, let b)? = toks.last, b == lo {
            toks[toks.count - 1] = .text(a, out.count)
        } else {
            toks.append(.text(lo, out.count))
        }
    }

    // MARK: 转义与换行

    private mutating func backslash() -> Bool {
        guard let c = peek(1) else {
            literal(i, i + 1)
            i += 1
            return false
        }
        if c == 0x28 || c == 0x5B { // \( \[
            let close: UInt16 = c == 0x28 ? 0x29 : 0x5D
            var j = i + 2
            while j + 1 < n, !(s[j] == 0x5C && s[j + 1] == close) { j += (s[j] == 0x5C ? 2 : 1) }
            if j + 1 < n {
                let body = Array(s[(i + 2)..<j])
                if Self.looksLikeMath(body) {
                    addMath(body)
                } else {
                    literal([c])
                    literal(i + 2, j)
                    literal([close])
                }
                i = j + 2
                return false
            }
            if isOpen, n - i <= Self.holdMath { return true }
        }
        if c == 0x0A {
            i += 1
            newline()
            return false
        }
        if CharClass.isASCIIPunct(c) {
            literal(i + 1, i + 2)
            i += 2
        } else {
            literal(i, i + 1)
            i += 1
        }
        return false
    }

    private mutating func newline() {
        // 行尾空格不要；AI 回答里的单个换行就是想换行，按换行显示
        while case .text(let a, let b)? = toks.last, b > a, b == out.count, out[b - 1] == 0x20 || out[b - 1] == 0x09 {
            out.removeLast()
            if b - 1 == a { toks.removeLast() } else { toks[toks.count - 1] = .text(a, b - 1) }
        }
        literal([0x0A])
        i += 1
        while i < n, s[i] == 0x20 || s[i] == 0x09 { i += 1 }
    }

    // MARK: 行内代码

    private mutating func codeSpan() -> Bool {
        var k = i
        while k < n, s[k] == 0x60 { k += 1 }
        let len = k - i
        var j = k
        while j < n {
            if s[j] == 0x60 {
                var e = j
                while e < n, s[e] == 0x60 { e += 1 }
                if e - j == len {
                    addCode(k, j)
                    i = e
                    return false
                }
                j = e
            } else {
                j += 1
            }
        }
        // 没闭合。流式时按代码显示到末尾；太长或跨行说明它只是个反引号
        if isOpen, k < n, !CharClass.isSpace(s[k]), n - k <= 200, !s[k..<n].contains(0x0A) {
            addCode(k, n)
            i = n
            return true
        }
        literal(i, k)
        i = k
        return false
    }

    private mutating func addCode(_ a: Int, _ b: Int) {
        var body = s[a..<b].map { $0 == 0x0A ? 0x20 : $0 }
        if body.count >= 2, body.first == 0x20, body.last == 0x20, body.contains(where: { $0 != 0x20 }) {
            body.removeFirst()
            body.removeLast()
        }
        toks.append(.style(.code, 1))
        literal(body)
        toks.append(.style(.code, -1))
    }

    // MARK: 强调

    private mutating func delimiter(_ c: UInt16) {
        var k = i
        while k < n, s[k] == c { k += 1 }
        let count = k - i
        if c == 0x7E, count != 2 { // 单个 ~ 是中文里的「3~5 天」，不当删除线
            literal(i, k)
            i = k
            return
        }
        let prev: UInt16 = i > 0 ? s[i - 1] : 0x0A
        // 流式时行尾符号已经剪掉，后面一定还有字
        let next: UInt16 = k < n ? s[k] : 0x0A
        let ps = CharClass.isSpace(prev), ns = CharClass.isSpace(next)
        let pp = CharClass.isPunct(prev), np = CharClass.isPunct(next)
        let pc = CharClass.isCJK(prev), nc = CharClass.isCJK(next)
        // 标准 flanking + 中文放行
        let left = !ns && (!np || ps || pp || pc)
        let right = !ps && (!pp || ns || np || nc)
        var canOpen: Bool, canClose: Bool
        if c == 0x5F {
            canOpen = left && (!right || pp)
            canClose = right && (!left || np)
        } else if count >= 2 {
            // `**` 很少有别的意思，只要不挨着空格就认：`**注意：**text`
            canOpen = !ns
            canClose = !ps
        } else {
            canOpen = left
            canClose = right
        }
        let guess = canOpen && (count >= 2 || !(CharClass.isASCIIAlnum(prev) || CharClass.isDigit(next)))
        delims.append(Delim(ch: c, count: count, original: count, canOpen: canOpen, canClose: canClose, canGuess: guess, tok: toks.count))
        toks.append(.delim(delims.count - 1))
        i = k
    }

    /// CommonMark 的 process emphasis：从左到右找闭合符，向左配最近的开启符
    private mutating func processEmphasis(from base: Int, isLast: Bool = false) {
        guard base < delims.count else { return }
        // 记住「往左找到这里都没有」，避免平方级回溯
        var bottoms: [Int: Int] = [:]
        var c = base
        while c < delims.count {
            guard delims[c].active, delims[c].canClose, delims[c].count > 0 else { c += 1; continue }
            let ch = delims[c].ch
            let key = Int(ch) << 4 | (delims[c].canOpen ? 8 : 0) | delims[c].original % 3
            let floor = max(base, bottoms[key] ?? base)
            var o = c - 1
            var found = -1
            while o >= floor {
                let d = delims[o]
                if d.active, d.canOpen, d.count > 0, d.ch == ch {
                    let odd = (d.canClose || delims[c].canOpen) && (d.original + delims[c].original) % 3 == 0
                        && !(d.original % 3 == 0 && delims[c].original % 3 == 0)
                    if !odd { found = o; break }
                }
                o -= 1
            }
            guard found >= 0 else {
                bottoms[key] = c
                if !delims[c].canOpen { delims[c].active = false }
                c += 1
                continue
            }
            let use = min(delims[found].count, delims[c].count) >= 2 ? 2 : 1
            pair(&delims[found].opens, ch, use)
            pair(&delims[c].closes, ch, use)
            delims[found].count -= use
            delims[c].count -= use
            for k in (found + 1)..<c { delims[k].active = false }
            if delims[c].count == 0 { c += 1 }
        }
        if !isLast { // 链接文字里的强调到此为止，不和外面配对
            for k in base..<delims.count { delims[k].active = false }
        } else if isOpen {
            for k in delims.indices where delims[k].active && delims[k].canGuess {
                while delims[k].count > 0 {
                    let use = delims[k].count >= 2 ? 2 : 1
                    pair(&delims[k].opens, delims[k].ch, use)
                    delims[k].count -= use
                }
            }
        }
    }

    private func pair(_ slot: inout (Int, Int, Int), _ ch: UInt16, _ use: Int) {
        if ch == 0x7E { slot.2 += 1 } else if use == 2 { slot.0 += 1 } else { slot.1 += 1 }
    }

    // MARK: 链接

    private mutating func openBracket(isImage: Bool) {
        brackets.append(Bracket(tok: toks.count, source: i, delimBase: delims.count))
        toks.append(.bracket(isImage: isImage))
        i += isImage ? 2 : 1
    }

    private mutating func closeBracket() -> Bool {
        guard let b = brackets.popLast() else {
            literal(i, i + 1)
            i += 1
            return false
        }
        if isOpen, i + 1 == n, b.active { // `[文字]` 后面是不是 `(` 还不知道
            brackets.append(b)
            return true
        }
        if b.active, peek(1) == 0x28 {
            switch destination(from: i + 2) {
            case .complete(let url, let end):
                finishLink(b, url: url)
                i = end
                return false
            case .pending where isOpen:
                finishLink(b, url: "")
                i = n
                return true
            default:
                break
            }
        }
        // 不是链接，按原文放回去
        literal(i, i + 1)
        i += 1
        return false
    }

    private mutating func finishLink(_ b: Bracket, url: String) {
        guard case .bracket(let isImage) = toks[b.tok] else { return }
        processEmphasis(from: b.delimBase)
        if isImage, b.tok == toks.count - 1 { literal("图片".utf16) }
        if url.isEmpty || Self.safeURL(url) != nil {
            links.append(Self.safeURL(url) ?? "")
            toks[b.tok] = .link(links.count - 1)
            toks.append(.linkEnd)
        } else {
            toks[b.tok] = .text(0, 0) // 不认识的协议：只留文字，不给点
        }
        for k in brackets.indices { brackets[k].active = false }
    }

    private enum Destination { case complete(String, Int), pending, invalid }

    /// 解析 `(url "标题")`，start 指向 `(` 之后
    private func destination(from start: Int) -> Destination {
        var j = start
        while j < n, CharClass.isSpace(s[j]) { j += 1 }
        guard j < n else { return .pending }
        var url: [UInt16] = []
        if s[j] == 0x3C {
            j += 1
            while j < n, s[j] != 0x3E {
                if s[j] == 0x0A { return .invalid }
                url.append(s[j])
                j += 1
            }
            guard j < n else { return .pending }
            j += 1
        } else {
            var depth = 0
            while j < n {
                let c = s[j]
                if c == 0x5C, j + 1 < n, CharClass.isASCIIPunct(s[j + 1]) {
                    url.append(s[j + 1])
                    j += 2
                    continue
                }
                if c == 0x28 { depth += 1 }
                if c == 0x29 {
                    if depth == 0 { break }
                    depth -= 1
                }
                if CharClass.isSpace(c) { break }
                url.append(c)
                j += 1
            }
            guard j < n else { return .pending }
        }
        while j < n, CharClass.isSpace(s[j]) { j += 1 }
        guard j < n else { return .pending }
        if s[j] == 0x22 || s[j] == 0x27 || s[j] == 0x28 {
            let q: UInt16 = s[j] == 0x28 ? 0x29 : s[j]
            j += 1
            while j < n, s[j] != q { j += s[j] == 0x5C ? 2 : 1 }
            guard j < n else { return .pending }
            j += 1
            while j < n, CharClass.isSpace(s[j]) { j += 1 }
            guard j < n else { return .pending }
        }
        guard s[j] == 0x29 else { return .invalid }
        return .complete(String(decoding: url, as: UTF16.self), j + 1)
    }

    /// 只放行网页和邮件。AI 写的 `file://`、自定义协议不能点。
    static func safeURL(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespaces)
        let lower = t.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:") { return t }
        if lower.hasPrefix("www.") { return "https://" + t }
        return nil
    }

    /// 流式：`[` 还没等到 `]`，从它开始先不显示
    private mutating func holdOpenBracket() {
        guard let b = brackets.first(where: { $0.active && n - $0.source <= Self.holdLink && !s[$0.source..<n].contains(0x0A) }),
              case .bracket = toks[b.tok] else { return }
        toks.removeSubrange(b.tok...)
        delims.removeAll { $0.tok >= b.tok }
    }

    private mutating func bareURL(_ c: UInt16) {
        let prevOK = i == 0 || !CharClass.isASCIIAlnum(s[i - 1])
        func has(_ p: String) -> Bool {
            var k = i
            for u in p.utf16 {
                guard k < n, s[k] == u || s[k] + 32 == u else { return false }
                k += 1
            }
            return k < n && CharClass.isASCIIAlnum(s[k])
        }
        let insideLink = brackets.contains { $0.active }
        guard prevOK, !insideLink, c == 0x68 ? (has("https://") || has("http://")) : has("www.") else {
            var j = i + 1
            while j < n, !Self.isSpecial(s[j]) { j += 1 }
            literal(i, j)
            i = j
            return
        }
        var j = i
        var parens = 0
        while j < n {
            let u = s[j]
            if u <= 0x20 || u >= 0x7F || u == 0x3C || u == 0x3E || u == 0x22 || u == 0x60 || u == 0x7C || u == 0x5C || u == 0x2A { break }
            if u == 0x28 { parens += 1 }
            if u == 0x29 {
                if parens == 0 { break }
                parens -= 1
            }
            if u == 0x5D || u == 0x5B { break }
            j += 1
        }
        let reachedEnd = j == n
        while j > i, [0x2E, 0x2C, 0x3A, 0x3B, 0x21, 0x3F, 0x27, 0x5F, 0x7E].contains(s[j - 1]) { j -= 1 }
        links.append(Self.safeURL(String(decoding: s[i..<j], as: UTF16.self)) ?? "")
        toks.append(.link(links.count - 1))
        literal(i, j)
        toks.append(.linkEnd)
        i = isOpen && reachedEnd ? n : j // 流式时结尾的句点可能还是网址的一部分，先不显示
    }

    // MARK: 公式

    private mutating func addMath(_ body: [UInt16]) {
        let src = String(decoding: body, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty else { return }
        maths.append(src)
        toks.append(.math(maths.count - 1))
    }

    private mutating func dollar() -> Bool {
        if peek(1) == 0x24 { // $$...$$
            var j = i + 2
            while j + 1 < n, !(s[j] == 0x24 && s[j + 1] == 0x24) { j += s[j] == 0x5C ? 2 : 1 }
            if j + 1 < n, j > i + 2 {
                addMath(Array(s[(i + 2)..<j]))
                i = j + 2
                return false
            }
            if isOpen, n - i <= Self.holdMath { return true }
            literal(i, i + 2)
            i += 2
            return false
        }
        let next = peek(1) ?? 0x20
        let prev: UInt16 = i > 0 ? s[i - 1] : 0x20
        if CharClass.isSpace(next) || CharClass.isASCIIAlnum(prev) {
            literal(i, i + 1)
            i += 1
            return false
        }
        var j = i + 1
        while j < n, s[j] != 0x0A {
            if s[j] == 0x5C { j += 2; continue }
            if s[j] == 0x24 {
                let after: UInt16 = j + 1 < n ? s[j + 1] : 0x20
                if !CharClass.isSpace(s[j - 1]), !CharClass.isASCIIAlnum(after) {
                    let body = Array(s[(i + 1)..<j])
                    if Self.looksLikeInlineMath(body) {
                        addMath(body)
                        i = j + 1
                        return false
                    }
                }
                break // 第一个 `$` 配不上，就当它是金额或变量
            }
            j += 1
        }
        // 没等到闭合：`$x^2` 先憋着，`$5` 直接当金额显示
        if isOpen, j >= n, !CharClass.isDigit(next), n - i <= 160, CharClass.isASCIILetter(next) || next == 0x5C || next == 0x28 || next == 0x7B || next == 0x7C || next == 0x2D {
            if Self.mayBecomeMath(s[(i + 1)..<n]) { return true }
        }
        literal(i, i + 1)
        i += 1
        return false
    }

    /// 还没闭合的 `$…`：连着两个普通单词或出现汉字，就不等了
    private static func mayBecomeMath(_ b: ArraySlice<UInt16>) -> Bool {
        if b.contains(0x5C) { return true }
        if b.contains(where: CharClass.isCJKLetter) { return false }
        var words = 0
        for w in b.split(whereSeparator: CharClass.isSpace) {
            words = w.count >= 3 && w.allSatisfy(CharClass.isASCIILetter) ? words + 1 : 0
            if words >= 2 { return false }
        }
        return true
    }

    private static func hasMathSign(_ b: [UInt16]) -> Bool {
        b.contains { c in
            switch c {
            case 0x5C, 0x5E, 0x5F, 0x3D, 0x2B, 0x2A, 0x3C, 0x3E, 0x7B, 0xD7, 0xF7, 0x2212, 0x2264, 0x2265, 0x2260, 0x2248: true
            default: false
            }
        }
    }

    /// `$...$` 里的内容像不像公式。金额（`$5 和 $10`）和 shell 变量要挡在外面。
    private static func looksLikeInlineMath(_ b: [UInt16]) -> Bool {
        guard let first = b.first else { return false }
        if hasMathSign(b) { return true }
        if b.contains(where: { CharClass.isCJK($0) }) { return false }
        if CharClass.isDigit(first) || first == 0x2E { return !b.contains(where: CharClass.isSpace) }
        // `$HOME 和 …`、`$foo bar$`：没有运算符又是一串单词，不是公式
        let words = b.split(whereSeparator: CharClass.isSpace)
        return words.count <= 3 && words.allSatisfy { $0.count <= 4 || !$0.allSatisfy(CharClass.isASCIILetter) }
    }

    /// `\[注意\]` 这种只是转义方括号
    private static func looksLikeMath(_ b: [UInt16]) -> Bool {
        hasMathSign(b) || b.contains { CharClass.isASCIIAlnum($0) || $0 == 0x2D || $0 == 0x2F }
    }

    // MARK: HTML 与实体

    private static let toggles: [String: InlineStyle] = [
        "b": .bold, "strong": .bold, "i": .italic, "em": .italic, "sup": .sup, "sub": .sub,
        "s": .strike, "del": .strike, "u": .underline, "ins": .underline, "kbd": .code, "code": .code,
    ]
    /// 只去掉标签，内容照常显示
    private static let ignored: Set<String> = ["p", "div", "span", "center", "font", "details", "summary", "small", "big", "mark", "a"]

    private mutating func angle() {
        // 自动链接 <https://…>
        var j = i + 1
        while j < n, s[j] != 0x3E, s[j] != 0x0A, s[j] != 0x3C { j += 1 }
        guard j < n, s[j] == 0x3E else {
            literal(i, i + 1)
            i += 1
            return
        }
        let inner = String(decoding: s[(i + 1)..<j], as: UTF16.self)
        if !inner.contains(" ") {
            let mail = inner.contains("@") && inner.contains(".") && !inner.contains(":") && !inner.contains("/")
            if let url = Self.safeURL(mail ? "mailto:" + inner : inner), !inner.lowercased().hasPrefix("www.") {
                links.append(url)
                toks.append(.link(links.count - 1))
                literal(inner.utf16)
                toks.append(.linkEnd)
                i = j + 1
                return
            }
        }
        if inner.hasPrefix("!--") {
            var e = i + 4
            while e + 2 < n, !(s[e] == 0x2D && s[e + 1] == 0x2D && s[e + 2] == 0x3E) { e += 1 }
            if e + 2 < n {
                i = e + 3
                return
            }
        }
        let closing = inner.hasPrefix("/")
        let name = inner.drop { $0 == "/" }.prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }.lowercased()
        let rest = inner.drop { $0 == "/" }.dropFirst(name.count)
        let wellFormed = rest.isEmpty || rest == "/" || rest.first == " "
        if wellFormed, name == "br" {
            i = j
            newline()
            return
        }
        if wellFormed, let style = Self.toggles[name] {
            toks.append(.style(style, closing ? -1 : 1))
            i = j + 1
            return
        }
        if wellFormed, Self.ignored.contains(name) {
            i = j + 1
            return
        }
        literal(i, i + 1)
        i += 1
    }

    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "copy": "©", "reg": "®", "trade": "™",
        "hellip": "…", "mdash": "—", "ndash": "–", "middot": "·", "times": "×", "divide": "÷", "deg": "°", "plusmn": "±",
        "larr": "←", "rarr": "→", "uarr": "↑", "darr": "↓", "harr": "↔", "bull": "•", "le": "≤", "ge": "≥", "ne": "≠", "infin": "∞",
        "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "laquo": "«", "raquo": "»", "yen": "¥", "euro": "€", "pound": "£", "cent": "¢",
        "emsp": "\u{2003}", "ensp": "\u{2002}", "check": "✓", "sect": "§", "para": "¶", "asymp": "≈", "equiv": "≡",
    ]

    private mutating func entity() {
        var j = i + 1
        while j < n, j - i <= 10, CharClass.isASCIIAlnum(s[j]) || s[j] == 0x23 { j += 1 }
        if j < n, s[j] == 0x3B {
            let name = String(decoding: s[(i + 1)..<j], as: UTF16.self)
            var value = Self.entities[name]
            if value == nil, name.hasPrefix("#") {
                let digits = name.dropFirst()
                let code = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                if let code, code != 0, let u = Unicode.Scalar(code) { value = String(Character(u)) }
            }
            if let value {
                literal(value.utf16)
                i = j + 1
                return
            }
        }
        literal(i, i + 1)
        i += 1
    }

    // MARK: 拼成结果

    private func assemble() -> InlineText {
        var r = InlineText()
        r.links = links
        r.maths = maths
        r.units.reserveCapacity(out.count)
        var bold = 0, italic = 0, strike = 0, code = 0, sup = 0, sub = 0, under = 0
        var link = -1

        func style() -> InlineStyle {
            var v: InlineStyle = []
            if bold > 0 { v.insert(.bold) }
            if italic > 0 { v.insert(.italic) }
            if strike > 0 { v.insert(.strike) }
            if code > 0 { v.insert(.code) }
            if sup > 0 { v.insert(.sup) }
            if sub > 0 { v.insert(.sub) }
            if under > 0 { v.insert(.underline) }
            return v
        }
        func emit(_ units: ArraySlice<UInt16>, math: Int = -1) {
            guard !units.isEmpty else { return }
            let start = r.units.count
            r.units.append(contentsOf: units)
            let st = style()
            if math < 0, let last = r.runs.last, last.style == st, last.link == link, last.math < 0 {
                r.runs[r.runs.count - 1].end = r.units.count
            } else {
                r.runs.append(InlineRun(start: start, end: r.units.count, style: st, link: link, math: math))
            }
        }

        for t in toks {
            switch t {
            case .text(let a, let b):
                emit(out[a..<b])
            case .delim(let k):
                let d = delims[k]
                bold -= d.closes.0
                italic -= d.closes.1
                strike -= d.closes.2
                if d.count > 0 { emit(ArraySlice(repeating: d.ch, count: d.count)) }
                bold += d.opens.0
                italic += d.opens.1
                strike += d.opens.2
            case .style(let st, let delta):
                switch st {
                case .bold: bold = max(0, bold + delta)
                case .italic: italic = max(0, italic + delta)
                case .strike: strike = max(0, strike + delta)
                case .code: code = max(0, code + delta)
                case .sup: sup = max(0, sup + delta)
                case .sub: sub = max(0, sub + delta)
                default: under = max(0, under + delta)
                }
            case .link(let k): link = k
            case .linkEnd: link = -1
            case .math(let k): emit([InlineText.attachment], math: k)
            case .bracket(let isImage): emit(isImage ? [0x21, 0x5B] : [0x5B])
            }
        }
        // 段首段尾的换行没有意义
        while r.units.last == 0x0A || (!isOpen && r.units.last == 0x20) {
            r.units.removeLast()
            r.runs[r.runs.count - 1].end -= 1
            if r.runs[r.runs.count - 1].end == r.runs[r.runs.count - 1].start { r.runs.removeLast() }
        }
        return r
    }
}
