import AppKit
import SwiftUI
import Testing
@testable import TinyAITool

/// 离屏渲染。屏幕锁着、录不了时也能看画面：
/// `MD_SNAPSHOT=<输出目录> swift test --filter MarkdownSnapshot`
@MainActor
enum Offscreen {
    nonisolated static let directory = ProcessInfo.processInfo.environment["MD_SNAPSHOT"]

    /// 放进一个从不显示的窗口，用真正的 SwiftUI 布局
    static func host<V: View>(_ view: V, width: CGFloat, height: CGFloat? = nil, dark: Bool) -> (NSWindow, NSHostingView<AnyView>) {
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height ?? 100), styleMask: .borderless, backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let h = NSHostingView(rootView: AnyView(view))
        w.contentView = h
        h.layoutSubtreeIfNeeded()
        if height == nil { w.setContentSize(CGSize(width: width, height: h.fittingSize.height)) }
        h.layoutSubtreeIfNeeded()
        return (w, h)
    }

    static func image(_ view: NSView, scale: CGFloat = 2) -> NSBitmapImageRep {
        let size = CGSize(width: max(1, view.bounds.width), height: max(1, view.bounds.height))
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        view.effectiveAppearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
        return rep
    }

    static func save(_ rep: NSBitmapImageRep, _ name: String) {
        guard let directory else { return }
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    static func find<T: NSView>(_ type: T.Type, in v: NSView) -> T? {
        if let t = v as? T { return t }
        for s in v.subviews { if let t = find(type, in: s) { return t } }
        return nil
    }
}

