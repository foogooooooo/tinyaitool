import AppKit
import QuartzCore
import SwiftUI

/// 登记截图界面的演示场景。全部用画出来的假桌面 + 脚本驱动的虚拟指针，不碰真实屏幕、不发键鼠事件。
@MainActor
func registerScreenshotScenes() {
    for tour in ScreenshotDemo.Tour.allCases {
        DemoHarness.scenes[tour.rawValue] = { _ in ScreenshotDemo.present(tour) }
    }
    DemoHarness.scenes["shot-selfcheck"] = { _ in ScreenshotSelfCheck.run() }
}

@MainActor
final class ScreenshotDemo {
    enum Tour: String, CaseIterable {
        /// 高亮框在窗口之间滑动，靠边时放大镜换边
        case hover = "shot-hover"
        /// 拖选 + 放大镜 + 空格平移 + Shift 正方形 + 方向键
        case drag = "shot-drag"
        /// 松手完成
        case finish = "shot-finish"
        /// 误触后回到悬停，再取消
        case cancel = "shot-cancel"
        /// 「减弱动态效果」下的悬停
        case reduced = "shot-reduced"
    }

    static let size = CGSize(width: 1000, height: 640)
    private static var current: ScreenshotDemo?

    let view: ScreenshotOverlayView
    let session: ScreenshotSession
    let pointer: VirtualPointer
    let frozen: FrozenFrame
    /// 界面已经完全淡出、移走
    private(set) var isGone = false

