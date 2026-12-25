import AppKit
import SwiftUI
import Testing
@testable import TinyAITool

@Suite struct MarkdownHighlightTests {
    /// 「文字:类型」列表，方便比对
    private func kinds(_ code: String, _ language: String) -> [String] {
        let h = Highlighter(language)
        var state = HighlightState()
        return code.components(separatedBy: "\n").flatMap { line -> [String] in
            let u = Array(line.utf16)
            return h.tokens(u, state: &state).map { String(decoding: u[$0.start..<$0.end], as: UTF16.self) + ":\($0.kind)" }
        }
    }

    @Test(arguments: [
        ("swift", "let x: Int = 3 // 注释", ["let:keyword", "Int:type", "3:number", "// 注释:comment"]),
        ("python", "def f(a): return 'x'  # 注", ["def:keyword", "f:function", "return:keyword", "'x':string", "# 注:comment"]),
        ("js", "const s = `a${b}c`;", ["const:keyword", "`a${:string", "}c`:string"]),
        ("ts", "let n: number = null", ["let:keyword", "number:keyword", "null:number"]),
        ("bash", "echo \"$HOME\" --all", ["echo:function", "\":string", "$HOME:property", "\":string", "--all:attribute"]),
        ("json", "{\"a\": [1, true, \"b\"]}", ["\"a\":property", "1:number", "true:keyword", "\"b\":string"]),
        ("html", "<a href=\"x\">字</a>", ["<a:tag", "href:property", "\"x\":string", ">:tag", "</a>:tag"]),
        ("css", ".a { color: #fff; }", [".a:type", "color:property", "#fff:number"]),
        ("sql", "select * from t where a = 'b' -- 注", ["select:keyword", "from:keyword", "where:keyword", "'b':string", "-- 注:comment"]),
        ("go", "func main() { x := 1 }", ["func:keyword", "main:function", "1:number"]),
        ("rust", "fn f<'a>() -> bool { true }", ["fn:keyword", "f:function", "'a:attribute", "bool:type", "true:number"]),
        ("java", "public class A {}", ["public:keyword", "class:keyword", "A:type"]),
        ("c", "#include <stdio.h>", ["#include:attribute", "<stdio.h>:string"]),
        ("cpp", "int x = 0; /* 注 */", ["int:type", "0:number", "/* 注 */:comment"]),
    ]) func languages(_ language: String, _ code: String, _ want: [String]) {
        let got = kinds(code, language)
        // 关键的词都认出来就行；相邻同类会合并
        for w in want {
            let (t, k) = (w.prefix(upTo: w.lastIndex(of: ":")!), w.suffix(from: w.lastIndex(of: ":")!))
            #expect(got.contains { $0.hasSuffix(k) && $0.contains(t) }, "\(language) 缺 \(w)，得到 \(got)")
        }
    }

    /// 多行注释 / 字符串跨行
    @Test func stateCrossesLines() {
        #expect(kinds("a /* 1\n2 */ let", "swift") == ["/* 1:comment", "2 */:comment", "let:keyword"])
        #expect(kinds("x = \"\"\"a\nb\"\"\"\nreturn", "python").suffix(2) == ["b\"\"\":string", "return:keyword"])
    }

    /// 任意前缀都不越界、不崩；不认识的语言不上色
    @Test func anyPrefixIsSafe() {
        let samples = MarkdownDemo.languages.components(separatedBy: "```").filter { $0.contains("\n") && $0.first?.isLetter == true }
        #expect(samples.count >= 10)
        for s in samples {
            let language = String(s.prefix { $0 != "\n" })
            let line = Array(s.dropFirst(language.count + 1).utf16)
            for n in 0...line.count {
                var state = HighlightState()
                let cut = line[..<n].split(separator: 0x0A, omittingEmptySubsequences: false).last.map(Array.init) ?? []
                let tokens = Highlighter(language).tokens(cut, state: &state)
                #expect(tokens.allSatisfy { $0.start < $0.end && $0.end <= cut.count })
                #expect(zip(tokens, tokens.dropFirst()).allSatisfy { $0.end <= $1.start })
            }
        }
        #expect(kinds("let a = 1", "不存在的语言").isEmpty)
    }
}

@MainActor
@Suite struct MarkdownPaletteTests {
    private func luminance(_ c: NSColor) -> Double {
        func f(_ v: CGFloat) -> Double { let v = Double(v); return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let c = c.usingColorSpace(.sRGB)!
        return 0.2126 * f(c.redComponent) + 0.7152 * f(c.greenComponent) + 0.0722 * f(c.blueComponent)
    }

    private func over(_ top: NSColor, _ bottom: NSColor) -> NSColor {
        let t = top.usingColorSpace(.sRGB)!, b = bottom.usingColorSpace(.sRGB)!, a = t.alphaComponent
        return NSColor(srgbRed: t.redComponent * a + b.redComponent * (1 - a), green: t.greenComponent * a + b.greenComponent * (1 - a), blue: t.blueComponent * a + b.blueComponent * (1 - a), alpha: 1)
    }

    /// 每一种代码颜色在代码底上都 ≥ 4.5:1，浅色深色都算
    @Test(arguments: [false, true]) func contrast(_ dark: Bool) {
        let look = NSAppearance(named: dark ? .darkAqua : .aqua)!
        var worst = (99.0, "")
        look.performAsCurrentDrawingAppearance {
            let panel = NSColor(Theme.panelSolid).usingColorSpace(.sRGB)!
            let slot = over(NSColor(Theme.slot).usingColorSpace(.sRGB)!, over(NSColor(Theme.block).usingColorSpace(.sRGB)!, panel))
            var k = 0
            while let r = ColorRole(rawValue: k) {
                k += 1
                let (a, b) = (luminance(NSColor(CodePalette.color(r))), luminance(slot))
                let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                if ratio < worst.0 { worst = (ratio, "\(r)") }
                // 强调色是全局的，正文里用在实心块上，不用在代码底上
                if r != .accent { #expect(ratio >= 4.5, "\(dark ? "深" : "浅")色 \(r) \(ratio)") }
            }
        }
        print("实测 \(dark ? "深" : "浅")色代码底上最低对比度：\(String(format: "%.2f", worst.0))（\(worst.1)）")
    }

    /// 复制按钮：写进剪贴板的是原样代码，对勾 1.2 秒后换回来
    @Test func copyButton() async throws {
        let rig = StreamRig()
        rig.send("```swift\nlet a = 1\n\n\tlet b = \"字\"\n```", streaming: false)
        let host = try #require(rig.view.blockViews[0]?.copyControl as? CopyHost)
        let before = NSPasteboard.general.changeCount
        host.model.copy()
        #expect(host.model.copied)
        #expect(MarkdownPasteboard.current.string(forType: .string) == "let a = 1\n\n\tlet b = \"字\"")
        #expect(NSPasteboard.general.changeCount == before)
        try await Task.sleep(for: .milliseconds(900))
        #expect(host.model.copied)
        // 机器忙时计时会晚一点，等到它换回来为止，最多 5 秒
        for _ in 0..<82 where host.model.copied { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!host.model.copied)
    }
}
