import Foundation

/// LaTeX 公式的语法树。只覆盖 AI 回答里常见的写法；认不出的命令原样留在 `.unknown` 里，不丢内容。
indirect enum MathNode: Equatable {
    enum Class: Equatable { case ordinary, binary, relation, open, close, punct }
    /// 一个或几个字符。italic = 按数学变量用斜体
    case symbol(String, Class, italic: Bool)
    /// `\text{}`、数字等直立文字
    case text(String)
    /// 函数名 / 大算符。limits = 上下标放在正上正下
    case op(String, limits: Bool, large: Bool)
    case row([MathNode])
    case frac(MathNode, MathNode, line: Bool)
    case root(MathNode, index: MathNode?)
    case scripts(base: MathNode, sup: MathNode?, sub: MathNode?)
    /// 自动伸缩的括号，空字符串 = 不画
    case fenced(String, MathNode, String)
    case accent(String, MathNode)
    case overline(MathNode)
    case underline(MathNode)
    /// 上 / 下大括号，以及它的说明
    case brace(MathNode, over: Bool, label: MathNode?)
    case stack(MathNode, over: MathNode?, under: MathNode?)
    /// 矩阵、方程组、对齐环境
    case grid([[MathNode]], left: String, right: String, align: GridAlign)
    case boxed(MathNode)
    /// 以 em 计
    case space(Double)
    case unknown(String)

    enum GridAlign: Equatable { case center, left, aligned }
}

/// LaTeX → 语法树。任何输入都有结果，不会失败。
struct LaTeXParser {
    static func parse(_ source: String) -> MathNode {
        var p = LaTeXParser(source)
        return .row(p.rows(untilEnd: nil))
    }

    private let s: [Character]
    private var i = 0
    private var depth = 0

    private init(_ source: String) { s = Array(source) }

    // MARK: 语法

    /// 顶层可能直接写了 `\\` 或 `&`（AI 常忘写 aligned）
    private mutating func rows(untilEnd env: String?) -> [MathNode] {
        let table = grid(until: env)
        if table.count == 1, table[0].count == 1 { return [table[0][0]] }
        return [.grid(table, left: "", right: "", align: .aligned)]
    }

    private mutating func grid(until env: String?) -> [[MathNode]] {
        var rows: [[MathNode]] = [[]]
        var cell: [MathNode] = []
        func flush() { rows[rows.count - 1].append(.row(cell)); cell = [] }
        while i < s.count {
            if s[i] == "&" { i += 1; flush(); continue }
            if s[i] == "\\", i + 1 < s.count, s[i + 1] == "\\" {
                i += 2
                skipOptional()
                flush()
                rows.append([])
                continue
            }
            if startsWith("\\end") {
                let mark = i
                i += 4
                let name = braceText()
                if env == nil { cell.append(.unknown(String(s[mark..<i]))) ; continue }
                _ = name
                break
            }
            if s[i] == "}" { // 多余的右括号
                i += 1
                continue
            }
            if let n = scripted() { cell.append(n) }
        }
        flush()
        if rows.count > 1, let last = rows.last, last.allSatisfy({ $0 == .row([]) }) { rows.removeLast() }
        return rows
    }

    private mutating func skipOptional() {
        while i < s.count, s[i] == " " { i += 1 }
        if i < s.count, s[i] == "[", let e = s[i...].firstIndex(of: "]"), e - i < 12 { i = e + 1 }
    }

    /// 花括号里的一组，或单个记号
    private mutating func argument() -> MathNode {
        skipSpace()
        guard i < s.count else { return .row([]) }
        if s[i] == "{" { return group() }
        if s[i] == "}" { return .row([]) }
        return atom() ?? .row([])
    }

    private mutating func group() -> MathNode {
        i += 1
        var out: [MathNode] = []
        while i < s.count, s[i] != "}" {
            if s[i] == "&" { i += 1; continue }
            if startsWith("\\\\") { i += 2; out.append(.space(0.5)); continue }
            if let n = scripted() { out.append(n) }
        }
        if i < s.count { i += 1 }
        return out.count == 1 ? out[0] : .row(out)
    }

