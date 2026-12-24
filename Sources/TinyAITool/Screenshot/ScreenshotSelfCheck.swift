import AppKit
import QuartzCore

/// 真实流程自检：和正式截图走同一套代码（SCK 定格 → 全屏遮罩 → 选区 → 裁剪），只有两点不同：
/// 窗口全部压在壁纸**下面**，用户看不到也点不到；只截本进程自己的窗口，拿不到用户的屏幕内容。
/// 打印每一步耗时，并把遮罩上屏后的画面抓回来逐像素比对。需要屏幕亮着、没锁。
@MainActor
enum ScreenshotSelfCheck {
    private static var keep: [NSWindow] = []
    private static var failures = 0

    static func run() {
        guard CGPreflightScreenCaptureAccess() else { return finish("没有屏幕录制权限，没法自检") }
        guard let screen = NSScreen.screens.first else { return finish("没有可用的屏幕") }
        Task { @MainActor in
            let window = stage(on: screen)
            try? await Task.sleep(for: .milliseconds(400))
            for round in 1...3 { await capture(round: round, window: window) }
            await cancel()
            finish(failures == 0 ? "自检通过" : "自检有 \(failures) 处不对")
        }
    }

    private static func finish(_ s: String) {
        print(s)
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }

    private static func check(_ ok: Bool, _ what: String) {
        print((ok ? "  对   " : "  不对 ") + what)
        if !ok { failures += 1 }
    }

    /// 比壁纸还低的层级
    private static func below(_ n: Int) -> NSWindow.Level { .init(Int(CGWindowLevelForKey(.desktopWindow)) - n) }

    /// 假桌面 + 一个真的系统窗口（用来量圆角）
    private static func stage(on screen: NSScreen) -> NSWindow {
        let back = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        let view = NSView(frame: .init(origin: .zero, size: screen.frame.size))
        view.layer = CALayer()
        view.wantsLayer = true
        view.layer?.contents = FakeDesktop.image(size: screen.frame.size, scale: screen.backingScaleFactor)
        back.contentView = view
        let titled = NSWindow(contentRect: .init(x: screen.frame.minX + 200, y: screen.frame.minY + 200, width: 520, height: 360),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        titled.title = "自检窗口"
        for (i, w) in [back, titled].enumerated() {
            w.isReleasedWhenClosed = false
            w.level = below(10 - i)
            w.ignoresMouseEvents = true
            w.animationBehavior = .none
            w.orderFrontRegardless()
            keep.append(w)
        }
        return titled
    }

    private static func conditions(window: NSWindow?, _ body: @escaping (ScreenshotSession) -> Void) -> ScreenshotController.Conditions {
        let screen = NSScreen.screens[0]
        var c = ScreenshotController.Conditions()
        c.scope = .onlySelf
        c.level = below(5)
        c.isInteractive = false
        c.pointer = .init(x: screen.frame.minX + 400, y: screen.frame.minY + 380)
        c.windows = window.map { [WindowInfo(id: CGWindowID($0.windowNumber), pid: 0, app: "自检窗口", layer: 0, alpha: 1, frame: $0.frame)] } ?? []
        c.onSession = body
        return c
    }

    private static func capture(round: Int, window: NSWindow) async {
        print("第 \(round) 次")
        let controller = ScreenshotController.shared, layout = ScreenLayout.current(), space = layout.items[0].space
        let pick = PixelRect(x: 601, y: 333, width: 777, height: 501)
        let before = try? await ScreenFreezer.freeze(layout, scope: .onlySelf)
        let outcome = await controller.run(conditions(window: window) { session in
            Task { @MainActor in
                // 压暗、提示都稳定之后再抓一次：窗口亮处应与原画面一致，其余是 65%
                try? await Task.sleep(for: .milliseconds(600))
                if round == 1, let before, let shown = try? await ScreenFreezer.freeze(layout, scope: .onlySelf) {
                    let hole = space.pixelRect(fromCocoa: window.frame)!
                    // 避开圆角、蓝边和放大镜，只看窗口左上部分
                    let bright = PixelRect(x: hole.x + 60, y: hole.y + 60, width: 200, height: 100)
                    let dark = PixelRect(x: 20, y: space.size.height - 200, width: 200, height: 150)
                    check(worst(before[0].image, shown[0].image, in: bright, times: 1) <= 1, "遮罩里的窗口和真实画面逐像素一致")
                    check(worst(before[0].image, shown[0].image, in: dark, times: 1 - ScreenshotStyle.dim) <= 2, "窗口以外正好压暗 35%")
                    let r = await CornerProbe().radius(of: CGWindowID(window.windowNumber), scale: space.scale)
                    print("  系统窗口圆角量出来是 \(r.map { String(format: "%.1f", $0) } ?? "量不到") pt")
                }
                if case .cancelled = await controller.run(.init()) {} else { check(false, "进行中再次调用应直接返回已取消") }
                session.pointerPressed(at: space.cocoaPoint(centerOf: .init(x: pick.x, y: pick.y)))
                session.pointerMoved(to: space.cocoaPoint(centerOf: .init(x: 900, y: 700)))
                session.pointerReleased(at: space.cocoaPoint(centerOf: .init(x: pick.maxX - 1, y: pick.maxY - 1)))
            }
        })
        let t = controller.lastTimings
        print(String(format: "  定格 %.0fms，界面出现 %.0fms，松手到返回 %.0fms", t.freeze * 1000, t.present * 1000, t.finish * 1000))
        check(t.present < 0.2, "从调用到界面出现不到 200ms")
        guard case .captured(let result) = outcome else { return check(false, "应该截到图，实际是 \(outcome)") }
        check(result.screenRect == space.cocoaRect(pick), "返回的位置正确")
        if let expected = before?.first?.crop(pick) {
            let whole = PixelRect(x: 0, y: 0, width: pick.width, height: pick.height)
            check(result.image.width == pick.width && result.image.height == pick.height
                && worst(expected, result.image, in: whole, times: 1) == 0, "裁出来的图逐像素正确")
        }
        try? await Task.sleep(for: .milliseconds(400))
        check(OverlayRegistry.count == 0, "遮罩已经撤掉")
    }

    private static func cancel() async {
        print("取消")
        let outcome = await ScreenshotController.shared.run(conditions(window: nil) { session in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(200))
                session.cancelRequested()
            }
        })
        if case .cancelled = outcome { check(true, "返回已取消") } else { check(false, "返回已取消") }
        try? await Task.sleep(for: .milliseconds(400))
        check(OverlayRegistry.count == 0, "遮罩已经撤掉")
    }

    /// 两张图在 `rect` 里相差最大的通道值，a 先乘上 `k`
    private static func worst(_ a: CGImage, _ b: CGImage, in rect: PixelRect, times k: Double) -> Int {
        func bytes(_ image: CGImage, _ r: PixelRect) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: r.width * r.height * 4)
            guard let part = image.cropping(to: r.cgRect), let space = image.colorSpace else { return out }
            out.withUnsafeMutableBytes { p in
                CGContext(data: p.baseAddress, width: r.width, height: r.height, bitsPerComponent: 8, bytesPerRow: r.width * 4, space: space,
                          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?
                    .draw(part, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
            }
            return out
        }
        let x = bytes(a, rect), y = bytes(b, rect)
        var out = 0
        for i in x.indices where i % 4 != 3 { out = max(out, abs(Int((Double(x[i]) * k).rounded()) - Int(y[i]))) }
        return out
    }
}
