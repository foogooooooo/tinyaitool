import AppKit
import SwiftUI

/// 演示模式的入口：`TINYAI_DEMO=1 TINYAI_DEMO_SCENE=<名字>` 启动后直接跑某个场景，用来录屏验收。
/// 各模块自己在 `scenes` 里登记场景。窗口压在用户窗口底下，绝不 activate、绝不 makeKey。
@MainActor
enum DemoHarness {
    typealias Scene = @MainActor (_ mainWindow: MainWindowController) -> Void

    static var scenes: [String: Scene] = [:]
    private static var keepAlive: [NSWindow] = []

    static func run(mainWindow: MainWindowController) {
        guard let name = ProcessInfo.processInfo.environment["TINYAI_DEMO_SCENE"] else { return }
        guard let scene = scenes[name] else {
            FileHandle.standardError.write(Data("没有这个场景：\(name)，可用：\(scenes.keys.sorted())\n".utf8))
            exit(2)
        }
        if let theme = ProcessInfo.processInfo.environment["TINYAI_DEMO_THEME"] {
            NSApp.appearance = AppTheme(rawValue: theme)?.appearance
        }
        // 演示跑的是没打包的程序，图标要自己从仓库里拿
        if let icon = NSImage(contentsOfFile: "Resources/AppIcon.icns") { NSApp.applicationIconImage = icon }
        scene(mainWindow)
        scheduleSnapshots()
        let seconds = Double(ProcessInfo.processInfo.environment["TINYAI_DEMO_SECONDS"] ?? "") ?? 8
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exit(0) }
    }

    /// 自带背景板，压在用户所有窗口底下（录制器按进程过滤，被盖住也录得到）
    @discardableResult
    static func backdrop(_ rect: CGRect) -> NSWindow {
        let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.level = .normal
        w.ignoresMouseEvents = true
        w.contentView = NSHostingView(rootView: DemoBackdrop())
        w.orderBack(nil)
        keepAlive.append(w)
        backdropWindow = w
        return w
    }

    /// 把要演示的窗口放在背景板正上方、用户窗口下方，不抢焦点，点到了也不会被激活
    static func present(_ window: NSWindow) {
        window.level = .normal
        // 显式设过（哪怕设回 false）就不再按透明度穿透了，所以测穿透时一次都不能碰
        if ProcessInfo.processInfo.environment["TINYAI_DEMO_CLICKS"] != "1" { window.ignoresMouseEvents = true }
        if let backdropWindow {
            window.order(.above, relativeTo: backdropWindow.windowNumber)
        } else {
            window.orderBack(nil)
        }
        keepAlive.append(window)
    }

    static private(set) var backdropWindow: NSWindow?

    // MARK: 离屏截图（屏幕锁着、录不了的时候用）

    /// `TINYAI_SNAPSHOT=<目录> TINYAI_SNAPSHOT_AT=0.8,2.0`：到点把所有演示窗口画成一张 PNG。
    /// 系统玻璃离屏画不出来，只能看布局和文字。
    nonisolated static let isSnapshotting = ProcessInfo.processInfo.environment["TINYAI_SNAPSHOT"] != nil

    /// 场景可以换成自己的画法（比如要垫一张底图）；返回 nil 就用默认的
    static var snapshotRenderer: (() -> Data?)?

    private static func scheduleSnapshots() {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["TINYAI_SNAPSHOT"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let name = env["TINYAI_DEMO_SCENE"] ?? "scene", theme = env["TINYAI_DEMO_THEME"] ?? "light"
        for t in (env["TINYAI_SNAPSHOT_AT"] ?? "1").split(separator: ",").compactMap({ Double($0) }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(theme)-\(t).png")
                try? (snapshotRenderer?() ?? snapshot())?.write(to: url)
            }
        }
    }

    private static func snapshot() -> Data? {
        guard let base = keepAlive.first?.frame else { return nil }
        let out = NSImage(size: base.size)
        out.lockFocus()
        for w in keepAlive {
            guard let view = w.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.layoutSubtreeIfNeeded()
            view.cacheDisplay(in: view.bounds, to: rep)
            rep.draw(in: w.frame.offsetBy(dx: -base.minX, dy: -base.minY), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        out.unlockFocus()
        return out.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
    }
}

/// 有明暗、有文字、有色块的背景，方便看玻璃的折射和可读性
/// `TINYAI_DEMO_BACKDROP=dark` 换成深色桌面
struct DemoBackdrop: View {
    static let isDark = ProcessInfo.processInfo.environment["TINYAI_DEMO_BACKDROP"] == "dark"

    static let isPeach = ProcessInfo.processInfo.environment["TINYAI_DEMO_BACKDROP"] == "peach"

    /// 纯白：白字最难看清的情况
    static let isWhite = ProcessInfo.processInfo.environment["TINYAI_DEMO_BACKDROP"] == "white"

    var body: some View { if Self.isWhite { Color.white } else if Self.isPeach { PeachDesktop() } else { plain } }

    private var plain: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: Self.isDark ? [Color(nsColor: .init(hex: 0x1B1E24)), Color(nsColor: .init(hex: 0x0D1522))]
                                   : [Color(nsColor: .init(hex: 0xE5ECE5)), Color(nsColor: .init(hex: 0xC2D1E0))],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(Color(nsColor: .init(hex: 0xE8A07A))).frame(width: 220).position(x: g.size.width * 0.78, y: g.size.height * 0.34)
                Circle().fill(Color(nsColor: .init(hex: 0x4E7C9A))).frame(width: 300).position(x: g.size.width * 0.18, y: g.size.height * 0.78)
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(0..<40, id: \.self) { i in
                        Text("第 \(i + 1) 行 · The quick brown fox jumps over the lazy dog 玻璃后面的正文用来检查可读性")
                            .font(.system(size: 13)).foregroundStyle(Self.isDark ? .white.opacity(0.78) : .black.opacity(0.75))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

/// 桃色桌面 + 一个开着的浏览器：和真实使用时一样，菜单栏是有颜色的
private struct PeachDesktop: View {
    var body: some View {
        ZStack(alignment: .top) {
            Color(nsColor: .init(hex: 0xFFAC93))
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Capsule().fill(Color(nsColor: .init(hex: 0x3E8E41))).frame(width: 120, height: 20)
                    Text("Opus 5.6 到底怎么样").font(.system(size: 13)); Spacer(); Text("新标签页").font(.system(size: 13))
                }.padding(.horizontal, 14).frame(height: 40).background(Color(nsColor: .init(hex: 0xDDE1E6)))
                HStack { Text("example.com/user/tutorials/getting-started").font(.system(size: 14)).foregroundStyle(.gray); Spacer() }
                    .padding(.horizontal, 16).frame(height: 80).background(.white)
                Color(nsColor: .init(hex: 0x15161F)).frame(height: 14)
                VStack(alignment: .leading, spacing: 14) {
                    Text("键盘与快捷键").font(.system(size: 26, weight: .bold))
                    ForEach(0..<14, id: \.self) { _ in Text("The quick brown fox jumps over the lazy dog 这是网页正文，用来看玻璃后面的字会不会干扰阅读。").font(.system(size: 14)) }
                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color(nsColor: .init(hex: 0xE9DEC9)))
            }.foregroundStyle(.black.opacity(0.85)).padding(.top, 33)
        }
    }
}
