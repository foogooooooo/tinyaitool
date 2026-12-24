import AppKit
import SwiftUI
import Testing
@testable import TinyAITool

/// 用自己推进的时钟驱动，不依赖屏幕刷新
@MainActor
final class StreamRig {
    let window: NSWindow
    let view = MarkdownDocumentView(frame: .zero)
    var time = 100.0
    let width: CGFloat
    private(set) var shown = ""

    init(width: CGFloat = 460, height: CGFloat = 1400, dark: Bool = false) {
        self.width = width
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.manualClock = true
        view.reducesMotion = { false }
        view.clock = { [unowned self] in self.time }
        window.contentView!.addSubview(view)
    }

    func send(_ text: String, streaming: Bool = true, size: Double = 13.5) {
        shown = text
        view.apply(text: text, isStreaming: streaming, textSize: size)
        let h = view.fit(width: width)
        view.setFrameSize(CGSize(width: width, height: h))
    }

    func frame(_ dt: Double = 1 / 120) {
        time += dt
        view.tick(at: time)
    }

    /// 每个字此刻的不透明度，键 = 块.段.第几个字
    func opacities() -> [String: CGFloat] {
        var out: [String: CGFloat] = [:]
        for (b, block) in view.document.blocks.enumerated() {
            for (u, unit) in block.units.enumerated() {
                let r = view.revealTimeline.units[.init(block: b, unit: u)]
                for i in 0..<unit.length { out["\(b).\(u).\(i)"] = r?.progress(i, view.renderContext.now) ?? 1 }
            }
        }
        return out
    }

    /// 每个字左边缘在整篇里的位置
    func positions() -> [String: CGPoint] {
        var out: [String: CGPoint] = [:]
        for (b, block) in view.document.blocks.enumerated() {
            for (u, unit) in block.units.enumerated() {
                for l in unit.lines {
                    for i in l.start..<l.end {
                        out["\(b).\(u).\(i)"] = CGPoint(x: block.viewport.minX + unit.origin.x + l.frame.minX + l.x(at: i),
                                                       y: block.top + block.viewport.minY + unit.origin.y + l.frame.minY)
                    }
                }
            }
        }
        return out
    }
}

@MainActor
@Suite struct MarkdownRevealTests {
    static let chunks = DemoChatEngine.chunks(DemoChatEngine.sample)

    /// 同一个字的不透明度只升不降；已经看得见的字不挪位置；落后不会越积越多
    @Test(arguments: [0.028, 0.004, 0.3]) func opacityOnlyRisesAndOldTextStays(_ interval: Double) {
        let rig = StreamRig()
        var text = "", nextChunk = 0.0, k = 0
        var last: [String: CGFloat] = [:], lastPos: [String: CGPoint] = [:]
        var dims: [String] = [], jumps: [String] = [], moves: [String] = [], lag = 0.0
        // ease-out 开头最陡：一帧最多亮这么多
        let most = CGFloat(2 / UnitReveal.fade / 120) + 0.001
        while k < Self.chunks.count || rig.view.isAnimating {
            nextChunk -= 1 / 120
            while nextChunk <= 0, k < Self.chunks.count {
                text += Self.chunks[k]
                k += 1
                nextChunk += interval
                rig.send(text, streaming: true)
            }
            rig.frame()
            let now = rig.opacities(), pos = rig.positions()
            for (key, a) in last where a > 0 {
                guard let b = now[key] else { dims.append("\(key) 消失"); continue }
                if b < a - 0.0001 { dims.append("\(key) \(a)→\(b)") }
                // 表格列会随内容变宽，单独有「高度不回跳」的保证
                if a > 0.02, let p = lastPos[key], let q = pos[key], abs(p.x - q.x) + abs(p.y - q.y) > 0.6 { moves.append("第 \(k) 段 \(key) \(p)→\(q)") }
            }
            for (key, b) in now where b - (last[key] ?? 0) > most { jumps.append("第 \(k) 段 \(key) \(last[key] ?? 0)→\(b)") }
            last = now
            lastPos = pos
            lag = max(lag, rig.view.revealTimeline.finish - rig.time)
            if k >= Self.chunks.count, rig.time > 100 + Double(k) * interval + 3 { break }
        }
        #expect(dims.isEmpty, "\(dims.prefix(4))")
        #expect(jumps.isEmpty, "突然变亮 \(jumps.count) 次：\(jumps.prefix(4))")
        let tables = Set(rig.view.document.blocks.enumerated().compactMap { i, b in if case .table = b.block.kind { "\(i)." } else { nil } })
        let real = moves.filter { m in !tables.contains { m.contains(" \($0)") } }
        #expect(real.count <= 6, "\(real.prefix(6))")
        #expect(lag < RevealTimeline.maxSpread + UnitReveal.fade + RevealTimeline.wordHold + 0.02, "最多落后 \(lag)")
        #expect(!rig.view.isAnimating)
        #expect(last.values.allSatisfy { $0 == 1 })
        print("实测 淡入：每 \(Int(interval * 1000))ms 一段，最多落后 \(String(format: "%.0f", lag * 1000))ms；看得见的字被挪动 \(real.count) 次（英文单词换行）")
    }