    private mutating func scripted() -> MathNode? {
        depth += 1
        defer { depth -= 1 }
        if depth > 24 { // 防止恶意嵌套把栈撑爆
            let rest = String(s[i...])
            i = s.count
            return .unknown(rest)
        }
        skipSpace()
        guard i < s.count, s[i] != "}" else { return nil }
        var base: MathNode
        if s[i] == "^" || s[i] == "_" { base = .row([]) } else {
            guard let a = atom() else { return nil }
            base = a
        }
        var sup: MathNode?, sub: MathNode?
        while true {
            skipSpace()
            guard i < s.count else { break }
            if s[i] == "^" {
                i += 1
                sup = join(sup, argument())
            } else if s[i] == "_" {
                i += 1
                sub = join(sub, argument())
            } else if s[i] == "'" {
                var n = 0
                while i < s.count, s[i] == "'" { n += 1; i += 1 }
                sup = join(sup, .symbol(String(repeating: "′", count: n), .ordinary, italic: false))
            } else if startsWith("\\limits") {
                i += 7
                if case .op(let name, _, let large) = base { base = .op(name, limits: true, large: large) }
            } else if startsWith("\\nolimits") {
                i += 9
                if case .op(let name, _, let large) = base { base = .op(name, limits: false, large: large) }
            } else { break }
        }
        if sup == nil, sub == nil { return base }
        if case .brace(let body, let over, nil) = base { return .brace(body, over: over, label: over ? sup : sub) }
        return .scripts(base: base, sup: sup, sub: sub)
    }

    /// 摊平成一行，避免 `x^x^x^…` 嵌套出几千层
    private func join(_ a: MathNode?, _ b: MathNode) -> MathNode {
        guard let a else { return b }
        if case .row(let items) = a { return .row(items + [b]) }
        return .row([a, b])
    }

    private mutating func atom() -> MathNode? {
        skipSpace()
        guard i < s.count else { return nil }
        let c = s[i]
        switch c {
        case "{": return group()
        case "\\": return command()
        case "~": i += 1; return .space(0.33)
        case "^", "_": i += 1; return nil
        case "%": // 注释
            while i < s.count, s[i] != "\n" { i += 1 }
            return nil
        case "$": i += 1; return nil
        default: break
        }
        if c.isNumber {
            var j = i
            while j < s.count, s[j].isNumber || ((s[j] == "." || s[j] == ",") && j + 1 < s.count && s[j + 1].isNumber) { j += 1 }
            defer { i = j }
            return .text(String(s[i..<j]))
        }
        i += 1
        if c.isASCII, c.isLetter { return .symbol(String(c), .ordinary, italic: true) }
        switch c {
        case "-": return .symbol("−", .binary, italic: false)
        case "+", "±", "×", "÷", "·": return .symbol(String(c), .binary, italic: false)
        case "*": return .symbol("∗", .binary, italic: false)
        case "/": return .symbol("/", .ordinary, italic: false)
        case "=", "<", ">", "≤", "≥", "≠", "≈", "→", ":", "∈": return .symbol(String(c), .relation, italic: false)
        case "(", "[": return .symbol(String(c), .open, italic: false)
        case ")", "]": return .symbol(String(c), .close, italic: false)
        case ",", ";", "，", "；": return .symbol(String(c), .punct, italic: false)
        default:
            // 连着的汉字放在一起
            if c.unicodeScalars.first.map({ $0.value > 0x2E80 }) == true {
                var t = String(c)
                while i < s.count, s[i].unicodeScalars.first.map({ $0.value > 0x2E80 }) == true { t.append(s[i]); i += 1 }
                return .text(t)
            }
            return .symbol(String(c), .ordinary, italic: c.isLetter)
        }
    }

    // MARK: 命令