    /// 在一个压在最底下的普通窗口里演
    static func present(_ tour: Tour) {
        guard let screen = NSScreen.screens.first else {
            print("现在没有可用的屏幕")
            return
        }
        let origin = CGPoint(x: (screen.frame.midX - size.width / 2).rounded(), y: (screen.frame.midY - size.height / 2).rounded())
        let demo = ScreenshotDemo(tour: tour, origin: origin, scale: screen.backingScaleFactor)
        current = demo

        let window = NSWindow(contentRect: .init(origin: origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // 遮罩下面放同一张图当「真实桌面」，淡出时露出来的就是它
        let root = NSView(frame: .init(origin: .zero, size: size))
        let desktop = NSView(frame: root.bounds)
        desktop.layer = CALayer()
        desktop.wantsLayer = true
        desktop.layer?.contents = demo.frozen.image
        root.addSubview(desktop)
        window.contentView = root
        DemoHarness.present(window)

        demo.pointer.attach(to: root)
        Task { @MainActor in
            // 先录到一小段没有遮罩的桌面
            try? await Task.sleep(for: .milliseconds(700))
            root.addSubview(demo.view)
            await demo.play(tour)
            demo.pointer.report()
        }
    }

    init(tour: Tour, origin: CGPoint = .zero, scale: CGFloat = 2) {
        let space = ScreenSpace(frame: .init(origin: origin, size: Self.size), scale: scale)
        frozen = FrozenFrame(image: FakeDesktop.image(size: Self.size, scale: scale))
        view = ScreenshotOverlayView(space: space, frozen: frozen, topInset: FakeDesktop.menuBarHeight,
                                     reducesMotion: tour == .reduced || Motion.isReduced, usesSystemCursor: false)
        let windows = FakeDesktop.windows.enumerated().map { i, w in
            WindowInfo(id: CGWindowID(i + 1), pid: 0, app: w.app, layer: 0, alpha: 1, frame: w.frame.offsetBy(dx: origin.x, dy: origin.y))
        }
        let start = CGPoint(x: origin.x + 250, y: origin.y + 330)
        session = ScreenshotSession(panes: [.init(view: view, rects: windows.map { space.pixelRect(fromCocoa: $0.frame) })],
                                    windows: windows, pointer: start)
        pointer = VirtualPointer(session: session, origin: origin, at: start)
        session.probeRadius = { id, _ in
            // 模拟真实流程里几十毫秒后才量到圆角
            try? await Task.sleep(for: .milliseconds(40))
            return FakeDesktop.windows[Int(id) - 1].radius
        }
        session.onEnd = { [weak self] in self?.finished($0) }
    }

    func play(_ tour: Tour) async {
        session.begin()
        switch tour {
        case .hover, .reduced: await hoverTour()
        case .drag: await dragTour()
        case .finish: await finishTour()
        case .cancel: await cancelTour()
        }
    }

    private func finished(_ end: ScreenshotSession.End) {
        switch end {
        case .cancelled:
            print("已取消")
            leave(after: 0)
        case .picked(_, let rect, let app):
            print("选中 \(rect) App \(app ?? "无")")
            leave(after: ScreenshotStyle.flash)
        }
    }

    private func leave(after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
            session.dissolve()
            DispatchQueue.main.asyncAfter(deadline: .now() + ScreenshotStyle.fadeOut + 0.03) { [self] in
                view.removeFromSuperview()
                isGone = true
            }
        }
    }

    // MARK: 脚本（坐标：假桌面左下原点）

    private func hoverTour() async {
        await pointer.wait(0.5)
        await pointer.glide(to: .init(x: 620, y: 260), 0.35)
        await pointer.wait(0.4)
        await pointer.glide(to: .init(x: 830, y: 480), 0.3)
        await pointer.wait(0.4)
        await pointer.glide(to: .init(x: 962, y: 440), 0.35)
        await pointer.wait(0.35)
        // 途中改主意：滑到一半折返，弹簧不停顿
        await pointer.glide(to: .init(x: 200, y: 300), 0.28)
        await pointer.wait(0.06)
        await pointer.glide(to: .init(x: 700, y: 200), 0.2)
        await pointer.wait(0.4)
        // 右下角：放大镜换到左上
        await pointer.glide(to: .init(x: 976, y: 26), 0.45)
        await pointer.wait(0.5)
        await pointer.glide(to: .init(x: 120, y: 90), 0.4)
        await pointer.wait(0.4)
        // 屏幕角：放大镜里露出屏幕外的部分
        await pointer.glide(to: .init(x: 1, y: 639), 0.4)
        await pointer.wait(0.5)
    }

    private func dragTour() async {
        await pointer.wait(0.4)
        await pointer.glide(to: .init(x: 430, y: 420), 0.3)
        await pointer.wait(0.2)
        session.pointerPressed(at: pointer.global)
        await pointer.glide(to: .init(x: 690, y: 250), 0.55)
        await pointer.wait(0.3)
        for _ in 0..<4 {
            pointer.nudge(dx: 1, dy: 0)
            await pointer.wait(0.08)
        }
        await pointer.wait(0.2)
        // 空格平移，撞到右边停住
        session.panChanged(true)
        await pointer.glide(to: .init(x: 860, y: 330), 0.4)
        await pointer.glide(to: .init(x: 990, y: 300), 0.25)
        await pointer.glide(to: .init(x: 800, y: 200), 0.35)
        session.panChanged(false)
        await pointer.wait(0.2)
        session.squareChanged(true)
        await pointer.wait(0.3)
        await pointer.glide(to: .init(x: 880, y: 130), 0.35)
        session.squareChanged(false)
        await pointer.wait(0.25)
        // 反向拖过起点：放大镜跟着换到外侧
        await pointer.glide(to: .init(x: 330, y: 560), 0.6)
        await pointer.wait(0.5)
    }

    private func finishTour() async {
        await pointer.wait(0.4)
        await pointer.glide(to: .init(x: 440, y: 390), 0.25)
        session.pointerPressed(at: pointer.global)
        await pointer.glide(to: .init(x: 780, y: 180), 0.45)
        await pointer.wait(0.15)
        session.pointerReleased(at: pointer.global)
        await pointer.wait(0.7)
    }

    private func cancelTour() async {
        await pointer.wait(0.4)
        await pointer.glide(to: .init(x: 820, y: 470), 0.3)
        await pointer.wait(0.2)
        // 手抖拖出一小截：回到悬停，不报错
        session.pointerPressed(at: pointer.global)
        await pointer.glide(to: .init(x: 832, y: 465), 0.12)
        await pointer.wait(0.1)
        session.pointerReleased(at: pointer.global)
        await pointer.wait(0.5)
        session.cancelRequested()
        await pointer.wait(0.5)
    }
}

/// 脚本驱动的指针：按显示器刷新率走，和真实鼠标一样每帧喂一次位置。离屏渲染时由外部逐帧推进
@MainActor
final class VirtualPointer: NSObject {
    private let session: ScreenshotSession
    private let origin: CGPoint
    private(set) var position: CGPoint
    private var link: CADisplayLink?
    private var move: Move?
    private(set) var costs: [Double] = []

    private struct Move {
        var from: CGPoint
        var to: CGPoint
        var start: CFTimeInterval
        var duration: Double
        var done: CheckedContinuation<Void, Never>
    }

    init(session: ScreenshotSession, origin: CGPoint, at global: CGPoint) {
        self.session = session
        self.origin = origin
        position = CGPoint(x: global.x - origin.x, y: global.y - origin.y)
    }

    var global: CGPoint { .init(x: position.x + origin.x, y: position.y + origin.y) }