    /// 直接量画出来的像素：每个字的墨量只增不减，也不会突然变满
    @Test func paintedInkOnlyRises() {
        let rig = StreamRig(width: 420, height: 300)
        let all = Array("玻璃 regular 最常用，**clear** 更透；\n\n- 第一项 first item\n- 第二项")
        var sent = 0, frame = 0, last: [String: (ink: CGFloat, at: CGPoint)] = [:], bad: [String] = [], checked = 0
        while sent < all.count || rig.view.isAnimating {
            if frame % 5 == 0, sent < all.count {
                sent = min(all.count, sent + 2)
                rig.send(String(all[..<sent]))
            }
            frame += 1
            rig.frame()
            for v in rig.view.blockViews.values { for l in v.canvas.lineLayers { l.displayIfNeeded() } }
            let rep = Offscreen.image(rig.view, scale: 1)
            var now: [String: (ink: CGFloat, at: CGPoint)] = [:]
            for (b, block) in rig.view.document.blocks.enumerated() {
                let unit = block.units[0]
                for l in unit.lines {
                    for i in l.start..<l.end {
                        let x0 = l.x(at: i), x1 = i + 1 < l.end ? l.x(at: i + 1) : l.width
                        guard x1 - x0 > 5 else { continue }
                        let at = CGPoint(x: block.viewport.minX + unit.origin.x + l.frame.minX + x0, y: block.top + block.viewport.minY + unit.origin.y + l.frame.minY)
                        var ink: CGFloat = 0
                        for x in Int(at.x) + 1..<Int(at.x + x1 - x0) {
                            for y in Int(at.y)..<Int(at.y + l.frame.height) where x < rep.pixelsWide && y < rep.pixelsHigh { ink += rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
                        }
                        now["\(b).\(i)"] = (ink, at)
                    }
                }
            }
            for (k, n) in now {
                guard let o = last[k] else {
                    if n.ink > 14 { bad.append("帧\(frame) \(k) 一出现就有 \(n.ink)") }
                    continue
                }
                guard o.at == n.at else { continue }
                checked += 1
                if n.ink < o.ink - 2.5 { bad.append("帧\(frame) \(k) 变淡 \(o.ink)→\(n.ink)") }
                if n.ink > o.ink + 14 { bad.append("帧\(frame) \(k) 突然变亮 \(o.ink)→\(n.ink)") }
            }
            last = now
        }
        #expect(checked > 1000)
        #expect(bad.isEmpty, "\(bad.count)：\(bad.prefix(5))")
    }

    /// 结束后时间线清空，没有残留刷新
    @Test func nothingRunsAfterFinish() {
        let rig = StreamRig()
        rig.send("你好")
        #expect(rig.view.isAnimating)
        rig.send("你好，世界", streaming: false)
        for _ in 0..<80 { rig.frame() }
        #expect(!rig.view.isAnimating)
        #expect(rig.view.revealTimeline.isEmpty)
        for v in rig.view.blockViews.values { for l in v.canvas.lineLayers { l.displayIfNeeded(); #expect(!l.isUnfinished) } }
    }

    /// 没变的行在后续更新里不重画
    @Test func settledLinesAreNotRedrawn() {
        let rig = StreamRig()
        let base = String(repeating: "一段会折很多行的文字，", count: 24)
        rig.send(base, streaming: true)
        for _ in 0..<200 { rig.frame() }
        let layers = rig.view.blockViews[0]!.canvas.lineLayers
        for l in layers { l.displayIfNeeded() }
        rig.send(base + "新来的字", streaming: true)
        rig.frame()
        let dirty = layers.filter { $0.needsDisplay() }
        #expect(layers.count > 5)
        #expect(dirty.count <= 1, "重画了 \(dirty.count) 行")
    }

    /// 窗口看不见时 display link 不走，文字也要按时全部显示，并且之后不再刷新
    @Test func hiddenWindowStillFinishes() async throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = MarkdownDocumentView(frame: .zero)
        view.reducesMotion = { false }
        window.contentView!.addSubview(view)
        view.apply(text: "你好，世界", isStreaming: true, textSize: 13.5)
        view.setFrameSize(CGSize(width: 300, height: view.fit(width: 300)))
        #expect(view.isAnimating)
        try await Task.sleep(for: .milliseconds(600))
        #expect(!view.isAnimating)
        for l in view.blockViews[0]!.canvas.lineLayers { l.displayIfNeeded(); #expect(!l.isUnfinished) }
    }

    /// 表格列变宽时已有的格子平滑让开；正文变长时绝不滑动
    @Test func onlyTableColumnsGlide() {
        let rig = StreamRig()
        func animated() -> Int { rig.view.blockViews.values.flatMap(\.canvas.lineLayers).filter { $0.animationKeys()?.isEmpty == false }.count }
        rig.send("一段正文 with words")
        rig.send("一段正文 with words 继续变长，直到折成两行、三行，看看旧的行有没有被挪动，这里再多写几个字。")
        #expect(animated() == 0)
        let table = "正文\n\n| 名称 | 说明 |\n|---|---|\n| a | b |\n"
        rig.send(table)
        rig.send(table + "| 很长很长的名称 |")
        #expect(animated() == 2, "第二列的两格要滑过去")
    }

    @Test func reducedMotionShowsImmediately() {
        let rig = StreamRig()
        rig.view.reducesMotion = { true }
        rig.send("直接出现")
        #expect(!rig.view.isAnimating)
        #expect(rig.opacities().values.allSatisfy { $0 == 1 })
    }

    /// 重新打开面板、中途才建视图：已有的长内容直接显示，不整篇重新淡入
    @Test func lateAttachDoesNotReplay() {
        let rig = StreamRig()
        let long = String(repeating: "已经有的内容。", count: 40)
        rig.send(long)
        #expect(!rig.view.isAnimating)
        rig.send(long + "新的")
        #expect(rig.view.isAnimating)
        #expect(rig.opacities().values.count { $0 < 1 } == 2)
    }

    /// 流式结束时外面换了一个新视图：最后几个字接着原来的进度淡入
    @Test func handsOverToFinalView() {
        let a = StreamRig()
        a.send("前面的字")
        for _ in 0..<60 { a.frame() }
        a.send("前面的字，最后几个")
        for _ in 0..<4 { a.frame() }
        let before = a.opacities()
        #expect(before.values.contains { $0 > 0 && $0 < 1 })
        let b = StreamRig()
        b.time = a.time
        b.send("前面的字，最后几个", streaming: false)
        #expect(b.opacities() == before)
        for _ in 0..<80 { b.frame() }
        #expect(!b.view.isAnimating)
    }

    /// 高度在同一次布局里就是最终值（外面用 onGeometryChange 量高度）
    @Test func swiftUIHeightIsExactOnFirstPass() {
        final class Box: ObservableObject { @Published var text = ""; @Published var streaming = true }
        struct Root: View {
            @ObservedObject var box: Box
            let seen: (CGFloat) -> Void
            var body: some View {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        MarkdownView(text: box.text, isStreaming: box.streaming)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { seen($0) }
                    }
                }
                .frame(width: 440, height: 500)
            }
        }
        let box = Box()
        var heights: [CGFloat] = []
        let (w, h) = Offscreen.host(Root(box: box) { heights.append($0) }, width: 440, height: 500, dark: false)
        let doc = Offscreen.find(MarkdownDocumentView.self, in: h)!
        var wrong: [String] = []
        for c in MarkdownStreamingTests.document.chunked(9) {
            box.text += c
            h.layoutSubtreeIfNeeded()
            let expect = MarkdownLayoutTests.document(box.text, width: 412, open: true).height
            if abs(doc.frame.height - expect) > 0.51 { wrong.append("\(doc.frame.height) 应为 \(expect)") }
        }
        box.streaming = false
        h.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        #expect(wrong.isEmpty, "\(wrong.prefix(3))")
        #expect(zip(heights, heights.dropFirst()).allSatisfy { $0 <= $1 + 0.51 }, "外面看到的高度回跳了")
        w.close()
    }

    /// 同上，但走真正的 SwiftUI：改状态 → 量高度 → 布局 → 更新视图
    @Test func swiftUIUpdatePerformance() {
        final class Box: ObservableObject { @Published var text = "" }
        struct Root: View {
            @ObservedObject var box: Box
            var body: some View {
                ScrollView { MarkdownView(text: box.text, isStreaming: true).padding(.horizontal, 14).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in } }
                    .frame(width: 460, height: 700)
            }
        }
        let box = Box()
        while box.text.count < 20_000 { box.text += DemoChatEngine.sample + "\n\n" + MarkdownStreamingTests.document + "\n\n" }
        let (w, h) = Offscreen.host(Root(box: box), width: 460, height: 700, dark: false)
        let tail = Array(String(repeating: MarkdownStreamingTests.document, count: 2))
        var times: [Double] = []
        for k in 0..<300 {
            let t = CACurrentMediaTime()
            box.text += String(tail[(k * 5)..<(k * 5 + 5)])
            h.layoutSubtreeIfNeeded()
            times.append((CACurrentMediaTime() - t) * 1000)
        }
        print("实测 SwiftUI 整条更新：平均 \(String(format: "%.3f", times.reduce(0, +) / 300))ms，95% \(String(format: "%.3f", times.sorted()[285]))ms，最坏 \(String(format: "%.3f", times.max()!))ms（第 \(times.firstIndex(of: times.max()!)! + 1) 次），超过 4ms 的 \(times.count { $0 > 4 }) 次")
        #expect(times.reduce(0, +) / 300 < 4)
        #expect(times.sorted()[285] < 4)
        w.close()
    }