    private mutating func command() -> MathNode? {
        let start = i
        i += 1
        guard i < s.count else { return .symbol("\\", .ordinary, italic: false) }
        if !(s[i].isASCII && s[i].isLetter) {
            let c = s[i]
            i += 1
            switch c {
            case ",": return .space(0.167)
            case ":", ">": return .space(0.222)
            case ";": return .space(0.278)
            case "!": return .space(-0.1)
            case " ", "\n": return .space(0.33)
            case "{": return .symbol("{", .open, italic: false)
            case "}": return .symbol("}", .close, italic: false)
            case "|": return .symbol("‖", .ordinary, italic: false)
            case "\\": return .space(0.5)
            case "(", ")", "[", "]": return nil
            default: return .symbol(String(c), .ordinary, italic: false)
            }
        }
        var name = ""
        while i < s.count, s[i].isASCII, s[i].isLetter { name.append(s[i]); i += 1 }
        if i < s.count, s[i] == "*" { i += 1 }

        if let g = LaTeXSymbols.greek[name] { return .symbol(g, .ordinary, italic: name.first!.isLowercase || name.hasPrefix("var")) }
        if let (t, k) = LaTeXSymbols.symbols[name] { return .symbol(t, k, italic: false) }
        if let t = LaTeXSymbols.bigOperators[name] { return .op(t, limits: !name.contains("int"), large: true) }
        if LaTeXSymbols.functions.contains(name) { return .op(name, limits: LaTeXSymbols.limitFunctions.contains(name), large: false) }

        switch name {
        case "frac", "dfrac", "tfrac", "cfrac":
            let a = argument(), b = argument()
            return .frac(a, b, line: true)
        case "binom", "dbinom", "tbinom":
            let a = argument(), b = argument()
            return .fenced("(", .frac(a, b, line: false), ")")
        case "sqrt":
            skipSpace()
            var index: MathNode?
            if i < s.count, s[i] == "[", let e = s[i...].firstIndex(of: "]") {
                index = Self.parse(String(s[(i + 1)..<e]))
                i = e + 1
            }
            return .root(argument(), index: index)
        case "text", "textrm", "mathrm", "textnormal", "mbox", "hbox", "textbf", "textit", "textsf", "mathsf", "texttt", "mathtt":
            return .text(textArgument())
        case "operatorname":
            return .op(textArgument(), limits: false, large: false)
        case "mathbf", "boldsymbol", "bm", "mathbb", "mathcal", "mathfrak", "mathscr", "mathit", "pmb", "bold":
            let a = argument()
            return a.mapLetters { LaTeXSymbols.styled($0, name) }
        case "displaystyle", "textstyle", "scriptstyle", "limits", "nolimits", "nonumber", "notag", "hline", "centering", "rm", "bf", "it":
            return .space(0)
        case "left": return leftRight()
        case "right": // 没有配对的 \left
            _ = delimiter()
            return nil
        case "middle": return .symbol(delimiter(), .ordinary, italic: false)
        case "big", "Big", "bigg", "Bigg", "bigl", "Bigl", "biggl", "Biggl", "bigr", "Bigr", "biggr", "Biggr", "bigm", "Bigm":
            let d = delimiter()
            return d.isEmpty ? nil : .symbol(d, "([{⟨⌊⌈".contains(d) ? .open : ")]}⟩⌋⌉".contains(d) ? .close : .ordinary, italic: false)
        case "overline", "bar": return .overline(argument())
        case "underline": return .underline(argument())
        case "hat", "widehat": return .accent("ˆ", argument())
        case "tilde", "widetilde": return .accent("˜", argument())
        case "vec", "overrightarrow": return .accent("→", argument())
        case "dot": return .accent("˙", argument())
        case "ddot": return .accent("¨", argument())
        case "check": return .accent("ˇ", argument())
        case "overbrace": return .brace(argument(), over: true, label: nil)
        case "underbrace": return .brace(argument(), over: false, label: nil)
        case "overset", "stackrel":
            let a = argument(), b = argument()
            return .stack(b, over: a, under: nil)
        case "underset":
            let a = argument(), b = argument()
            return .stack(b, over: nil, under: a)
        case "xrightarrow", "xleftarrow":
            skipSpace()
            var under: MathNode?
            if i < s.count, s[i] == "[", let e = s[i...].firstIndex(of: "]") {
                under = Self.parse(String(s[(i + 1)..<e]))
                i = e + 1
            }
            return .stack(.symbol(name == "xrightarrow" ? "⟶" : "⟵", .relation, italic: false), over: argument(), under: under)
        case "boxed", "fbox": return .boxed(argument())
        case "not":
            let a = argument()
            return a.mapLetters { $0 + "\u{338}" }
        case "phantom", "hphantom", "vphantom", "label", "tag": 
            let t = textArgument()
            return name == "tag" ? .text("　(\(t))") : .space(0)
        case "color", "textcolor":
            _ = textArgument()
            return name == "color" ? .space(0) : argument()
        case "pmod":
            return .row([.space(0.5), .text("(mod "), argument(), .text(")")])
        case "quad": return .space(1)
        case "qquad": return .space(2)
        case "enspace": return .space(0.5)
        case "thinspace": return .space(0.167)
        case "hspace", "vspace":
            _ = textArgument()
            return .space(0.5)
        case "begin": return environment()
        case "end":
            _ = braceText()
            return nil
        default: // 不认识的命令连同参数原样留着
            var end = i
            while i < s.count, s[i] == "{" {
                _ = braceText()
                end = i
            }
            return .unknown(String(s[start..<end]))
        }
    }

