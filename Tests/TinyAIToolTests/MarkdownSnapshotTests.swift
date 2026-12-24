import AppKit
import SwiftUI
import Testing
@testable import TinyAITool

/// 离屏渲染。屏幕锁着、录不了时也能看画面：
/// `MD_SNAPSHOT=<输出目录> swift test --filter MarkdownSnapshot`
@MainActor
enum Offscreen {
    static let directory = ProcessInfo.processInfo.environment["MD_SNAPSHOT"]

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
        let size = view.bounds.size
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
        page(MarkdownDemo.text, width: 400, dark: false, name: "text-narrow", size: 16)
    }
}
