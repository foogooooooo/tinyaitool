import AppKit
import Testing
@testable import TinyAITool

@MainActor
@Suite struct MarkdownLayoutTests {
    static func document(_ text: String, width: CGFloat = 460, open: Bool = false) -> MarkdownDocument {
        let d = MarkdownDocument()
        d.setWidth(width, textSize: 13.5)
        d.setText(text, isOpen: open)
        return d
    }

    /// 每一行的位置、范围、宽度
    static func fingerprint(_ d: MarkdownDocument) -> [String] {
        func r(_ x: CGFloat) -> CGFloat { (x * 1000).rounded() / 1000 }
        return fingerprint(d, r)
    }

    private static func fingerprint(_ d: MarkdownDocument, _ r: (CGFloat) -> CGFloat) -> [String] {
        d.blocks.enumerated().flatMap { i, b in
            ["块\(i) top=\(b.top) h=\(b.height) indent=\(b.indent)"] + b.units.enumerated().flatMap { j, u in
                u.lines.map { "\(i).\(j) \(u.origin) \($0.start)-\($0.end) (\(r($0.frame.minX)), \(r($0.frame.minY)), \(r($0.width)), \($0.frame.height)) \($0.baseline)" }
            }
        }
    }

    /// 第一处不同，相同返回 nil
    static func difference(_ a: MarkdownDocument, _ b: MarkdownDocument) -> String? {
        let x = fingerprint(a), y = fingerprint(b)
        for (p, q) in zip(x, y) where p != q { return "增量「\(p)」整排「\(q)」" }
        return x.count == y.count ? nil : "行数 \(x.count) / \(y.count)"
    }

    static let mixed = MarkdownStreamingTests.document + "\n\n" + String(repeating: "这是一段比较长的中文，中间有 **加粗**、`code` 和 English words，用来检查增量断行（包括标点）是不是和整段重排一致。", count: 6)

    /// 增量排版（只重排最后两行）必须和整篇重排完全一样
    @Test(arguments: [1, 3, 5, 9]) func incrementalLayoutEqualsFull(_ step: Int) {
        let inc = Self.document("", open: true)
        let chars = Array(Self.mixed)
        var k = 0
        while k < chars.count {
            k = min(chars.count, k + step)
            let text = String(chars[..<k])
            inc.setText(text, isOpen: true)
            if k % 7 == 0 || k == chars.count {
                let why = Self.difference(inc, Self.document(text, open: true))
                #expect(why == nil, "第 \(k) 个字")
                if why != nil { return }
            }
        }
        inc.setText(Self.mixed, isOpen: false)
        #expect(Self.difference(inc, Self.document(Self.mixed)) == nil)
    }

    /// 流式时高度只增不减；已经排好的块不动
    @Test(arguments: [1, 2, 5]) func heightNeverShrinksWhileStreaming(_ step: Int) {
        for width in [348.0, 460, 640] {
            let d = Self.document("", width: width, open: true)
            let chars = Array(Self.mixed)
            var k = 0, last: CGFloat = 0
            var drops: [String] = []
            while k < chars.count {
                k = min(chars.count, k + step)
                d.setText(String(chars[..<k]), isOpen: true)
                if d.height < last - 0.01 { drops.append("宽 \(width) 第 \(k) 字：\(last) → \(d.height)，刚到「\(String(chars[max(0, k - 12)..<k]))」") }
                last = d.height
            }
            d.setText(Self.mixed, isOpen: false)
            if d.height < last - 0.01 { drops.append("宽 \(width) 结束时：\(last) → \(d.height)") }
            #expect(drops.isEmpty, "\(drops.prefix(4))")
        }
    }

    /// 没变的行必须是同一个对象，否则图层会重画（闪）
    @Test func unchangedLinesKeepIdentity() {
        let text = String(repeating: "一段会折很多行的文字，", count: 30)
        let d = Self.document(text, open: true)
        let before = d.blocks[0].units[0].lines
        d.setText(text + "再加几个字", isOpen: true)
        let after = d.blocks[0].units[0].lines
        #expect(before.count > 5)
        for i in 0..<(before.count - 1) { #expect(before[i] === after[i], "第 \(i) 行") }

        let code = "```swift\n" + String(repeating: "let a = 1 // x\n", count: 50)
        let c = Self.document(code, open: true)
        let old = c.blocks[0].units[0].lines
        c.setText(code + "let b", isOpen: true)
        let new = c.blocks[0].units[0].lines
        #expect(new.count == old.count + 1)
        #expect(zip(old, new).allSatisfy { $0 === $1 })
    }

    @Test func linesFitWidth() {
        for width in [348.0, 460, 640] {
            let d = Self.document(Self.mixed + "\n\n" + String(repeating: "x", count: 3000) + "\n\n" + String(repeating: "汉", count: 500), width: width)
            for b in d.blocks {
                guard case .text = b.body else { continue }
                for l in b.units[0].lines { #expect(l.frame.maxX <= b.viewport.width + 0.5, "\(l.frame) \(b.viewport)") }
            }
        }
    }

    @Test func tableColumnsShrinkOnlyWhenNeeded() {
        #expect(TableLayout.distribute([50, 80], available: 300) == [50, 80])
        #expect(TableLayout.distribute([50, 800], available: 300) == [50, 250])
        #expect(TableLayout.distribute([500, 800, 40], available: 340) == [150, 150, 40])
        #expect(TableLayout.distribute([500, 800, 900], available: 200) == [112, 112, 112])
    }

    @Test func edgeDocuments() {
        #expect(Self.document("").height == 0)
        #expect(Self.document("  \n\n ").height == 0)
        for s in ["\u{0}", "👨‍👩‍👧👨‍👩‍👧", "a\r\nb", "- ", "```", "|", "$$", "> > > > > > a", "- a\n  - b\n    - c\n      - d\n        - e\n          - f",
                  "<br><br>", "a<br><br><br>b", "e\u{301}\u{301}\u{301}", "مرحبا بالعالم", "| |\n|-|\n| |"] {
            let d = Self.document(s, width: 100)
            #expect(d.height >= 0 && d.height.isFinite)
            _ = Self.document(s, width: 1)
        }
    }

    /// 2 万字，每次追加 5 个字，跑 300 次
    @Test func streamingPerformance() {
        var text = ""
        while text.count < 20_000 { text += DemoChatEngine.sample + "\n\n" + MarkdownStreamingTests.document + "\n\n" }
        let tail = Array(String(repeating: MarkdownStreamingTests.document, count: 2))
        let d = Self.document(text, open: true)
        var times: [Double] = []
        for k in 0..<300 {
            text += String(tail[(k * 5)..<(k * 5 + 5)])
            let t = CACurrentMediaTime()
            d.setText(text, isOpen: true)
            times.append((CACurrentMediaTime() - t) * 1000)
        }
        let mean = times.reduce(0, +) / Double(times.count), worst = times.max()!
        print("实测 解析+排版：2 万字起，300 次 × 5 字，平均 \(String(format: "%.3f", mean))ms，最坏 \(String(format: "%.3f", worst))ms")
        #expect(mean < 2)
        #expect(worst < 12)
    }
}
