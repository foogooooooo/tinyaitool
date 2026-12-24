import Foundation
import Testing
@testable import TinyAITool

/// 把解析结果写成一行文字，方便断言：粗 `<b>`、斜 `<i>`、删 `<s>`、代码 `<c>`、链接 `<a=url>`、公式 `<m:源码>`
enum MDDump {
    static func inline(_ t: InlineText) -> String {
        var o = ""
        for r in t.runs {
            if r.math >= 0 { o += "<m:\(t.maths[r.math])>"; continue }
            var tags: [String] = []
            if r.link >= 0 { tags.append("a=\(t.links[r.link])") }
            if r.style.contains(.bold) { tags.append("b") }
            if r.style.contains(.italic) { tags.append("i") }
            if r.style.contains(.strike) { tags.append("s") }
            if r.style.contains(.code) { tags.append("c") }
            if r.style.contains(.sup) { tags.append("sup") }
            if r.style.contains(.sub) { tags.append("sub") }
            let text = String(decoding: t.units[r.start..<r.end], as: UTF16.self)
            o += tags.isEmpty ? text : "<\(tags.joined(separator: ","))>\(text)</>"
        }
        return o
    }

    static func block(_ b: MDBlock) -> String {
        var o = ""
        for n in b.nest {
            switch n.kind {
            case .quote: o += "> "
            default:
                switch n.marker {
                case .bullet(let d): o += "*\(d) "
                case .number(let k, let p): o += "\(k)\(p ? ")" : ".") "
                case .task(let done): o += done ? "[x] " : "[ ] "
                case nil: o += "  "
                }
            }
        }
        switch b.kind {
        case .paragraph(let t): return o + "P(" + inline(t) + ")"
        case .heading(let l, let t): return o + "H\(l)(" + inline(t) + ")"
        case .code(let c): return o + "CODE[\(c.language)](" + c.source + ")"
        case .table(let t):
            let a = t.aligns.map { ["l", "c", "r"][Int($0.rawValue)] }.joined()
            return o + "TABLE[\(a)](" + t.rows.map { $0.map(inline).joined(separator: "¦") }.joined(separator: "//") + ")"
        case .math(let s): return o + "MATH(\(s))"
        case .rule: return o + "HR"
        }
    }

    static func parse(_ s: String, open: Bool = false) -> [String] {
        var p = MDParser()
        p.update(s, isOpen: open)
        return (p.closed + p.tail).map(block)
    }

    static func line(_ s: String, open: Bool = false) -> String { inline(InlineParser.parse(Array(s.utf16), isOpen: open)) }
}