    func attach(to view: NSView) {
        let l = view.displayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = .init(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        l.isPaused = true
        link = l
    }

    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    func glide(to p: CGPoint, _ duration: Double) async {
        await withCheckedContinuation { c in
            move = Move(from: position, to: p, start: CACurrentMediaTime(), duration: duration, done: c)
            link?.isPaused = false
        }
    }

    func nudge(dx: Int, dy: Int) {
        session.nudged(dx: dx, dy: dy)
        position.x += CGFloat(dx) / 2
        position.y -= CGFloat(dy) / 2
    }

    @objc private func tick(_ l: CADisplayLink) {
        advance(to: l.targetTimestamp)
        if move == nil { l.isPaused = true }
    }

    func advance(to now: CFTimeInterval) {
        guard let m = move else { return }
        let t = min(max((now - m.start) / m.duration, 0), 1)
        let k = t * t * (3 - 2 * t)
        position = CGPoint(x: m.from.x + (m.to.x - m.from.x) * k, y: m.from.y + (m.to.y - m.from.y) * k)
        let t0 = CACurrentMediaTime()
        session.pointerMoved(to: global)
        costs.append(CACurrentMediaTime() - t0)
        if t >= 1 {
            move = nil
            m.done.resume()
        }
    }

    func report() {
        guard !costs.isEmpty else { return }
        let sorted = costs.sorted()
        print(String(format: "指针移动 %d 次，每次处理：平均 %.3fms，P95 %.3fms，最大 %.3fms", costs.count,
                     costs.reduce(0, +) / Double(costs.count) * 1000, sorted[Int(Double(sorted.count) * 0.95)] * 1000, sorted.last! * 1000))
    }
}

// MARK: - 假桌面

/// 画出来的假桌面：几个互相遮挡的窗口，有细线和小字，方便检查像素是否对得上
enum FakeDesktop {
    struct Window {
        var app: String
        var frame: CGRect
        var radius: CGFloat
    }

    static let menuBarHeight: CGFloat = 26
    /// 从前到后
    static let windows: [Window] = [
        .init(app: "代码", frame: .init(x: 420, y: 100, width: 420, height: 320), radius: 16),
        .init(app: "照片", frame: .init(x: 690, y: 330, width: 262, height: 236), radius: 26),
        .init(app: "备忘录", frame: .init(x: 70, y: 150, width: 400, height: 400), radius: 20)
    ]

    @MainActor
    static func image(size: CGSize, scale: CGFloat) -> CGImage {
        let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.displayP3)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        drawWallpaper(size)
        drawNotes(windows[2], scale)
        drawPhotos(windows[1], scale)
        drawCode(windows[0], scale)
        drawMenuBar(size)
        return ctx.makeImage()!
    }

    private static func fill(_ path: NSBezierPath, _ hex: UInt32, _ a: CGFloat = 1) {
        NSColor(hex: hex, alpha: a).setFill()
        path.fill()
    }

    private static func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ hex: UInt32,
                             weight: NSFont.Weight = .regular, mono: Bool = false) {
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        (s as NSString).draw(at: .init(x: x, y: y), withAttributes: [.font: font, .foregroundColor: NSColor(hex: hex)])
    }

    private static func drawWallpaper(_ size: CGSize) {
        NSGradient(colors: [NSColor(hex: 0x1F4E79), NSColor(hex: 0x5B8DB8), NSColor(hex: 0xF2B28C)])!
            .draw(in: CGRect(origin: .zero, size: size), angle: -70)
        for (i, c) in [(0, 0x3C6E8F), (1, 0x2B5672), (2, 0x193B52)] as [(Int, UInt32)] {
            let p = NSBezierPath(), base = 220 - CGFloat(i) * 70
            p.move(to: .zero)
            for x in stride(from: 0, through: size.width, by: 4) {
                let y = base + sin(x / (120 - CGFloat(i) * 18) + CGFloat(i) * 1.7) * 34 + sin(x / 47 + CGFloat(i)) * 12
                p.line(to: .init(x: x, y: y))
            }
            p.line(to: .init(x: size.width, y: 0))
            p.close()
            fill(p, c)
        }
    }

    private static func shell(_ w: Window, _ scale: CGFloat, _ hex: UInt32) -> NSBezierPath {
        let p = NSBezierPath(cgPath: RoundedRectangle(cornerRadius: w.radius, style: .continuous).path(in: w.frame).cgPath)
        NSGraphicsContext.saveGraphicsState()
        let s = NSShadow()
        s.shadowColor = NSColor.black.withAlphaComponent(0.4)
        // 投影按像素算，不受缩放影响
        s.shadowBlurRadius = 26 * scale
        s.shadowOffset = .init(width: 0, height: -12 * scale)
        s.set()
        fill(p, hex)
        NSGraphicsContext.restoreGraphicsState()
        return p
    }

