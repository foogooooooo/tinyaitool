import AppKit
import SwiftUI

// 演示场景：假数据、不联网、不碰权限。`scripts/scene.sh mw-start 2 <输出目录> light`
// 环境变量：`TINYAI_DEMO_SIZE=760x540` 改窗口大小；`TINYAI_WINDOW_SHOT=<png>` 不上屏，直接把画面离屏存成图。

@MainActor
func registerMainWindowScenes() {
    typealias Setup = @MainActor (MainWindowModel) -> Void
    func page(_ name: String, _ page: MainPage, _ setup: @escaping Setup = { _ in }) {
        DemoHarness.scenes[name] = { controller in
            MainWindowDemo.fill()
            let m = controller.model
            m.permissions.fake(granted: [.accessibility, .screenCapture])
            setup(m)
            MainWindowDemo.open(controller, page)
        }
    }

    page("mw-start", .start) { m in m.permissions.fake(granted: [.accessibility]) }
    page("mw-start-done", .start) { m in MainWindowDemo.passModel(m) }
    // 从差三步一直做到全部完成
    page("mw-start-flow", .start) { m in
        m.permissions.fake(granted: [])
        MainWindowDemo.steps([
            (0.8, { m.permissions.fake(granted: [], requested: [.accessibility]) }),
            (1.6, { m.permissions.fake(granted: [.accessibility]) }),
            (2.3, { m.permissions.fake(granted: [.accessibility], requested: [.screenCapture]) }),
            (3.0, { m.permissions.fake(granted: [.accessibility, .screenCapture]) }),
            (3.6, { if let p = m.config.activeProfile { m.probes.runTest(p) } })
        ])
    }
    page("mw-start-blank", .start) { m in
        m.permissions.fake(granted: [], requested: [.accessibility, .screenCapture])
        m.loginItem.fake(.needsApproval)
        m.mutate { c in
            c.activeProfileId = "deepseek"
            for i in c.profiles.indices { c.profiles[i].apiKey = "" }
            c.screenshotHotkey = .unassigned
            c.quickAskHotkey = .unassigned
            c.askHotkey = .unassigned
        }
    }

    // 第一次打开：什么都没做
    page("mw-start-first", .start) { m in
        m.permissions.fake(granted: [])
        m.mutate { c in
            for i in c.profiles.indices { c.profiles[i].apiKey = "" }
            c.quickAskHotkey = .unassigned
            c.askHotkey = .unassigned
        }
    }

    page("mw-models", .models) { m in MainWindowDemo.passModel(m, shown: true) }
    page("mw-models-list", .models) { m in if let p = m.config.activeProfile { m.probes.fakeFetched(p) } }
    page("mw-models-vertex", .models) { m in m.editingProfileID = "vertex" }
    page("mw-models-local", .models) { m in m.editingProfileID = "ollama" }
    page("mw-models-error", .models) { m in
        m.editingProfileID = "relay"
        if let p = m.config.profiles.first(where: { $0.id == "relay" }) { m.probes.fakeFailed(p, "API Key 不对或者已经失效，请重新填写。") }
    }
    page("mw-models-add", .models) { m in m.isAddingProfile = true }
    page("mw-models-switch", .models) { m in m.isSwitchingProvider = true }
    page("mw-models-delete", .models) { m in
        m.editingProfileID = "relay"
        MainWindowDemo.steps([(0.5, { m.askRemoveProfile("relay", anchor: CGRect(x: 830, y: 176, width: 28, height: 28)) })])
    }
    // 换正在使用、换着看、测试连接、删除
    page("mw-models-flow", .models) { m in
        MainWindowDemo.steps([
            (0.7, { withAnimation(Motion.resolve(Motion.layout)) { m.edit("deepseek") } }),
            (1.5, { m.activate("deepseek") }),
            (2.4, { if let p = m.config.activeProfile { m.probes.runTest(p) } }),
            (4.1, { m.askRemoveProfile("deepseek", anchor: CGRect(x: 830, y: 176, width: 28, height: 28)) }),
            (5.1, { let r = m.confirm; m.confirm = nil; r?.action() })
        ])
    }

    page("mw-shortcuts", .shortcuts)
    page("mw-shortcuts-record", .shortcuts) { m in
        m.fakeRecording = (.askSelection, "⌃⌥")
        m.fakeFailed = [.screenshot]
        MainWindowDemo.steps([(0.1, { m.hotkeyProblem = (.togglePanel, "⌃⌘S 已经给「截图提问」用了，换一个组合") })])
    }
    // 录制：按住 ⌃、再按 ⌘、最后一个键落下
    page("mw-shortcuts-flow", .shortcuts) { m in
        MainWindowDemo.steps([
            (0.6, { m.fakeRecording = (.askSelection, "") }),
            (1.1, { m.fakeRecording = (.askSelection, "⌃") }),
            (1.5, { m.fakeRecording = (.askSelection, "⌃⌘") }),
            (2.0, { m.fakeRecording = nil; m.assign(HotkeyConfig(keyCode: 0, modifiers: 4096 | 256, display: "⌃⌘A"), to: .askSelection) }),
            (3.0, { m.assign(HotkeyConfig(keyCode: 0, modifiers: 4096 | 256, display: "⌃⌘A"), to: .togglePanel) }),
            (3.8, { m.mutate { $0.sendWithCommandEnter = true } }),
            (4.3, { m.mutate { $0.hotkeyPlacement = .menuBar } })
        ])
    }

    page("mw-commands", .commands)
    page("mw-commands-open", .commands) { m in m.expandedCommandID = "explain" }
    page("mw-commands-empty", .commands) { m in m.mutate { $0.commands = [] } }
    page("mw-commands-flow", .commands) { m in
        MainWindowDemo.steps([
            (0.6, { withAnimation(Motion.resolve(Motion.layout)) { m.expandedCommandID = "explain" } }),
            (1.5, { withAnimation(Motion.resolve(Motion.layout)) { m.expandedCommandID = nil } }),
            (2.2, { m.removeCommand("what-is-this") }),
            (3.4, { let t = m.toast; m.dismissToast(); t?.action?() })
        ])
    }

    page("mw-history", .history)
    page("mw-history-search", .history) { m in m.history.query = "Swift" }
    page("mw-history-none", .history) { m in MainWindowDemo.steps([(0.3, { m.history.fakeNoResults("量子纠缠") })]) }
    page("mw-history-empty", .history) { m in m.history.removeAll() }

    page("mw-appearance", .appearance)
    page("mw-appearance-flow", .appearance) { m in
        MainWindowDemo.steps([
            (0.6, { m.mutate { $0.canvasArt = "dusk" } }),
            (1.4, { m.mutate { $0.canvasArt = "moon" } }),
            (2.2, { m.mutate { $0.theme = "dark" } }),
            (3.2, { m.mutate { $0.textSize = 17 } }),
            (4.0, { m.mutate { $0.theme = "light" } })
        ])
    }
    for art in CanvasArt.allCases {
        page("mw-art-\(art.rawValue)", .appearance) { m in m.mutate { $0.canvasArt = art.rawValue } }
    }

    // 自动依次换页，看选中块滑动；最后两下是半路反向
    page("mw-tour", .start) { m in
        let pages: [MainPage] = [.models, .shortcuts, .commands, .history, .appearance, .start]
        var steps: [(Double, () -> Void)] = pages.enumerated().map { i, p in (0.7 + Double(i) * 0.8, { m.go(p) }) }
        steps += [(5.6, { m.go(.history) }), (5.72, { m.go(.models) })]
        MainWindowDemo.steps(steps)
    }
    page("mw-toast", .start) { m in
        MainWindowDemo.steps([
            (0.5, { m.toast("现在用「DeepSeek」回答") }),
            (1.6, { m.toastWithUndo("已删除「这是什么」") {} }),
            (3.0, { m.show(ToastItem(text: "没存上，已退回原来的设置", symbol: "exclamationmark.triangle", tone: .bad)) }),
            (4.2, { m.dismissToast() })
        ])
    }

    // 权限小窗：缺两个 → 点过去打开 → 逐个打勾 → 都好了 → 自己收起
    DemoHarness.scenes["perm"] = { _ in
        let p = PermissionModel.shared
        p.fake(granted: [])
        MainWindowDemo.backdropBehindPermission()
        PermissionWindowController.shared.show(reason: "读取选中的文字，要先打开「辅助功能」", highlight: .accessibility)
        MainWindowDemo.steps([
            (1.7, { p.fake(granted: [], requested: [.accessibility]) }),
            (2.5, { p.fake(granted: [.accessibility], requested: [.accessibility]) }),
            (3.3, { p.fake(granted: [.accessibility], requested: [.accessibility, .screenCapture]) }),
            (4.3, { p.fake(granted: [.accessibility, .screenCapture]) })
        ])
    }
    DemoHarness.scenes["perm-launch"] = { _ in
        PermissionModel.shared.fake(granted: [], requested: [.screenCapture])
        MainWindowDemo.backdropBehindPermission()
        PermissionWindowController.shared.show()
        PermissionWindowController.shared.state.offersSuppress = true
    }
    DemoHarness.scenes["perm-done"] = { _ in
        PermissionModel.shared.fake(granted: [.accessibility, .screenCapture])
        MainWindowDemo.backdropBehindPermission()
        PermissionWindowController.shared.show()
    }
}