    private mutating func leftRight() -> MathNode {
        let l = delimiter()
        var out: [MathNode] = []
        while i < s.count {
            if startsWith("\\right"), i + 6 >= s.count || !(s[i + 6].isASCII && s[i + 6].isLetter) {
                i += 6
                return .fenced(l, .row(out), delimiter())
            }
            if s[i] == "&" { i += 1; continue }
            if startsWith("\\\\") { i += 2; out.append(.space(0.5)); continue }
            if s[i] == "}" { break }
            if let n = scripted() { out.append(n) }
        }
        return .fenced(l, .row(out), "")
    }

    private mutating func delimiter() -> String {
        skipSpace()
        guard i < s.count else { return "" }
        let c = s[i]
        if c == "\\" {
            i += 1
            guard i < s.count else { return "" }
            if !(s[i].isASCII && s[i].isLetter) {
                defer { i += 1 }
                return s[i] == "|" ? "‖" : String(s[i])
            }
            var name = ""
            while i < s.count, s[i].isASCII, s[i].isLetter { name.append(s[i]); i += 1 }
            return ["langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉", "lvert": "|", "rvert": "|",
                    "vert": "|", "lVert": "‖", "rVert": "‖", "Vert": "‖", "lbrace": "{", "rbrace": "}", "lbrack": "[", "rbrack": "]"][name] ?? ""
        }
        i += 1
        return c == "." ? "" : c == "<" ? "⟨" : c == ">" ? "⟩" : String(c)
    }

    private mutating func environment() -> MathNode {
        let name = braceText().replacingOccurrences(of: "*", with: "")
        if name == "array" || name == "tabular" { skipSpace(); if i < s.count, s[i] == "{" { _ = braceText() } }
        let g = grid(until: name)
        switch name {
        case "pmatrix": return .grid(g, left: "(", right: ")", align: .center)
        case "bmatrix": return .grid(g, left: "[", right: "]", align: .center)
        case "Bmatrix": return .grid(g, left: "{", right: "}", align: .center)
        case "vmatrix": return .grid(g, left: "|", right: "|", align: .center)
        case "Vmatrix": return .grid(g, left: "‖", right: "‖", align: .center)
        case "matrix", "smallmatrix", "array", "tabular": return .grid(g, left: "", right: "", align: .center)
        case "cases", "dcases": return .grid(g, left: "{", right: "", align: .left)
        case "rcases": return .grid(g, left: "", right: "}", align: .left)
        default: // aligned / align / gather / split / equation …
            if g.count == 1, g[0].count == 1 { return g[0][0] }
            return .grid(g, left: "", right: "", align: name.hasPrefix("gather") ? .center : .aligned)
        }
    }

    // MARK: 工具

    private mutating func skipSpace() { while i < s.count, s[i].isWhitespace { i += 1 } }

    private func startsWith(_ t: String) -> Bool {
        var k = i
        for c in t { guard k < s.count, s[k] == c else { return false }; k += 1 }
        return true
    }

    /// `{...}` 里的原文，处理嵌套
    private mutating func braceText() -> String {
        skipSpace()
        guard i < s.count, s[i] == "{" else { return "" }
        var d = 0
        let start = i + 1
        while i < s.count {
            if s[i] == "{" { d += 1 }
            if s[i] == "}" { d -= 1; if d == 0 { break } }
            i += 1
        }
        let t = String(s[min(start, s.count)..<max(min(start, s.count), min(i, s.count))])
        if i < s.count { i += 1 }
        return t
    }

