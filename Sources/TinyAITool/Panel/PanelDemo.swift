import AppKit
import SwiftUI

/// 浮窗的演示场景。在一块 900×760 的假屏幕里跑，假菜单栏在最上面。
@MainActor
func registerPanelScenes() {
    DemoHarness.scenes["panel-drop"] = { _ in
        let d = PanelDemo()
        d.after(0.5) { $0.panel.toggle(.icon) }
        d.after(2.2) { $0.panel.toggle(.icon) }
    }
    // 收到一半再点开
    // 自检：面板上的点击归面板，透明处要点得穿。要带 TINYAI_DEMO_CLICKS=1 跑，结果打印在终端
    DemoHarness.scenes["panel-hittest"] = { _ in
        let d = PanelDemo()
        @MainActor func probe(_ label: String) {
            let mine = NSApp.windows.filter { $0.isVisible }
            guard let stage = mine.first(where: { $0 is NSPanel }) else { return print("no stage") }
            let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { $0[kCGWindowNumber as String] as? Int }
            guard let i = list.firstIndex(of: stage.windowNumber) else { return print("stage not listed") }
            let above = i > 0 ? list[i - 1] : 0
            func hit(_ x: CGFloat, _ y: CGFloat) -> String {
                let p = CGPoint(x: stage.frame.minX + x, y: stage.frame.maxY - y)
                let n = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: above)
                return n == stage.windowNumber ? "STAGE" : "through"
            }
            print(label, "panel header", hit(575, 60), "| composer", hit(575, 150), "| far left", hit(60, 400), "| just left of panel", hit(320, 100), "| 60 below panel", hit(575, 330), "| menu bar", hit(300, 10))
        }
        d.after(0.3) { _ in probe("hidden:") }
        d.after(0.5) { $0.panel.toggle(.icon) }
        d.after(1.8) { _ in probe("open:") }
        d.after(2.0) { $0.panel.toggle(.icon) }
        d.after(3.2) { _ in probe("closed:") }
    }
    // 自检：可点区域跟不跟得上面板。每个时刻把面板（或弹出层）范围扫一遍，要带 TINYAI_DEMO_CLICKS=1 跑。
    // 漏得多于几格（圆角）就是坏了：看得见却会点穿
    DemoHarness.scenes["panel-hitscan"] = { _ in
        let d = PanelDemo()
        d.seedHistory()
        @MainActor func count(_ area: CGRect? = nil) -> String {
            guard let stage = NSApp.windows.first(where: { $0.isVisible && $0 is NSPanel }) else { return "-" }
            let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { $0[kCGWindowNumber as String] as? Int }
            guard let i = list.firstIndex(of: stage.windowNumber) else { return "?" }
            let above = i > 0 ? list[i - 1] : 0
            let r = (area ?? d.panel.context.motion.shell.rect).insetBy(dx: 6, dy: 6)
            var hit = 0, all = 0
            for y in stride(from: r.minY, through: r.maxY, by: 12) {
                for x in stride(from: r.minX, through: r.maxX, by: 12) {
                    all += 1
                    if NSWindow.windowNumber(at: CGPoint(x: stage.frame.minX + x, y: stage.frame.maxY - y), belowWindowWithWindowNumber: above) == stage.windowNumber { hit += 1 }
                }
            }
            return "\(hit)/\(all)"
        }
        d.after(0.4) { $0.panel.toggle(.icon) }
        for t in [0.6, 0.8, 1.0, 1.4, 2.0] { d.after(t) { _ in print("t\(t)", count(), terminator: "  ") } }
        // 历史弹出层伸到面板下面的那一截
        d.after(2.1) { $0.panel.context.ui.toggle(.history) }
        d.after(2.9) { _ in
            let shell = d.panel.context.motion.shell.rect
            print("popover", count(CGRect(x: shell.midX, y: shell.maxY + 10, width: 150, height: 150)), terminator: "  ")
        }
        d.after(3.0) { $0.panel.context.ui.closePopover() }
        d.after(3.1) { $0.ask("Liquid Glass 怎么用？") }
        for t in [4.5, 7.0, 12.0, 14.0] { d.after(t) { _ in print("chat t\(t)", count(), terminator: "  ") } }
        d.after(14.2) { _ in print("") }
    }
    DemoHarness.scenes["panel-interrupt"] = { _ in
        let d = PanelDemo()
        d.after(0.5) { $0.panel.toggle(.icon) }
        d.after(1.5) { $0.panel.toggle(.icon) }
        d.after(1.64) { $0.panel.toggle(.icon) }
        d.after(2.6) { $0.panel.toggle(.icon) }
    }
    DemoHarness.scenes["panel-cursor"] = { _ in
        let d = PanelDemo()
        d.after(0.4) { $0.openNear(CGRect(x: 250, y: 300, width: 180, height: 18), text: "Liquid Glass 是 macOS 26 引入的系统材质") }
        d.after(2.4) { $0.panel.close() }
    }
    DemoHarness.scenes["panel-chat"] = { _ in
        let d = PanelDemo()
        d.after(0.3) { $0.panel.toggle(.icon) }
        d.after(1.1) { $0.ask("Liquid Glass 怎么用？") }
        d.after(12) { $0.ask("短一点") }
    }
    // 回答写到一半往上翻，停一会儿再翻回底部。滚轮事件只发给自己的窗口，不动真鼠标
    DemoHarness.scenes["panel-scroll"] = { _ in
        let d = PanelDemo()
        @MainActor func scrollView(_ view: NSView) -> NSScrollView? {
            if let s = view as? NSScrollView, !(s.documentView is NSTextView), s.contentView.bounds.height > 150 { return s }
            for v in view.subviews { if let s = scrollView(v) { return s } }
            return nil
        }
        @MainActor func wheel(_ lines: Int32) {
            guard let stage = NSApp.windows.first(where: { $0.isVisible && $0 is NSPanel }), let root = stage.contentView,
                  let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0),
                  let event = NSEvent(cgEvent: cg) else { return }
            // 坐标带不进事件里，所以走一遍 App（让滚轮监听看见），再直接交给滚动视图
            NSApp.sendEvent(event)
            guard let target = scrollView(root) else { return print("no scroll view") }
            target.scrollWheel(with: event)
        }
        d.after(0.3) { $0.panel.toggle(.icon) }
        d.after(1.1) { $0.ask("Liquid Glass 怎么用？") }
        for i in 0..<3 { d.after(4.8 + Double(i) * 0.08) { _ in wheel(3) } }
        for i in 0..<12 { d.after(7.5 + Double(i) * 0.06) { _ in wheel(-5) } }
        d.after(9.5) { $0.ask("短一点") }
    }
    DemoHarness.scenes["panel-answer"] = { _ in
        let d = PanelDemo()
        d.seedConversation()
        d.after(0.2) { $0.panel.toggle(.icon) }
    }
    DemoHarness.scenes["panel-error"] = { _ in
        let d = PanelDemo()
        d.after(0.2) { $0.panel.toggle(.icon) }
        d.after(0.8) { $0.ask("演示出错") }
        d.after(3.2) { $0.ask("没有密钥") }
    }
    DemoHarness.scenes["panel-popovers"] = { _ in
        let d = PanelDemo()
        d.seedHistory()
        d.after(0.2) { $0.panel.toggle(.icon) }
        d.after(1.0) { $0.ui.toggle(.models) }
        d.after(1.7) { $0.ui.selection = 2 }
        d.after(2.3) { $0.ui.closePopover() }
        d.after(2.8) { $0.ui.toggle(.history) }
        d.after(3.5) { $0.ui.selection = 3 }
        d.after(4.2) { $0.ui.closePopover() }
        d.after(4.7) { $0.type("/") }
        d.after(5.6) { $0.type("/解") }
    }
    // 指令多到要滚动：一路按下键走到第 10 条，再从头按上键绕到最后一条
    DemoHarness.scenes["panel-commands"] = { _ in
        let d = PanelDemo()
        d.config.mutate { c in
            for i in 1...(12 - min(12, c.commands.count) + 1) {
                c.commands.append(QuickCommand(id: "more-\(i)", label: "指令 \(i)", prompt: "第 \(i) 条自己加的指令", autoWebSearch: false))
            }
        }
        d.after(0.2) { $0.panel.toggle(.icon) }
        d.after(1.0) { $0.type("/") }
        for i in 1...9 { d.after(1.6 + Double(i) * 0.12) { _ = $0.panel.context.moveSelection(1) } }
        d.after(3.6) { $0.ui.selection = 0 }
        d.after(4.2) { _ = $0.panel.context.moveSelection(-1) }
    }
    // 历史列表用键盘走到底再绕回开头
    DemoHarness.scenes["panel-history-keys"] = { _ in
        let d = PanelDemo()
        d.seedHistory()
        d.after(0.2) { $0.panel.toggle(.icon) }
        d.after(1.0) { $0.ui.toggle(.history) }
        for i in 1...3 { d.after(1.6 + Double(i) * 0.12) { _ = $0.panel.context.moveSelection(1) } }
        for i in 1...3 { d.after(3.0 + Double(i) * 0.12) { _ = $0.panel.context.moveSelection(1) } }
        d.after(4.6) { _ = $0.panel.context.moveSelection(1) }
    }
    DemoHarness.scenes["panel-shot"] = { _ in
        let d = PanelDemo()
        d.after(0.5) { $0.receiveShot(CGRect(x: 90, y: 420, width: 330, height: 200)) }
        d.after(2.4) { d in
            if let a = d.session.attachments.first, let r = d.ui.attachmentFrames[a.id] { d.ui.zoom(a, from: r) }
        }
        d.after(3.4) { $0.ui.closeZoom() }
    }
    DemoHarness.scenes["panel-states"] = { _ in
        let d = PanelDemo()
        d.after(0.2) { $0.panel.toggle(.icon) }
        d.after(0.9) { d in d.session.run(d.config.config.commands[0]) }
        d.after(1.6) { $0.type("把这段话翻译一下，要自然一点") }
        d.after(2.2) { $0.ui.isCommandHeld = true }
        d.after(2.9) { $0.ui.isCommandHeld = false; $0.ui.isDropTarget = true }
        d.after(3.6) { $0.ui.isDropTarget = false; $0.ui.show(toast: "已复制回答") }
    }
}