@MainActor
enum MainWindowDemo {
    static let isSnapshot = ProcessInfo.processInfo.environment["TINYAI_WINDOW_SHOT"] != nil

    static func steps(_ list: [(Double, () -> Void)]) {
        for (delay, run) in list { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { run() } }
    }

    static func open(_ controller: MainWindowController, _ page: MainPage) {
        controller.show(page: page)
        guard let window = controller.demoWindow else { return }
        if let raw = ProcessInfo.processInfo.environment["TINYAI_DEMO_SIZE"] {
            let p = raw.split(separator: "x").compactMap { Double($0) }
            if p.count == 2 { window.setContentSize(NSSize(width: p[0], height: p[1])) }
        }
        window.center()
        snapshotIfAsked(window, under: AnyView(CanvasArtHost()))
    }

    /// 离屏出图时垫在下面的底图，跟着当前设置走
    private struct CanvasArtHost: View {
        var body: some View { CanvasArtView(art: .named(ConfigStore.shared.config.canvasArt)) }
    }

    /// 屏幕录不了时用：离屏把整窗画成 2x 图。系统玻璃离屏画不出来，只能看布局和文字。
    static func snapshotIfAsked(_ window: NSWindow, under: AnyView) {
        guard let path = ProcessInfo.processInfo.environment["TINYAI_WINDOW_SHOT"] else { return }
        let wait = Double(ProcessInfo.processInfo.environment["TINYAI_WINDOW_SHOT_AT"] ?? "") ?? 1.4
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            guard let view = window.contentView else { exit(3) }
            view.layoutSubtreeIfNeeded()
            let size = view.bounds.size
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(3) }
            rep.size = size
            guard let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext, let layer = view.layer else { exit(3) }
            // 底图和系统玻璃都不会出现在离屏的图层里：底图单独画一份垫在下面，玻璃用半透明实色代替（见 `panelGlass`）
            let dark = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let art = ImageRenderer(content: under.frame(width: size.width, height: size.height).environment(\.colorScheme, dark ? .dark : .light))
            art.scale = 2
            if let image = art.cgImage { ctx.draw(image, in: CGRect(origin: .zero, size: size)) }
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            layer.render(in: ctx)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            exit(0)
        }
    }

    static func passModel(_ m: MainWindowModel, shown: Bool = false) {
        if let p = m.config.activeProfile { m.probes.fakePassed(p, ms: shown ? 486 : nil) }
    }

    static func backdropBehindPermission() {
        // 小窗在场景里随后才弹出来，下一拍再取
        DispatchQueue.main.async {
            if let panel = PermissionWindowController.shared.demoPanel { snapshotIfAsked(panel, under: AnyView(DemoBackdrop())) }
        }
        guard let screen = NSScreen.main else { return }
        let a = screen.visibleFrame
        DemoHarness.backdrop(CGRect(x: a.midX - 330, y: a.maxY - a.height * 0.10 - 500, width: 660, height: 540))
    }

    // MARK: 假数据

    static func fill() {
        ConfigStore.shared.mutate { c in
            func p(_ id: String, _ preset: String, _ name: String, key: String, model: String? = nil, base: String? = nil) -> APIProfile {
                var x = ProfileOps.make(ProviderPreset.find(preset)!, existing: [], id: id, detectedProject: "my-first-project")
                x.name = name
                x.apiKey = key
                if let model { x.model = model }
                if let base { x.baseURL = base }
                return x
            }
            c.profiles = [
                p("gemini", "gemini", "Gemini", key: "demo-not-a-real-key-000000000000"),
                p("deepseek", "deepseek", "DeepSeek", key: "demo-not-a-real-key-111111111111"),
                p("vertex", "vertex", "Vertex AI", key: ""),
                p("ollama", "ollama", "本地 Ollama", key: ""),
                p("relay", "custom", "公司中转站", key: "demo-bad-key", model: "gpt-4.1-mini", base: "https://ai.example.com/v1")
            ]
            c.activeProfileId = "gemini"
            c.quickAskHotkey = HotkeyConfig(keyCode: 49, modifiers: 2048, display: "⌥空格")
        }
        conversations().forEach { ConversationStore.shared.save($0) }
    }

    private static func conversations() -> [Conversation] {
        let now = Date()
        let cal = Calendar.current
        func at(_ days: Int, _ h: Int, _ m: Int) -> Date {
            let base = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: now))!
            return min(cal.date(bySettingHour: h, minute: m, second: 0, of: base)!, now)
        }
        func talk(_ id: String, _ title: String, _ date: Date, pinned: Bool = false, _ messages: [ChatMessage]) -> Conversation {
            Conversation(id: id, title: title, createdAt: date, updatedAt: date, isPinned: pinned, messages: messages)
        }
        func ask(_ text: String, command: String? = nil, images: [ImageAttachment] = []) -> ChatMessage {
            ChatMessage(role: .user, text: text, commandLabel: command, images: images)
        }
        func reply(_ text: String, model: String = "gemini-2.5-flash", sources: [CitationSource] = [], status: MessageStatus = .complete) -> ChatMessage {
            ChatMessage(role: .assistant, text: text, sources: sources, modelName: model, status: status)
        }
        let list: [Conversation] = [
            talk("c8", "Homebrew 装不上 ffmpeg", at(40, 21, 3), [ask("brew install ffmpeg 报错 No available formula"), reply("先运行 `brew update`，多半是索引太旧。")]),
            talk("c7", "写一封请假邮件", at(16, 9, 40), [ask("帮我写一封请半天假的邮件，去看牙"), reply("主题：周三下午请假半天\n\n您好，我周三下午约了牙医，想请半天假……")]),
            talk("c6", "Rust 和 Swift 的所有权有什么不同", at(5, 15, 22), [ask("Rust 和 Swift 的所有权有什么不同？"), reply("Rust 默认就是移动语义，Swift 默认是复制和引用计数，只有标了 `~Copyable` 的类型才像 Rust。", model: "deepseek-chat")]),
            talk("c5", "正则匹配中文标点", at(3, 11, 8), [ask("正则怎么匹配中文标点？"), reply("用 `[\\u3000-\\u303F\\uFF00-\\uFFEF]`，再加上破折号和省略号。", status: .stopped)]),
            talk("c4", "这张图在说什么", at(1, 20, 15), [ask("这张图在说什么？", command: "这是什么", images: [picture()].compactMap { $0 }), reply("这是一张近五周的用量柱状图，第四周最高，约是第一周的 2.4 倍。")]),
            talk("c3", "macOS 26 的玻璃效果怎么用", at(1, 10, 2), [
                ask("macOS 26 的 Liquid Glass 在 SwiftUI 里怎么用？"),
                reply("用 `glassEffect(_:in:)`，两块玻璃要融合就放进同一个 `GlassEffectContainer`。", sources: [
                    CitationSource(title: "Applying Liquid Glass to custom views", url: "https://developer.apple.com/documentation/swiftui"),
                    CitationSource(title: "Adopting Liquid Glass", url: "https://developer.apple.com/documentation/technologyoverviews")
                ])
            ]),
            talk("c2", "翻译一段产品说明", at(0, 9, 12), [ask("Glass elements refract the content beneath them.", command: "翻译一下"), reply("玻璃元素会折射它下面的内容。")]),
            talk("c1", "Swift 里 actor 和 class 有什么区别", at(0, 14, 36), pinned: true, [
                ask("Swift 里 actor 和 class 有什么区别？什么时候该用 actor？"),
                reply("两者都是引用类型，差别在于**谁能同时碰里面的数据**。\n\n- class：谁都能随时读写，多线程下要自己加锁。\n- actor：同一时刻只放一个任务进来，从外面访问要写 await。\n\n几个任务会同时改同一份状态时用 actor；只在主线程用的界面状态，用 @MainActor 的 class 就够了。"),
                ask("那 actor 会不会死锁？"),
                reply("不会互相等死，但要小心**重入**：在 actor 里 await 的时候，别的任务可以插进来改状态，所以 await 之后要重新检查条件。")
            ])
        ]
        return list
    }

    /// 画一张小柱状图当截图
    private static func picture() -> ImageAttachment? {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text("每周用量").font(.system(size: 20, weight: .semibold)).foregroundStyle(.black)
            HStack(alignment: .bottom, spacing: 18) {
                ForEach(Array([50.0, 78, 66, 120, 92].enumerated()), id: \.offset) { i, v in
                    RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: NSColor(hex: i == 3 ? 0x2F6FED : 0x9DB8EE))).frame(width: 34, height: v)
                }
            }
        }
        .padding(24)
        .background(.white)
        let r = ImageRenderer(content: view)
        r.scale = 2
        return r.cgImage.flatMap { ImageAttachment(cgImage: $0, source: "截图") }
    }
}