    private static func lights(_ w: Window) {
        for (i, c) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
            fill(NSBezierPath(ovalIn: .init(x: w.frame.minX + 16 + CGFloat(i) * 20, y: w.frame.maxY - 28, width: 12, height: 12)), UInt32(c))
        }
    }

    private static func drawNotes(_ w: Window, _ scale: CGFloat) {
        _ = shell(w, scale, 0xFFFFFF)
        lights(w)
        text("备忘录", w.frame.midX - 20, w.frame.maxY - 31, 13, 0x333333, weight: .semibold)
        fill(NSBezierPath(rect: .init(x: w.frame.minX, y: w.frame.maxY - 44, width: w.frame.width, height: 1 / scale)), 0xD0D0D0)
        text("周末去哪儿", w.frame.minX + 24, w.frame.maxY - 84, 20, 0x1F1F1F, weight: .bold)
        let lines = ["1. 早上九点出发，先去湖边走一圈", "2. 中午在山脚下吃面，别点太辣", "3. 下午看展，票已经买好了", "",
                     "The quick brown fox jumps over", "the lazy dog. 0123456789", "", "记得带：水、充电宝、雨伞", "回来路上买牛奶和面包"]
        for (i, l) in lines.enumerated() { text(l, w.frame.minX + 24, w.frame.maxY - 118 - CGFloat(i) * 25, 13.5, 0x4F4F4F) }
    }

    private static func drawCode(_ w: Window, _ scale: CGFloat) {
        _ = shell(w, scale, 0x1E232E)
        lights(w)
        text("main.swift", w.frame.midX - 30, w.frame.maxY - 30, 12, 0xBAC6D9, weight: .medium)
        fill(NSBezierPath(rect: .init(x: w.frame.minX, y: w.frame.maxY - 40, width: w.frame.width, height: 1 / scale)), 0x394255)
        let code: [(String, UInt32)] = [("import AppKit", 0xC792EA), ("", 0), ("struct PixelRect {", 0x82AAFF), ("    var x: Int, y: Int", 0xEEF2F8),
                                        ("    var width: Int", 0xEEF2F8), ("    var height: Int", 0xEEF2F8), ("}", 0x82AAFF), ("", 0),
                                        ("// 对齐物理像素", 0x7F8CA3), ("let line = 1 / scale", 0xC3E88D), ("view.apply(state)", 0xFFCB6B)]
        for (i, l) in code.enumerated() {
            let y = w.frame.maxY - 66 - CGFloat(i) * 21
            text("\(i + 1)", w.frame.minX + (i < 9 ? 22 : 15), y, 12, 0x5C6880, mono: true)
            text(l.0, w.frame.minX + 46, y, 12, l.1, mono: true)
        }
    }

    private static func drawPhotos(_ w: Window, _ scale: CGFloat) {
        let p = shell(w, scale, 0xF4F1EC)
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        let photo = CGRect(x: w.frame.minX, y: w.frame.minY, width: w.frame.width, height: w.frame.height - 44)
        // 高饱和 P3 颜色，用来看色彩有没有发灰
        NSGradient(colors: [NSColor(displayP3Red: 1, green: 0.32, blue: 0.1, alpha: 1), NSColor(displayP3Red: 1, green: 0.8, blue: 0.2, alpha: 1)])!
            .draw(in: photo, angle: 65)
        fill(NSBezierPath(ovalIn: .init(x: photo.midX - 10, y: photo.minY + 70, width: 80, height: 80)), 0xFFF6D8)
        let hill = NSBezierPath()
        hill.move(to: .init(x: photo.minX, y: photo.minY))
        hill.line(to: .init(x: photo.minX, y: photo.minY + 40))
        hill.curve(to: .init(x: photo.maxX, y: photo.minY + 58), controlPoint1: .init(x: photo.minX + 90, y: photo.minY + 118),
                   controlPoint2: .init(x: photo.minX + 160, y: photo.minY + 6))
        hill.line(to: .init(x: photo.maxX, y: photo.minY))
        fill(hill, 0x7A2E3A)
        NSGraphicsContext.restoreGraphicsState()
        lights(w)
        text("照片", w.frame.midX - 13, w.frame.maxY - 31, 13, 0x333333, weight: .semibold)
    }

    private static func drawMenuBar(_ size: CGSize) {
        fill(NSBezierPath(rect: .init(x: 0, y: size.height - menuBarHeight, width: size.width, height: menuBarHeight)), 0xFFFFFF, 0.72)
        var x: CGFloat = 16
        for (i, t) in ["访达", "文件", "编辑", "显示", "前往", "窗口", "帮助"].enumerated() {
            text(t, x, size.height - 21, 13, 0x1F1F1F, weight: i == 0 ? .bold : .regular)
            x += 44
        }
        text("12月24日 周四  10:24", size.width - 150, size.height - 21, 13, 0x1F1F1F)
    }
}