    private mutating func textArgument() -> String {
        skipSpace()
        if i < s.count, s[i] != "{" { defer { i += 1 }; return String(s[i]) }
        return braceText().replacingOccurrences(of: "\\_", with: "_").replacingOccurrences(of: "\\%", with: "%")
            .replacingOccurrences(of: "\\&", with: "&").replacingOccurrences(of: "\\ ", with: " ").replacingOccurrences(of: "$", with: "")
    }
}

extension MathNode {
    func mapLetters(_ f: (String) -> String) -> MathNode {
        switch self {
        case .symbol(let t, let k, _): return .symbol(f(t), k, italic: false)
        case .text(let t): return .text(f(t))
        case .row(let a): return .row(a.map { $0.mapLetters(f) })
        case .scripts(let b, let p, let q): return .scripts(base: b.mapLetters(f), sup: p, sub: q)
        default: return self
        }
    }

    // MARK: 转成一行可读的 Unicode 文字（复制、朗读、行内放不下时用）

    var unicode: String {
        var out = ""
        write(to: &out)
        return out.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }

    private func write(to o: inout String) {
        switch self {
        case .symbol(let t, let k, _):
            switch k {
            case .relation: o += " \(t) "
            case .binary: o += o.isEmpty || o.hasSuffix(" ") || o.last.map { "([{,".contains($0) } == true ? t : " \(t) "
            case .punct: o += t + " "
            default: o += t
            }
        case .text(let t): o += t
        case .op(let t, _, let large):
            if !large, let l = o.last, l.isLetter || l.isNumber { o += " " }
            o += t
            if !large { o += " " }
        case .row(let a): for n in a { n.write(to: &o) }
        case .frac(let a, let b, _): o += a.grouped + "/" + b.grouped
        case .root(let a, let index):
            let mark: String
            switch index?.unicode {
            case nil: mark = "√"
            case "3": mark = "∛"
            case "4": mark = "∜"
            case let t?: mark = (LaTeXSymbols.superscript(t) ?? "(\(t))") + "√"
            }
            let body = a.unicode
            o += body.count == 1 ? mark + body : mark + "(\(body))"
        case .scripts(let b, let sup, let sub):
            var base = ""
            b.write(to: &base)
            while base.hasSuffix(" ") { base.removeLast() }
            o += base
            if let sub {
                let t = sub.unicode
                o += LaTeXSymbols.subscripted(t) ?? (t.count == 1 ? "_\(t)" : "_(\(t))")
            }
            if let sup {
                let t = sup.unicode
                o += LaTeXSymbols.superscript(t) ?? (t.count == 1 ? "^\(t)" : "^(\(t))")
            }
            if case .op = b { o += " " }
        case .fenced(let l, .frac(let a, let b, line: false), _): // 组合数
            o += l == "(" ? "C(\(a.unicode), \(b.unicode))" : "\(a.unicode)/\(b.unicode)"
        case .fenced(let l, let a, let r): o += l + a.unicode + r
        case .accent(let m, let a):
            let marks = ["ˆ": "\u{302}", "˜": "\u{303}", "→": "\u{20D7}", "˙": "\u{307}", "¨": "\u{308}", "ˇ": "\u{30C}"]
            o += a.unicode + (marks[m] ?? "")
        case .overline(let a):
            let t = a.unicode
            o += t.count <= 3 ? t.map { "\($0)\u{305}" }.joined() : "(\(t))\u{305}"
        case .underline(let a): o += a.unicode
        case .brace(let a, _, let label): o += a.unicode + (label.map { " (\($0.unicode))" } ?? "")
        case .stack(let a, let over, let under):
            o += a.unicode
            if let t = [over, under].compactMap({ $0?.unicode }).first(where: { !$0.isEmpty }) { o += "(\(t)) " }
        case .grid(let rows, let l, let r, let align):
            let lines = rows.map { row in row.map(\.unicode).joined(separator: align == .aligned ? " " : ", ") }
            o += l + lines.joined(separator: align == .aligned ? "\n" : "; ") + r
        case .boxed(let a): o += "[\(a.unicode)]"
        case .space(let w): if w >= 0.2 { o += w >= 1 ? "  " : " " }
        case .unknown(let t): o += t
        }
    }