@Suite struct MarkdownInlineTests {
    @Test(arguments: [
        ("普通文字", "普通文字"),
        ("a **b** c", "a <b>b</> c"),
        ("a *b* c", "a <i>b</> c"),
        ("***都有***", "<b,i>都有</>"),
        ("**粗里*斜*粗**", "<b>粗里</><b,i>斜</><b>粗</>"),
        ("~~删~~掉", "<s>删</>掉"),
        ("3~5 天，10~20 天", "3~5 天，10~20 天"),
        ("`a*b*c`", "<c>a*b*c</>"),
        ("`` a`b ``", "<c>a`b</>"),
        ("a_b_c 和 snake_case_name", "a_b_c 和 snake_case_name"),
        ("_强调_ 文字", "<i>强调</> 文字"),
        ("5 * 3 * 2", "5 * 3 * 2"),
        ("\\*不是斜体\\*", "*不是斜体*"),
        ("第一行  \n第二行", "第一行\n第二行"),
        ("第一行\\\n第二行", "第一行\n第二行"),
        ("第一行<br>第二行<br/>三", "第一行\n第二行\n三"),
        ("H<sub>2</sub>O，x<sup>2</sup>", "H<sub>2</>O，x<sup>2</>"),
        ("a &lt;b&gt; &amp; &#x4E2D;", "a <b> & 中"),
        ("a < b && c > d", "a < b && c > d"),
        ("List<String> 类型", "List<String> 类型"),
        ("", ""),
        ("**", "**"),
        ("****", "****"),
    ]) func basics(_ source: String, _ expected: String) { #expect(MDDump.line(source) == expected) }

    /// 中文紧挨着加粗和标点：标准 CommonMark 大多认不出来
    @Test(arguments: [
        ("这是**重点**内容", "这是<b>重点</>内容"),
        ("这是**“重点”**内容", "这是<b>“重点”</>内容"),
        ("**注意：**请先保存", "<b>注意：</>请先保存"),
        ("**Note:**text", "<b>Note:</>text"),
        ("使用**`glassEffect`**即可", "使用<b,c>glassEffect</>即可"),
        ("他说**（可能）**，然后**《书名》**。", "他说<b>（可能）</>，然后<b>《书名》</>。"),
        ("**a**、**b**和**c**", "<b>a</>、<b>b</>和<b>c</>"),
        ("这是*“强调”*的", "这是<i>“强调”</>的"),
        ("从~~原价¥99~~到¥59", "从<s>原价¥99</>到¥59"),
        ("🎉**好**👨‍👩‍👧", "🎉<b>好</>👨‍👩‍👧"),
    ]) func chineseFriendly(_ source: String, _ expected: String) { #expect(MDDump.line(source) == expected) }

    @Test(arguments: [
        ("[文字](https://a.com)", "<a=https://a.com>文字</>"),
        ("[文字](https://a.com \"标题\")。", "<a=https://a.com>文字</>。"),
        ("[**粗**链接](https://a.com/x_(y))", "<a=https://a.com/x_(y),b>粗</><a=https://a.com/x_(y)>链接</>"),
        ("看 https://a.com/b?c=1，以及", "看 <a=https://a.com/b?c=1>https://a.com/b?c=1</>，以及"),
        ("（https://a.com）", "（<a=https://a.com>https://a.com</>）"),
        ("见 https://a.com.", "见 <a=https://a.com>https://a.com</>."),
        ("www.apple.com", "<a=https://www.apple.com>www.apple.com</>"),
        ("<https://a.com>", "<a=https://a.com>https://a.com</>"),
        ("<me@a.com>", "<a=mailto:me@a.com>me@a.com</>"),
        ("数组 [1, 2] 和 [注]", "数组 [1, 2] 和 [注]"),
        ("![图](https://a.com/a.png)", "<a=https://a.com/a.png>图</>"),
        ("[危险](file:///etc/passwd)", "危险"),
        ("[脚本](javascript:alert(1))", "脚本"),
        ("[a]b](https://a.com)", "[a]b](<a=https://a.com>https://a.com</>)"),
    ]) func links(_ source: String, _ expected: String) { #expect(MDDump.line(source) == expected) }

    @Test(arguments: [
        ("质能方程 $E=mc^2$ 很有名", "质能方程 <m:E=mc^2> 很有名"),
        ("$5 和 $10", "$5 和 $10"),
        ("$5和$10", "$5和$10"),
        ("从 $5 涨到 $10，约 US$3", "从 $5 涨到 $10，约 US$3"),
        ("$5/月，一年 $50/年", "$5/月，一年 $50/年"),
        ("echo $HOME 和 $PATH", "echo $HOME 和 $PATH"),
        ("变量 $x$ 和 $\\alpha$", "变量 <m:x> 和 <m:\\alpha>"),
        ("共 $100$ 个", "共 <m:100> 个"),
        ("\\(a+b\\) 与 \\[c\\]", "<m:a+b> 与 <m:c>"),
        ("\\[注意\\]", "[注意]"),
        ("行内 $$x^2$$ 也行", "行内 <m:x^2> 也行"),
        ("没闭合 $x^2 的公式", "没闭合 $x^2 的公式"),
    ]) func math(_ source: String, _ expected: String) { #expect(MDDump.line(source) == expected) }
}

@Suite struct MarkdownBlockTests {
    private func p(_ s: String) -> [String] { MDDump.parse(s) }

    @Test func headingsAndParagraphs() {
        #expect(p("# 一\n## 二 ##\n正文\n\n第二段") == ["H1(一)", "H2(二)", "P(正文)", "P(第二段)"])
        #expect(p("##标题") == ["H2(标题)"])
        #expect(p("#标签 不是标题") == ["P(#标签 不是标题)"])
        #expect(p("标题\n===") == ["H1(标题)"])
        #expect(p("一段\n---\n下一段") == ["P(一段)", "HR", "P(下一段)"])
        #expect(p("***\n- - -\n___") == ["HR", "HR", "HR"])
        #expect(p("C#") == ["P(C#)"])
    }

    @Test func lists() {
        #expect(p("- a\n- b\n  - c\n    - d") == ["*0 P(a)", "*0 P(b)", "  *1 P(c)", "    *2 P(d)"])
        #expect(p("1. a\n2. b\n3. c") == ["1. P(a)", "2. P(b)", "3. P(c)"])
        #expect(p("1. a\n1. b\n1. c") == ["1. P(a)", "2. P(b)", "3. P(c)"])
        #expect(p("3) a\n4) b") == ["3) P(a)", "4) P(b)"])
        #expect(p("1. a\n  - 缩进少一格\n2. b") == ["1. P(a)", "  *1 P(缩进少一格)", "2. P(b)"])
        #expect(p("1. a\n    - 缩进多\n        - 更深") == ["1. P(a)", "  *1 P(缩进多)", "    *2 P(更深)"])
        #expect(p("- a\n\n  续段\n\n- b\n\n外面") == ["*0 P(a)", "  P(续段)", "*0 P(b)", "P(外面)"])
        #expect(p("- [ ] 没做\n- [x] 做完") == ["[ ] P(没做)", "[x] P(做完)"])
        #expect(p("步骤：\n1. 一\n2. 二") == ["P(步骤：)", "1. P(一)", "2. P(二)"])
        #expect(p("-\n- b") == ["*0 P()", "*0 P(b)"])
        #expect(p("- a\n续行") == ["*0 P(a\n续行)"])
        #expect(p("- - 双层") == ["*0 *1 P(双层)"])
        #expect(p("1. a\n\n```\nx\n```\n\n2. b") == ["1. P(a)", "CODE[](x)", "2. P(b)"])
        #expect(p("1. a\n\n   ```swift\n   let x\n     y\n   ```\n2. b") == ["1. P(a)", "  CODE[swift](let x\n  y)", "2. P(b)"])
        #expect(p("1. a\n   ```\n没缩进的代码\n   ```\n2. b") == ["1. P(a)", "  CODE[](没缩进的代码)", "2. P(b)"])
        #expect(p("温度 -5 度\n-5 度") == ["P(温度 -5 度\n-5 度)"])
        let deep = p("- 1\n  - 2\n    - 3\n      - 4\n        - 5")
        #expect(deep.last == "        *4 P(5)")
    }

    @Test func quotes() {
        #expect(p("> 一\n> 二") == ["> P(一\n二)"])
        #expect(p("> 外\n>\n> > 内") == ["> P(外)", "> > P(内)"])
        #expect(p("> - a\n> - b\n\n外") == ["> *0 P(a)", "> *0 P(b)", "P(外)"])
        #expect(p("> 懒\n续行") == ["> P(懒\n续行)"])
        #expect(p("> ```js\n> a\n> ```\n> 后") == ["> CODE[js](a)", "> P(后)"])
    }

    @Test func code() {
        #expect(p("```swift\nlet a = 1\n\n\tb\n```") == ["CODE[swift](let a = 1\n\n\tb)"])
        #expect(p("```\n没闭合") == ["CODE[](没闭合)"])
        #expect(p("~~~py title\n```\n~~~") == ["CODE[py](```)"])
        #expect(p("````md\n```\n内层\n```\n````") == ["CODE[md](```\n内层\n```)"])
        #expect(p("```a``` 行内") == ["P(<c>a</> 行内)"])
    }

    @Test func tables() {
        #expect(p("| a | b |\n|:--|--:|\n| 1 | **2** |\n| 3 |") == ["TABLE[lr](a¦b//1¦<b>2</>//3¦)"])
        #expect(p("说明：\n| a | b |\n|---|:-:|\n| 1 | 2 |\n\n后") == ["P(说明：)", "TABLE[lc](a¦b//1¦2)", "P(后)"])
        #expect(p("a | b\n--- | ---\n1 | 2") == ["TABLE[ll](a¦b//1¦2)"])
        #expect(p("| a | b |\n|---|---|\n| `x|y` | \\| |") == ["TABLE[ll](a¦b//<c>x|y</>¦|)"])
        #expect(p("| 只有一行 |") == ["P(| 只有一行 |)"])
        #expect(p("|  | b |\n|---|---|\n|  | 2 |") == ["TABLE[ll](¦b//¦2)"])
    }

    @Test func mathBlocks() {
        #expect(p("$$\nx^2\n$$\n后") == ["MATH(x^2)", "P(后)"])
        #expect(p("$$x^2$$") == ["MATH(x^2)"])
        #expect(p("\\[ a \\]") == ["MATH(a)"])
        #expect(p("\\[\na\nb\n\\]") == ["MATH(a\nb)"])
        #expect(p("$$ 没闭合\n\n后") == ["P($$ 没闭合)", "P(后)"])
        #expect(p("$$") == ["P($$)"])
    }

    @Test func edges() {
        #expect(p("") == [])
        #expect(p("   \n\n \t ") == [])
        #expect(p("a\r\n\r\nb\r\n- c") == ["P(a)", "P(b)", "*0 P(c)"])
        #expect(p("a\0b") == ["P(a\u{FFFD}b)"])
        #expect(p(String(repeating: "x", count: 5000)).count == 1)
        #expect(p(String(repeating: "> ", count: 200) + "深").count == 1)
        #expect(p(String(repeating: "**", count: 3000)).count == 1)
        #expect(p(String(repeating: "[", count: 3000)).count == 1)
        #expect(p(String(repeating: "*a **b ", count: 2000)).count == 1)
    }
}

@Suite struct MarkdownStreamingTests {
    static let document = DemoChatEngine.sample + """


    ### 小标题 **粗** `code`

    - 一级 **粗*斜*粗**
      - 二级 [链接](https://a.com/b) 后
        1. 三级 `x`
        2. 再来
    - [x] 完成
    - [ ] 没做

    > 引用 ~~删~~
    > > 内层 $a^2$

    ```python
    def f(x):
        return x  # 注释

    print("你好")
    ```

    $$
    \\frac{a}{b} = \\sqrt{x}
    $$

    质能 $E=mc^2$，价格 $5 和 $10，\\(x_1\\)。数组 [1, 2]，5 * 3。

    ---

    | 名称 | 数量 | 说明 |
    |:--|--:|:-:|
    | **苹果** | 3 | `a|b` |
    | 香蕉 | 12 | [看](https://b.com) |

    结尾：https://apple.com/mac 完。👨‍👩‍👧
    """

    /// 逐字喂和一次喂完，最终结果必须一样
    @Test(arguments: [1, 2, 3, 5, 7, 11]) func incrementalEqualsWhole(_ step: Int) {
        var whole = MDParser()
        whole.update(Self.document, isOpen: false)
        var inc = MDParser()
        let chars = Array(Self.document)
        var k = 0
        while k < chars.count {
            k = min(chars.count, k + step)
            inc.update(String(chars[..<k]), isOpen: true)
        }
        inc.update(Self.document, isOpen: false)
        #expect(inc.closed + inc.tail == whole.closed + whole.tail)
    }

    @Test func crlfSplitAcrossChunks() {
        var p = MDParser()
        p.update("a\r", isOpen: true)
        p.update("a\r\n", isOpen: true)
        p.update("a\r\n\r\nb", isOpen: false)
        #expect((p.closed + p.tail).map(MDDump.block) == ["P(a)", "P(b)"])
    }

    @Test(arguments: [
        ("这是**", "这是"), ("这是**重", "这是<b>重</>"), ("这是**重点*", "这是<b>重点</>"), ("这是**重点**", "这是<b>重点</>"),
        ("用 `co", "用 <c>co</>"), ("用 `", "用 "), ("~~删", "<s>删</>"),
        ("看 [文", "看 "), ("看 [文字]", "看 "), ("看 [文字](", "看 <a=>文字</>"), ("看 [文字](https://ap", "看 <a=>文字</>"),
        ("数组 [1, 2]", "数组 "), ("数组 [1, 2] ", "数组 [1, 2] "),
        ("5 *", "5 "), ("5 * 3", "5 * 3"), ("5*3 = 15", "5*3 = 15"),
        ("能量 $E=m", "能量 "), ("价格 $5 起", "价格 $5 起"), ("公式 \\(a+", "公式 "),
        ("一<b", "一"), ("a &am", "a "), ("见 https:/", "见 "), ("见 https://a", "见 <a=https://a>https://a</>"),
    ]) func unclosedInline(_ source: String, _ expected: String) { #expect(MDDump.line(source, open: true) == expected) }

    @Test(arguments: [
        ("正文\n#", ["P(正文)"]), ("正文\n- ", ["P(正文)"]), ("正文\n--", ["P(正文)"]), ("正文\n1.", ["P(正文)"]),
        ("正文\n``", ["P(正文)"]), ("正文\n```sw", ["P(正文)"]), ("```swift\n", ["CODE[swift]()"]),
        ("```\na\n``", ["CODE[](a)"]), ("```\na\n\n", ["CODE[](a)"]),
        ("正文\n| a |", ["P(正文)"]), ("正文\n| a | b |\n", ["P(正文)"]), ("正文\n| a | b |\n|--", ["P(正文)"]),
        ("| a | b |\n|---|---|\n", ["TABLE[ll](a¦b)"]), ("| a | b |\n|---|---|\n| ", ["TABLE[ll](a¦b)"]),
        ("| a | b |\n|---|---|\n| **1", ["TABLE[ll](a¦b//<b>1</>¦)"]),
        ("- [", []), ("- [x]", []), ("- [x] 做", ["[x] P(做)"]), ("> ", []), ("$$\nx", []), ("- a\n- ", ["*0 P(a)"]),
    ]) func ambiguousLineIsHeld(_ source: String, _ expected: [String]) { #expect(MDDump.parse(source, open: true) == expected) }

    /// 流式全程：已经显示出来的字和样式，后面不能变。
    @Test(arguments: [1, 2, 4, 6]) func shownTextNeverMutates(_ step: Int) {
        var p = MDParser()
        var last: [MDBlock] = []
        let chars = Array(Self.document)
        var k = 0
        var violations: [String] = []
        while k < chars.count {
            k = min(chars.count, k + step)
            p.update(String(chars[..<k]), isOpen: true)
            let now = p.closed + p.tail
            for (i, old) in last.enumerated() {
                guard i < now.count else { violations.append("第 \(i) 块消失：\(MDDump.block(old))"); continue }
                if let why = Self.mutation(from: old, to: now[i]) { violations.append("\(why)：\(MDDump.block(old)) → \(MDDump.block(now[i]))") }
            }
            last = now
        }
        #expect(violations.isEmpty, "\(violations.prefix(5))")
    }

    static func mutation(from a: MDBlock, to b: MDBlock) -> String? {
        if a.nest != b.nest { return "嵌套变了" }
        func grew(_ x: InlineText, _ y: InlineText) -> Bool {
            // 链接地址后补不算变
            func plain(_ t: InlineText) -> InlineText { var t = t; t.links = t.links.map { _ in "" }; return t }
            return plain(x).commonPrefix(with: plain(y)) == x.units.count || x.units.reversed().drop { $0 == 0x20 }.count <= plain(x).commonPrefix(with: plain(y))
        }
        switch (a.kind, b.kind) {
        case (.paragraph(let x), .paragraph(let y)): return grew(x, y) ? nil : "段落变了"
        case (.heading(let l, let x), .heading(let m, let y)): return l == m && grew(x, y) ? nil : "标题变了"
        case (.code(let x), .code(let y)):
            guard x.language == y.language, x.lines.count <= y.lines.count else { return "代码变了" }
            for (i, l) in x.lines.enumerated() where !y.lines[i].starts(with: l) { return "代码行变了" }
            return nil
        case (.table(let x), .table(let y)):
            guard x.aligns == y.aligns, x.rows.count <= y.rows.count else { return "表格变了" }
            for (i, r) in x.rows.enumerated() { for (j, c) in r.enumerated() where !grew(c, y.rows[i][j]) { return "单元格变了" } }
            return nil
        case (.math(let x), .math(let y)): return y.hasPrefix(x) ? nil : "公式变了"
        case (.rule, .rule): return nil
        default: return "类型变了"
        }
    }
}

@Suite struct LaTeXTests {
    @Test(arguments: [
        ("E = mc^2", "E = mc²"),
        ("\\frac{a}{b}", "a/b"),
        ("\\frac{a+b}{2c}", "(a + b)/2c"),
        ("x_1^2 + x_{n-1}", "x₁² + xₙ₋₁"),
        ("\\sqrt{x+1}", "√(x + 1)"),
        ("\\sqrt[3]{8} = 2", "∛8 = 2"),
        ("\\alpha \\leq \\beta", "α ≤ β"),
        ("\\sum_{i=1}^{n} i", "∑ᵢ₌₁ⁿ i"),
        ("\\sin x + \\cos y", "sin x + cos y"),
        ("a \\times b \\div c", "a × b ÷ c"),
        ("\\text{速度} = \\frac{s}{t}", "速度 = s/t"),
        ("\\mathbb{R}^n", "ℝⁿ"),
        ("f'(x)", "f′(x)"),
        ("\\left( \\frac{1}{2} \\right)", "(1/2)"),
        ("e^{i\\pi} + 1 = 0", "e^(iπ) + 1 = 0"),
        ("\\foo{x}", "\\foo{x}"),
        ("-1", "−1"),
    ]) func unicode(_ source: String, _ expected: String) { #expect(LaTeXParser.parse(source).unicode == expected) }

    @Test func neverCrashesOrHangs() {
        let odd = ["", "\\", "{", "}", "{{{", "}}}", "^", "_", "a^", "a_{", "\\frac", "\\frac{a", "\\sqrt[", "\\left(", "\\right)", "\\begin", "\\begin{", "\\begin{x}",
                   "\\end{x}", "&&&", "\\\\\\\\", "$", "%", "\\left", "a^^b", "a__b", "\\begin{pmatrix}1&2\\\\3", "\\text{", "\\sqrt[3", "\\hat", "\\not", "'''"]
        for s in odd { _ = LaTeXParser.parse(s).unicode }
        _ = LaTeXParser.parse(String(repeating: "{", count: 20000)).unicode
        _ = LaTeXParser.parse(String(repeating: "\\frac{", count: 5000)).unicode
        _ = LaTeXParser.parse(String(repeating: "x^", count: 5000)).unicode
    }
}