@MainActor
final class PanelDemo {
    static let size = CGSize(width: 900, height: 760)
    private static var current: PanelDemo?

    let config = ConfigStore.shared
    let store = ConversationStore.shared
    let session: ChatSession
    let panel: PanelController
    private let screen: CGRect

    var ui: PanelUI { panel.context.ui }

    init() {
        let main = NSScreen.main!.visibleFrame
        screen = CGRect(x: (main.midX - Self.size.width / 2).rounded(), y: main.minY + 20, width: Self.size.width, height: Self.size.height)
        session = ChatSession(engine: DemoChatEngine(), store: store, config: config)
        let bar: CGFloat = 34
        panel = PanelController(session: session, store: store, config: config,
                                geometry: StageGeometry(frame: screen, barHeight: bar, bottomInset: 0))
        let icon = CGRect(x: screen.minX + 560, y: screen.maxY - bar, width: 30, height: bar)
        panel.iconFrame = { icon }
        let backdrop = DemoHarness.backdrop(screen)
        backdrop.contentView = NSHostingView(rootView: DemoBackdrop().overlay(alignment: .top) { FakeMenuBar(iconX: 575).frame(height: bar) })
        Self.current = self
    }

    func after(_ t: Double, _ run: @escaping @MainActor (PanelDemo) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { MainActor.assumeIsolated { run(self) } }
    }