    /// 分子分母：单个记号不加括号
    private var grouped: String {
        let t = unicode
        let simple = t.count == 1 || t.allSatisfy { $0.isNumber || $0 == "." } || !t.contains { " +−-/=".contains($0) }
        return simple ? t : "(\(t))"
    }
}

enum LaTeXSymbols {
    static let greek: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "omicron": "ο",
        "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ",
        "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ",
        "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
    ]

    static let bigOperators: [String: String] = [
        "sum": "∑", "prod": "∏", "coprod": "∐", "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
        "bigcup": "⋃", "bigcap": "⋂", "bigoplus": "⨁", "bigotimes": "⨂", "bigvee": "⋁", "bigwedge": "⋀",
    ]

    static let functions: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "coth",
        "log", "ln", "lg", "exp", "lim", "limsup", "liminf", "max", "min", "sup", "inf", "det", "dim", "ker", "deg", "gcd", "arg", "Pr", "hom",
        "argmax", "argmin",
    ]
    static let limitFunctions: Set<String> = ["lim", "limsup", "liminf", "max", "min", "sup", "inf", "det", "gcd", "Pr", "argmax", "argmin"]

    static let symbols: [String: (String, MathNode.Class)] = {
        var m: [String: (String, MathNode.Class)] = [:]
        func add(_ k: MathNode.Class, _ list: [String: String]) { for (n, t) in list { m[n] = (t, k) } }
        add(.binary, ["times": "×", "div": "÷", "pm": "±", "mp": "∓", "cdot": "⋅", "ast": "∗", "star": "⋆", "circ": "∘", "bullet": "∙",
                      "cup": "∪", "cap": "∩", "setminus": "∖", "wedge": "∧", "land": "∧", "vee": "∨", "lor": "∨", "oplus": "⊕",
                      "ominus": "⊖", "otimes": "⊗", "odot": "⊙", "bmod": "mod", "mod": "mod", "dagger": "†"])
        add(.relation, ["leq": "≤", "le": "≤", "leqslant": "⩽", "geq": "≥", "ge": "≥", "geqslant": "⩾", "neq": "≠", "ne": "≠", "approx": "≈",
                        "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝", "ll": "≪", "gg": "≫", "in": "∈", "notin": "∉",
                        "ni": "∋", "subset": "⊂", "subseteq": "⊆", "supset": "⊃", "supseteq": "⊇", "subsetneq": "⊊", "mid": "∣", "nmid": "∤",
                        "parallel": "∥", "perp": "⊥", "to": "→", "rightarrow": "→", "leftarrow": "←", "gets": "←", "leftrightarrow": "↔",
                        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔", "implies": "⟹", "impliedby": "⟸", "iff": "⟺",
                        "longrightarrow": "⟶", "Longrightarrow": "⟹", "longleftarrow": "⟵", "mapsto": "↦", "longmapsto": "⟼", "hookrightarrow": "↪",
                        "uparrow": "↑", "downarrow": "↓", "vdash": "⊢", "models": "⊨", "triangleq": "≜", "coloneqq": "≔", "doteq": "≐", "asymp": "≍",
                        "prec": "≺", "succ": "≻", "rightleftharpoons": "⇌", "colon": ":", "nearrow": "↗", "searrow": "↘", "lt": "<", "gt": ">"])
        add(.ordinary, ["infty": "∞", "partial": "∂", "nabla": "∇", "forall": "∀", "exists": "∃", "nexists": "∄", "emptyset": "∅",
                        "varnothing": "∅", "neg": "¬", "lnot": "¬", "angle": "∠", "triangle": "△", "square": "□", "hbar": "ℏ", "ell": "ℓ",
                        "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ", "wp": "℘", "prime": "′", "degree": "°", "top": "⊤", "bot": "⊥", "vert": "|", "Vert": "‖",
                        "ldots": "…", "dots": "…", "cdots": "⋯", "dotsc": "…", "dotsb": "⋯", "vdots": "⋮", "ddots": "⋱", "therefore": "∴", "because": "∵",
                        "checkmark": "✓", "clubsuit": "♣", "heartsuit": "♥", "diamondsuit": "♦", "spadesuit": "♠", "imath": "ı", "jmath": "ȷ",
                        "surd": "√", "blacksquare": "■", "qed": "∎", "Box": "□", "Diamond": "◇", "backslash": "\\", "S": "§", "copyright": "©", "pounds": "£"])
        add(.open, ["langle": "⟨", "lfloor": "⌊", "lceil": "⌈", "lbrace": "{", "lbrack": "[", "lvert": "|", "lVert": "‖"])
        add(.close, ["rangle": "⟩", "rfloor": "⌋", "rceil": "⌉", "rbrace": "}", "rbrack": "]", "rvert": "|", "rVert": "‖"])
        return m
    }()

    static func superscript(_ t: String) -> String? { mapped(t, sups) }
    static func subscripted(_ t: String) -> String? { mapped(t, subs) }

    private static func mapped(_ t: String, _ table: [Character: Character]) -> String? {
        var o = ""
        for c in t where c != " " {
            guard let m = table[c] else { return nil }
            o.append(m)
        }
        return o.isEmpty ? nil : o
    }

    private static let sups: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "−": "⁻", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ", "a": "ᵃ", "b": "ᵇ", "c": "ᶜ", "d": "ᵈ",
        "e": "ᵉ", "f": "ᶠ", "g": "ᵍ", "h": "ʰ", "j": "ʲ", "k": "ᵏ", "l": "ˡ", "m": "ᵐ", "o": "ᵒ", "p": "ᵖ", "r": "ʳ", "s": "ˢ",
        "t": "ᵗ", "u": "ᵘ", "v": "ᵛ", "w": "ʷ", "x": "ˣ", "y": "ʸ", "z": "ᶻ", "T": "ᵀ", "′": "′", "∗": "*", "°": "°", "∘": "°",
    ]
    private static let subs: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "−": "₋", "-": "₋", "=": "₌", "(": "₍", ")": "₎", "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ",
        "l": "ₗ", "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ", "s": "ₛ", "t": "ₜ", "u": "ᵤ", "v": "ᵥ", "x": "ₓ",
    ]

    /// `\mathbb{R}` 等字体命令 → 对应的 Unicode 数学字母
    static func styled(_ t: String, _ font: String) -> String {
        let fixed: [String: [Character: Character]] = [
            "mathbb": ["C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ"],
            "mathcal": ["B": "ℬ", "E": "ℰ", "F": "ℱ", "H": "ℋ", "I": "ℐ", "L": "ℒ", "M": "ℳ", "R": "ℛ", "e": "ℯ", "g": "ℊ", "o": "ℴ"],
            "mathfrak": ["C": "ℭ", "H": "ℌ", "I": "ℑ", "R": "ℜ", "Z": "ℨ"],
        ]
        let name = font == "mathscr" ? "mathcal" : font
        let base: (upper: UInt32, lower: UInt32, digit: UInt32?)
        switch name {
        case "mathbf", "bold": base = (0x1D400, 0x1D41A, 0x1D7CE)
        case "boldsymbol", "bm", "pmb": base = (0x1D468, 0x1D482, 0x1D7CE)
        case "mathbb": base = (0x1D538, 0x1D552, 0x1D7D8)
        case "mathcal": base = (0x1D49C, 0x1D4B6, nil)
        case "mathfrak": base = (0x1D504, 0x1D51E, nil)
        case "mathit": base = (0x1D434, 0x1D44E, nil)
        default: return t
        }
        var o = ""
        for c in t {
            if let f = fixed[name]?[c] { o.append(f); continue }
            guard let v = c.unicodeScalars.first?.value, c.isASCII else { o.append(c); continue }
            var u: UInt32?
            if v >= 0x41, v <= 0x5A { u = base.upper + v - 0x41 }
            if v >= 0x61, v <= 0x7A { u = name == "mathit" && v == 0x68 ? 0x210E : base.lower + v - 0x61 }
            if v >= 0x30, v <= 0x39, let d = base.digit { u = d + v - 0x30 }
            if let u, let sc = Unicode.Scalar(u) { o.unicodeScalars.append(sc) } else { o.append(c) }
        }
        return o
    }
}