@MainActor
@Suite(.enabled(if: Offscreen.directory != nil)) struct MarkdownSnapshotTests {
    private func page(_ text: String, width: CGFloat, dark: Bool, name: String, size: Double = 13.5) {
        let v = MarkdownView(text: text, textSize: size)
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(Theme.block)
            .padding(12)
            .background(dark ? Color(nsColor: .init(hex: 0x1B2331)) : Color(nsColor: .init(hex: 0xF3F3F0)))
            .frame(width: width)
        let (w, h) = Offscreen.host(v, width: width, dark: dark)
        Offscreen.save(Offscreen.image(h), "\(name)-\(dark ? "dark" : "light")")
        w.close()
    }

    @Test func pages() {
        for dark in [false, true] {
            page(MarkdownDemo.text, width: 520, dark: dark, name: "text")
            page(MarkdownDemo.blocks, width: 520, dark: dark, name: "blocks")
            page(MarkdownDemo.math, width: 520, dark: dark, name: "math")
            page(MarkdownDemo.languages, width: 620, dark: dark, name: "languages")
        }
        page(MarkdownDemo.edges, width: 420, dark: false, name: "edges")
        let wide = "列很多的表格，右边淡出表示还能横向滚：\n\n| 模型 | 上下文 | 输入价格 | 输出价格 | 速度 | 多模态 | 备注 |\n|---|--:|--:|--:|:-:|:-:|---|\n"
            + "| Alpha Large | 200K | ¥20.00 | ¥100.00 | 中 | 是 | 适合写长文、改代码，回答比较仔细 |\n| Beta Mini | 128K | ¥1.00 | ¥4.00 | 快 | 否 | 适合翻译和改写 |\n\n后面的正文。"
        page(wide, width: 440, dark: false, name: "wide-table")
        page(MarkdownDemo.edges, width: 420, dark: true, name: "edges")
        page(MarkdownDemo.text, width: 400, dark: false, name: "text-narrow", size: 16)
    }

    /// 流式连续帧：固定时间点离屏出图，几帧竖着拼成一张
    private func strip(_ text: String, name: String, from: Double, step: Double, count: Int, chunk: Int, every: Double, crop: CGFloat, dark: Bool, width: CGFloat = 440) {
        let rig = StreamRig(width: width, height: 1600, dark: dark)
        let all = Array(text)
        var sent = 0, next = 0.0, shots: [NSBitmapImageRep] = [], due = from
        let bg = dark ? NSColor(hex: 0x1F2838) : NSColor(hex: 0xFDFDFB)
        while shots.count < count {
            let t = rig.time - 100
            while next <= t, sent < all.count {
                sent = min(all.count, sent + chunk)
                next += every
                rig.send(String(all[..<sent]), streaming: true)
            }
            rig.frame()
            if t + 1 / 120 >= due {
                due += step
                for v in rig.view.blockViews.values { for l in v.canvas.lineLayers { l.displayIfNeeded() } }
                shots.append(Offscreen.image(rig.view))
            }
        }
        let h = shots.map { $0.size.height }.max()!, crop = min(crop, h)
        // 只留底部 crop 高：新字都在那里。按最后一帧的底边对齐，能看出旧字动没动
        let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * 2), pixelsHigh: Int((crop + 6) * 2) * count, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        out.size = CGSize(width: width, height: (crop + 6) * CGFloat(count))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        for (k, s) in shots.enumerated() {
            let y = out.size.height - (crop + 6) * CGFloat(k + 1)
            bg.setFill()
            CGRect(x: 0, y: y + 6, width: width, height: crop).fill()
            NSGraphicsContext.current!.cgContext.saveGState()
            CGRect(x: 0, y: y + 6, width: width, height: crop).clip()
            // 顶边都放在同一个位置：全文坐标 h-crop
            s.draw(in: CGRect(x: 0, y: y + 6 + crop - s.size.height + (h - crop), width: width, height: s.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            NSGraphicsContext.current!.cgContext.restoreGState()
        }
        NSGraphicsContext.restoreGraphicsState()
        Offscreen.save(out, name + (dark ? "-dark" : "-light"))
    }

    @Test func streams() {
        strip("液态玻璃有三种变体：**regular** 最常用，`clear` 更透，identity 等于没有效果。两块玻璃靠近时要放进同一个容器里才会融合，否则各画各的。", name: "stream-text",
              from: 0.30, step: 1 / 30, count: 8, chunk: 3, every: 0.04, crop: 72, dark: false)
        strip("先看代码：\n\n```swift\nlet a = 1\nfunc run() async {\n    print(\"hello\")\n}\n```\n\n- 第一项\n- 第二项 **重点**\n\n> 引用一句", name: "stream-blocks",
              from: 0.10, step: 0.12, count: 8, chunk: 3, every: 0.03, crop: 210, dark: true)
        strip("| 变体 | 适合 | 价格 |\n|---|---|---|\n| **regular** | 工具栏 | ¥12 |\n| `clear` | 照片、视频上方 | ¥8 |\n\n公式 $E = mc^2$ 完。", name: "stream-table",
              from: 0.08, step: 0.12, count: 8, chunk: 3, every: 0.03, crop: 150, dark: false)
    }

    /// 真实时间跑完整的 SwiftUI 流式场景，按固定间隔离屏出图
    @Test func realtime() async throws {
        for dark in [false, true] {
            let (w, h) = Offscreen.host(MarkdownStreamDemo().padding(14).background(dark ? Color(nsColor: .init(hex: 0x141B28)) : Color(nsColor: .init(hex: 0xE6EBEA))),
                                        width: 508, height: 640, dark: dark)
            for k in 0..<9 {
                try await Task.sleep(for: .milliseconds(850))
                h.layoutSubtreeIfNeeded()
                Offscreen.save(Offscreen.image(h, scale: 1), "real-\(dark ? "dark" : "light")-\(k)")
            }
            w.close()
        }
    }

    /// 选中、链接悬停、代码横向滚动后的样子
    @Test func interactions() {
        for dark in [false, true] {
            let rig = StreamRig(width: 460, height: 900, dark: dark)
            rig.send(MarkdownSelectionTests.text + "\n\n" + MarkdownDemo.blocks.components(separatedBy: "\n\n表格按").first!, streaming: false)
            let v = rig.view
            v.renderContext.selectionIsActive = true
            v.setSelection(.init(block: 0, unit: 0, offset: 5), .init(block: v.document.blocks.count - 1, unit: 0, offset: 90))
            v.blockViews[0]!.canvas.hover(unit: 0, link: 0)
            if let scroll = Offscreen.find(HorizontalScrollView.self, in: v.blockViews[v.document.blocks.count - 1]!) {
                scroll.contentView.scroll(to: CGPoint(x: 160, y: 0))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            (v.blockViews[v.document.blocks.count - 1]!.copyControl as? CopyHost)?.model.copy()
            rig.window.contentView!.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let image = Offscreen.image(v), out = NSImage(size: v.bounds.size)
            out.lockFocus()
            NSColor(hex: dark ? 0x1F2838 : 0xFDFDFB).setFill()
            v.bounds.fill()
            image.draw(in: v.bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            out.unlockFocus()
            Offscreen.save(NSBitmapImageRep(data: out.tiffRepresentation!)!, "select-\(dark ? "dark" : "light")")
        }
    }

    /// 和系统 SwiftUI Text 并排，比字形粗细、行距、字距
    @Test func compareWithSystemText() {
        let s = "玻璃只给浮在内容之上的控件，正文保持实心，这样读字才稳；mixed English 与 123 数字混排，两块玻璃靠近时放进同一个容器里才会融合。"
        for dark in [false, true] {
            let v = VStack(alignment: .leading, spacing: 14) {
                MarkdownView(text: s)
                Text(s).font(.system(size: 13.5)).foregroundStyle(Theme.text).lineSpacing(6)
            }
            .padding(14).background(Theme.panelSolid).frame(width: 420)
            let (w, h) = Offscreen.host(v, width: 420, dark: dark)
            Offscreen.save(Offscreen.image(h), "compare-\(dark ? "dark" : "light")")
            w.close()
        }
    }

    /// 长文放在滚动区里，滚到中间
    @Test func longScrolled() {
        let (w, h) = Offscreen.host(ScrollView { MarkdownView(text: MarkdownDemo.long).padding(14) }.background(Theme.panelSolid), width: 560, height: 700, dark: false)
        let scroll = Offscreen.find(MarkdownDocumentView.self, in: h)!.enclosingScrollView!
        for y in [0.0, 3000, 3300, 1200] {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            h.layoutSubtreeIfNeeded()
        }
        Offscreen.save(Offscreen.image(h), "long-scrolled")
        w.close()
    }
}