    /// 整条链路：解析 + 排版 + 建图层 + 画。2 万字，每次 5 个字，300 次。
    @Test func fullUpdatePerformance() {
        var text = ""
        while text.count < 20_000 { text += DemoChatEngine.sample + "\n\n" + MarkdownStreamingTests.document + "\n\n" }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 460, height: 700), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: window.contentView!.bounds)
        window.contentView!.addSubview(scroll)
        let view = MarkdownDocumentView(frame: .zero)
        view.manualClock = true
        view.reducesMotion = { false }
        var time = 1.0
        view.clock = { time }
        scroll.documentView = view
        func pass() {
            view.setFrameSize(CGSize(width: 460, height: view.fit(width: 460)))
            scroll.contentView.scroll(to: CGPoint(x: 0, y: max(0, view.frame.height - 700)))
            for v in view.blockViews.values { for l in v.canvas.lineLayers { l.displayIfNeeded() } }
        }
        let t0 = CACurrentMediaTime()
        view.apply(text: text, isStreaming: true, textSize: 13.5)
        pass()
        let first = (CACurrentMediaTime() - t0) * 1000
        let tail = Array(String(repeating: MarkdownStreamingTests.document, count: 2))
        var updates: [Double] = [], ticks: [Double] = []
        for k in 0..<300 {
            text += String(tail[(k * 5)..<(k * 5 + 5)])
            var t = CACurrentMediaTime()
            view.apply(text: text, isStreaming: true, textSize: 13.5)
            pass()
            updates.append((CACurrentMediaTime() - t) * 1000)
            for _ in 0..<3 {
                time += 1 / 120
                t = CACurrentMediaTime()
                view.tick(at: time)
                for v in view.blockViews.values { for l in v.canvas.lineLayers { l.displayIfNeeded() } }
                ticks.append((CACurrentMediaTime() - t) * 1000)
            }
        }
        func s(_ a: [Double]) -> String { String(format: "平均 %.3fms，95%% %.3fms，最坏 %.3fms", a.reduce(0, +) / Double(a.count), a.sorted()[a.count * 95 / 100], a.max()!) }
        print("实测 首次打开 2 万字：\(String(format: "%.1f", first))ms；屏内图层 \(view.blockViews.values.reduce(0) { $0 + $1.canvas.lineLayers.count }) 行 / 全文 \(view.document.blocks.reduce(0) { $0 + $1.units.reduce(0) { $0 + $1.lines.count } }) 行")
        print("实测 每次更新（解析+排版+图层+重画）：\(s(updates))")
        print("实测 每帧淡入：\(s(ticks))")
        #expect(updates.reduce(0, +) / 300 < 4)
        #expect(updates.sorted()[285] < 4)
        // 最坏值平时约 2ms；放宽是因为整套测试并行跑时会被别的测试抢 CPU
        #expect(updates.max()! < 12)
        #expect(view.blockViews.count < 80)
    }
}

extension String {
    func chunked(_ n: Int) -> [String] {
        var out: [String] = [], rest = self[...]
        while !rest.isEmpty { out.append(String(rest.prefix(n))); rest = rest.dropFirst(n) }
        return out
    }
}