    func ask(_ text: String) {
        session.setDraft(text)
        after(0.35) { $0.session.send() }
    }

    func type(_ text: String) {
        session.setDraft(text)
        DispatchQueue.main.async { self.panel.context.draftChanged() }
    }

    func openNear(_ r: CGRect, text: String) {
        let rect = CGRect(x: screen.minX + r.minX, y: screen.maxY - r.maxY, width: r.width, height: r.height)
        panel.show(CapturedContext(text: text, anchorRect: rect), placement: .near(rect))
    }

    func receiveShot(_ r: CGRect) {
        let image = Self.fakeShot(CGSize(width: r.width * 2, height: r.height * 2))
        let rect = CGRect(x: screen.minX + r.minX, y: screen.maxY - r.maxY, width: r.width, height: r.height)
        Task { await panel.receive(ScreenshotResult(image: image, screenRect: rect, sourceApp: "Safari")) }
    }

    func seedConversation() {
        var c = Conversation(title: "Liquid Glass 怎么用")
        c.messages = [
            ChatMessage(role: .user, text: "Liquid Glass 怎么用？"),
            ChatMessage(role: .assistant, text: DemoChatEngine.sample, sources: [
                CitationSource(title: "Applying Liquid Glass to custom views", url: "https://developer.apple.com/documentation/swiftui"),
                CitationSource(title: "Swift.org", url: "https://www.swift.org")
            ], modelName: "gemini-2.5-flash")
        ]
        store.save(c)
        session.openConversation(id: c.id)
    }

    func seedHistory() {
        let items = [("SwiftUI 里怎么监听滚动位置", "用 onScrollGeometryChange，它会在内容偏移变化时回调"),
                     ("翻译：The quick brown fox", "敏捷的棕色狐狸跳过了懒狗。"),
                     ("这张报错截图是什么意思", "这是签名失败，证书已经过期"),
                     ("帮我起一个项目名字", "可以叫 Ripple、Droplet 或者 Mist"),
                     ("总结要点", "一共三点：先定目标，再拆步骤，最后复盘"),
                     ("Vertex AI 的区域怎么选", "没有特别要求就用 global"),
                     ("正则表达式匹配邮箱", "一般用这个就够了")]
        for (i, item) in items.enumerated().reversed() {
            let date = Date().addingTimeInterval(-Double(i * i) * 9000 - 40)
            store.save(Conversation(title: item.0, createdAt: date, updatedAt: date, messages: [
                ChatMessage(role: .user, text: item.0), ChatMessage(role: .assistant, text: item.1, modelName: "gemini-2.5-flash")
            ]))
        }
    }

    private static func fakeShot(_ size: CGSize) -> CGImage {
        let view = ZStack {
            LinearGradient(colors: [.orange, .pink, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(0..<6, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.85)).frame(width: 240 - CGFloat(i * 26), height: 12)
                }
            }
        }
        .frame(width: size.width / 2, height: size.height / 2)
        let r = ImageRenderer(content: view)
        r.scale = 2
        return r.cgImage!
    }
}

private struct FakeMenuBar: View {
    let iconX: CGFloat
    var body: some View {
        ZStack(alignment: .leading) {
            Color.white.opacity(DemoBackdrop.isPeach ? 0 : DemoBackdrop.isDark ? 0.06 : 0.55)
            HStack(spacing: 16) {
                Image(systemName: "apple.logo")
                Text("Safari").fontWeight(.bold)
                Text("文件"); Text("编辑"); Text("显示")
            }
            .font(.system(size: 13)).padding(.leading, 16)
            Image(systemName: StatusItemController.symbol).font(.system(size: 14.5, weight: .medium)).position(x: iconX, y: 17)
            HStack(spacing: 14) {
                Image(systemName: "wifi"); Image(systemName: "battery.75percent"); Text("12月24日 周四 14:20")
            }
            .font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 14)
        }
        .foregroundStyle(DemoBackdrop.isDark ? .white.opacity(0.9) : .black.opacity(0.85))
    }
}
