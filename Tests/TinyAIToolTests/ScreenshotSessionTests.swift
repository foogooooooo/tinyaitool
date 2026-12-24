import AppKit
import CoreVideo
import Testing
@testable import TinyAITool

/// 彩色噪点图：每个像素都不一样，错一个像素就能测出来
private func noise(_ size: PixelSize, space: CGColorSpace = CGColorSpace(name: CGColorSpace.displayP3)!) -> CGImage {
    let ctx = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: size.width * 4, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    var seed: UInt32 = 12345
    for i in 0..<size.width * size.height {
        for c in 0..<3 {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            p[i * 4 + c] = UInt8(truncatingIfNeeded: seed >> 24)
        }
        p[i * 4 + 3] = 255
    }
    return ctx.makeImage()!
}

/// 和 SCK 给的一样：IOSurface 支撑的 BGRA 像素缓冲
private func pixelBuffer(_ image: CGImage) -> CVPixelBuffer {
    var out: CVPixelBuffer?
    CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
    let px = out!
    CVBufferSetAttachment(px, kCVImageBufferCGColorSpaceKey, image.colorSpace!, .shouldPropagate)
    CVPixelBufferLockBaseAddress(px, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(px), width: image.width, height: image.height, bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(px), space: image.colorSpace!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    CVPixelBufferUnlockBaseAddress(px, [])
    return px
}

@MainActor
@Suite struct ScreenshotSessionTests {
    /// 主屏 2x + 左边一块 1x 副屏（负坐标）
    @MainActor private final class Rig {
        let session: ScreenshotSession
        let spaces: [ScreenSpace]
        var ends: [ScreenshotSession.End] = []
        var warps: [CGPoint] = []

        init(pointer: CGPoint) {
            spaces = [ScreenSpace(frame: .init(x: 0, y: 0, width: 400, height: 300), scale: 2),
                      ScreenSpace(frame: .init(x: -300, y: -50, width: 300, height: 200), scale: 1)]
            let windows = [
                WindowInfo(id: 1, pid: 1, app: "前面", layer: 0, alpha: 1, frame: .init(x: 50, y: 50, width: 100, height: 100)),
                WindowInfo(id: 2, pid: 2, app: "后面", layer: 0, alpha: 1, frame: .init(x: 100, y: 20, width: 200, height: 200)),
                WindowInfo(id: 3, pid: 3, app: "跨屏", layer: 0, alpha: 1, frame: .init(x: -100, y: 0, width: 140, height: 100))
            ]
            let panes = spaces.map { s in
                ScreenshotSession.Pane(
                    view: ScreenshotOverlayView(space: s, frozen: .init(image: noise(s.size)), topInset: 24, usesSystemCursor: false),
                    rects: windows.map { s.pixelRect(fromCocoa: $0.frame) }
                )
            }
            session = ScreenshotSession(panes: panes, windows: windows, pointer: pointer)
            session.onEnd = { [weak self] in self?.ends.append($0) }
            session.warpCursor = { [weak self] in self?.warps.append($0) }
            session.begin()
        }

        var picked: (screen: Int, rect: PixelRect, app: String?)? {
            guard case .picked(let s, let r, let a)? = ends.first else { return nil }
            return (s, r, a)
        }
    }

    @Test func clickTakesTheWindowUnderThePointer() throws {
        let rig = Rig(pointer: .init(x: 120, y: 80))
        rig.session.pointerPressed(at: .init(x: 120, y: 80))
        // 按下后抖到旁边窗口上，只要没超过 4pt，截的仍是按下时亮着的那个
        rig.session.pointerReleased(at: .init(x: 122, y: 81))
        let p = try #require(rig.picked)
        #expect(p.app == "前面")
        #expect(rig.spaces[0].cocoaRect(p.rect) == .init(x: 50, y: 50, width: 100, height: 100))
    }

    @Test func clickOnBareDesktopTakesTheWholeScreen() throws {
        let rig = Rig(pointer: .init(x: 390, y: 290))
        rig.session.pointerPressed(at: .init(x: 390, y: 290))
        rig.session.pointerReleased(at: .init(x: 390, y: 290))
        let p = try #require(rig.picked)
        #expect(p.app == nil)
        #expect(rig.spaces[0].cocoaRect(p.rect) == rig.spaces[0].frame)
    }

    @Test func dragReportsAppAtItsCenter() throws {
        let rig = Rig(pointer: .init(x: 200, y: 200))
        rig.session.pointerPressed(at: .init(x: 200, y: 200))
        rig.session.pointerMoved(to: .init(x: 280, y: 100))
        rig.session.pointerReleased(at: .init(x: 280, y: 100))
        let p = try #require(rig.picked)
        #expect(p.app == "后面")
        #expect(p.rect == .init(x: 400, y: 200, width: 161, height: 201))
    }

    @Test func dragStaysOnTheScreenWhereItStarted() throws {
        let rig = Rig(pointer: .init(x: 100, y: 100))
        rig.session.pointerPressed(at: .init(x: 100, y: 100))
        rig.session.pointerMoved(to: .init(x: -200, y: 60))
        rig.session.pointerReleased(at: .init(x: -200, y: 60))
        let p = try #require(rig.picked)
        #expect(p.screen == 0)
        #expect(p.rect.x == 0 && p.rect.maxX == 201)
    }

    @Test func secondScreenUsesItsOwnScale() throws {
        let rig = Rig(pointer: .init(x: 100, y: 100))
        rig.session.pointerMoved(to: .init(x: -250, y: 100))
        rig.session.pointerPressed(at: .init(x: -250, y: 100))
        rig.session.pointerMoved(to: .init(x: -201, y: 51))
        rig.session.pointerReleased(at: .init(x: -201, y: 51))
        let p = try #require(rig.picked)
        #expect(p.screen == 1)
        #expect(p.rect == .init(x: 50, y: 50, width: 50, height: 50))
        #expect(rig.spaces[1].cocoaRect(p.rect) == .init(x: -250, y: 50, width: 50, height: 50))
    }

    @Test func windowAcrossScreensIsCutToTheClickedOne() throws {
        let rig = Rig(pointer: .init(x: -50, y: 50))
        rig.session.pointerPressed(at: .init(x: -50, y: 50))
        rig.session.pointerReleased(at: .init(x: -50, y: 50))
        let p = try #require(rig.picked)
        #expect(p.app == "跨屏")
        #expect(rig.spaces[1].cocoaRect(p.rect) == .init(x: -100, y: 0, width: 100, height: 100))
    }

    @Test func misfireKeepsGoingAndNextClickStillWorks() throws {
        let rig = Rig(pointer: .init(x: 200, y: 200))
        rig.session.pointerPressed(at: .init(x: 200, y: 200))
        rig.session.pointerMoved(to: .init(x: 206, y: 200))
        rig.session.pointerReleased(at: .init(x: 206, y: 200))
        #expect(rig.ends.isEmpty)
        rig.session.pointerPressed(at: .init(x: 206, y: 200))
        rig.session.pointerReleased(at: .init(x: 206, y: 200))
        #expect(rig.picked?.app == "后面")
    }

    @Test func cancelEndsOnceAndLaterInputIsIgnored() {
        let rig = Rig(pointer: .init(x: 200, y: 200))
        rig.session.pointerPressed(at: .init(x: 200, y: 200))
        rig.session.cancelRequested()
        rig.session.cancelRequested()
        rig.session.pointerReleased(at: .init(x: 200, y: 200))
        rig.session.confirmRequested()
        rig.session.nudged(dx: 1, dy: 0)
        #expect(rig.ends.count == 1)
        #expect(rig.picked == nil)
        #expect(rig.warps.isEmpty)
    }

    @Test func arrowKeysWarpToThePixelCenter() {
        let rig = Rig(pointer: .init(x: 200, y: 200))
        rig.session.nudged(dx: 1, dy: 0)
        rig.session.nudged(dx: 0, dy: 10)
        #expect(rig.warps == [.init(x: 200.75, y: 199.75), .init(x: 200.75, y: 194.75)])
    }
}

@MainActor
@Suite struct FrozenFrameTests {
    let size = PixelSize(width: 300, height: 200)

    /// 源图用 sRGB 就不涉及换算，每个像素都必须原样
    @Test func cropIsPixelExact() throws {
        let source = noise(size, space: CGColorSpace(name: CGColorSpace.sRGB)!)
        for frame in [FrozenFrame(image: source), try #require(FrozenFrame(pixelBuffer: pixelBuffer(source)))] {
            #expect(frame.size == size)
            let r = PixelRect(x: 37, y: 11, width: 101, height: 63)
            let out = try #require(frame.crop(r))
            #expect(out.width == 101 && out.height == 63)
            let a = Pixels(source), b = Pixels(out)
            var wrong = 0
            for y in 0..<r.height { for x in 0..<r.width where a[r.x + x, r.y + y] != b[x, y] { wrong += 1 } }
            #expect(wrong == 0)
        }
    }

    @Test func resultIsConvertedToSRGBNotJustRelabelled() throws {
        // P3 (200,100,50) 换成 sRGB 会更「极端」；直接改标签则数值不变，看起来发灰
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let ctx = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: p3,
                            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let color = CGColor(colorSpace: p3, components: [200 / 255, 100 / 255, 50 / 255, 1])!
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        let image = try #require(FrozenFrame(image: ctx.makeImage()!).crop(.init(x: 0, y: 0, width: 40, height: 40)))
        #expect(image.colorSpace?.name == CGColorSpace.sRGB)

        let want = try #require(color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .relativeColorimetric, options: nil)?.components)
        let expected = SIMD3(Int((want[0] * 255).rounded()), Int((want[1] * 255).rounded()), Int((want[2] * 255).rounded()))
        #expect(expected.x > 205 && expected.z < 45)
        #expect(Pixels.distance(Pixels(image)[20, 20], expected) <= 1)

        // PNG 用到时才编码，内容和 image 一致
        let png = ScreenshotResult(image: image, screenRect: .zero, sourceApp: nil).pngData
        let src = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
        #expect(decoded.colorSpace?.name == CGColorSpace.sRGB)
        #expect(Pixels(decoded)[20, 20] == Pixels(image)[20, 20])
        #expect(ScreenshotResult(image: image, pngData: Data([1]), screenRect: .zero, sourceApp: nil).pngData == Data([1]))
    }

    @Test func cropOutsideReturnsNil() {
        #expect(FrozenFrame(image: noise(size)).crop(.init(x: 500, y: 0, width: 10, height: 10)) == nil)
    }
}

/// 用 Core Animation 的渲染引擎真的画一遍，逐像素比对
@MainActor
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
struct ScreenshotPixelTests {
    @MainActor private struct Stage {
        let space: ScreenSpace
        let source: Pixels
        let view: ScreenshotOverlayView
        let renderer: LayerRenderer

        init(scale: CGFloat, surface: Bool) throws {
            space = ScreenSpace(frame: .init(x: 0, y: 0, width: 500, height: 400), scale: scale)
            let image = noise(space.size)
            source = Pixels(image)
            let frozen = surface ? try #require(FrozenFrame(pixelBuffer: pixelBuffer(image))) : FrozenFrame(image: image)
            view = ScreenshotOverlayView(space: space, frozen: frozen, topInset: 0, reducesMotion: true, usesSystemCursor: true)
            renderer = try #require(LayerRenderer(layer: view.canvas.layer!, scale: scale))
        }

        /// 所有淡入都放完之后的画面
        func settled() -> Pixels { Pixels(renderer.frame(at: CACurrentMediaTime() + 5)) }
    }

    /// 刚出现的那一帧必须和原画面一模一样：不闪、不偏
    @Test(arguments: [1.0, 2], [false, true]) func firstFrameIsIdenticalToTheScreen(_ scale: Double, _ surface: Bool) throws {
        let s = try Stage(scale: scale, surface: surface)
        let shown = Pixels(s.renderer.frame())
        var worst = 0
        for y in 0..<shown.height { for x in 0..<shown.width { worst = max(worst, Pixels.distance(shown[x, y], s.source[x, y])) } }
        #expect(worst <= 1)
    }

    @Test(arguments: [1.0, 2], [false, true]) func selectionIsBrightAndSharpEdged(_ scale: Double, _ surface: Bool) throws {
        let s = try Stage(scale: scale, surface: surface)
        // 奇数起点和尺寸：最容易错半个像素的情况
        let r = PixelRect(x: 101, y: 67, width: 151, height: 93)
        s.view.appear()
        s.view.setSelection(r)
        let shown = s.settled()
        var inside = 0, outside = 0, notWhite = 0
        for y in 0..<shown.height {
            for x in 0..<shown.width {
                let p = PixelPoint(x: x, y: y)
                let near = PixelRect(x: r.x - 14, y: r.y - 14, width: r.width + 28, height: r.height + 28)
                if r.contains(p) {
                    inside = max(inside, Pixels.distance(shown[x, y], s.source[x, y]))
                } else if !near.contains(p) {
                    let v = s.source[x, y]
                    let dimmed = SIMD3(Int((Double(v.x) * 0.65).rounded()), Int((Double(v.y) * 0.65).rounded()), Int((Double(v.z) * 0.65).rounded()))
                    outside = max(outside, Pixels.distance(shown[x, y], dimmed))
                }
            }
        }
        // 选区外紧贴的一圈是纯白，正好 1 个物理像素
        for x in r.x..<r.maxX where shown[x, r.y - 1] != .init(255, 255, 255) || shown[x, r.maxY] != .init(255, 255, 255) { notWhite += 1 }
        for y in r.y..<r.maxY where shown[r.x - 1, y] != .init(255, 255, 255) || shown[r.maxX, y] != .init(255, 255, 255) { notWhite += 1 }
        #expect(inside <= 1)
        #expect(outside <= 2)
        #expect(notWhite == 0)
        // 边线再往外一像素就不是白的
        let mid = r.y + r.height / 2
        #expect(shown[r.x - 2, mid].x < 200)
    }

    /// 放大镜：每一格都是对应那个像素的颜色，中心格就是光标所在像素
    @Test(arguments: [1.0, 2], [false, true]) func loupeCellsMatchSourcePixels(_ scale: Double, _ surface: Bool) throws {
        let s = try Stage(scale: scale, surface: surface)
        for p in [PixelPoint(x: 203, y: 151), .init(x: 0, y: 0), .init(x: s.space.size.width - 1, y: s.space.size.height - 1)] {
            s.view.setPointer(p, label: .init(width: 1, height: 1))
            let shown = s.settled()
            let side = s.view.currentLoupeSide
            let cell = Int(8 * scale)
            // 镜片左上角（像素）
            let gap = Int(ScreenshotStyle.loupeGap * scale), d = Int(ScreenshotStyle.loupeDiameter * scale)
            let blockH = Int(ScreenshotStyle.loupeBlock.height * scale)
            let left = side.right ? p.x + gap : p.x - gap - d
            let top = side.below ? p.y + 1 + gap : p.y + 1 - gap - blockH
            var worst = 0
            // 十字带、网格、外圈之外的格子：取斜对角上几格的中心
            for (dx, dy) in [(0, 0), (1, 1), (-1, -1), (2, -2), (-3, 3), (3, 2), (-2, 1)] {
                let sx = p.x + dx, sy = p.y + dy
                guard s.space.size.bounds.contains(.init(x: sx, y: sy)) else { continue }
                let cx = left + (7 + dx) * cell + cell / 2, cy = top + (7 + dy) * cell + cell / 2
                worst = max(worst, Pixels.distance(shown[cx, cy], s.source[sx, sy]))
            }
            #expect(worst <= 2, "光标 \(p)，放大镜 \(side)")
        }
    }

    @Test func highlightKeepsPictureInPlace() throws {
        let s = try Stage(scale: 2, surface: true)
        let r = PixelRect(x: 120, y: 80, width: 500, height: 400)
        s.view.appear()
        s.view.setHighlight(r, radius: 20)
        let shown = s.settled()
        var worst = 0
        for y in stride(from: r.y + 50, to: r.maxY - 50, by: 3) {
            for x in stride(from: r.x + 50, to: r.maxX - 50, by: 3) { worst = max(worst, Pixels.distance(shown[x, y], s.source[x, y])) }
        }
        #expect(worst <= 1)
    }
}

@MainActor
@Suite(.serialized) struct ScreenshotLifecycleTests {
    @Test func captureNeverTouchesTheScreenInTests() async {
        guard case .cancelled = await ScreenshotController.shared.capture() else {
            Issue.record("测试环境里不该真的截屏")
            return
        }
        #expect(!ScreenshotController.shared.isActive)
        #expect(OverlayRegistry.count == 0)
    }

    @Test func watchdogRemovesOrphanedWindows() async throws {
        OverlayRegistry.isSessionAlive = { false }
        // 只登记，不显示
        OverlayRegistry.add(ScreenshotOverlayWindow(frame: .init(x: 0, y: 0, width: 50, height: 50), content: NSView(),
                                                    level: .normal, isInteractive: false))
        #expect(OverlayRegistry.count == 1)
        try await waitUntilEmpty()
        #expect(OverlayRegistry.count == 0)
    }

    /// 别的测试会占着主线程，所以等到清空为止，不掐固定时间
    private func waitUntilEmpty() async throws {
        for _ in 0..<200 where OverlayRegistry.count > 0 { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test func watchdogLeavesLiveSessionAlone() async throws {
        OverlayRegistry.isSessionAlive = { true }
        OverlayRegistry.add(ScreenshotOverlayWindow(frame: .init(x: 0, y: 0, width: 50, height: 50), content: NSView(),
                                                    level: .normal, isInteractive: false))
        try await Task.sleep(for: .seconds(1.6))
        #expect(OverlayRegistry.count == 1)
        OverlayRegistry.close(after: 0.05)
        try await waitUntilEmpty()
        #expect(OverlayRegistry.count == 0)
        OverlayRegistry.isSessionAlive = { false }
    }

    @Test func hungCaptureServiceTimesOut() async {
        await #expect(throws: FreezeError.timeout) {
            try await ScreenFreezer.withTimeout(.milliseconds(80)) { () async throws -> Int in
                // 不理会取消的卡死调用
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1) { c.resume() }
                }
                return 1
            }
        }
    }

    @Test func fastResultWinsOverTimeout() async throws {
        #expect(try await ScreenFreezer.withTimeout(.seconds(2)) { 7 } == 7)
    }

    @Test func errorsAreExplainedInPlainWords() {
        #expect(ScreenshotController.message(for: FreezeError.timeout).contains("没有响应"))
        #expect(ScreenshotController.message(for: NSError(domain: "x", code: 1)) == "没能截下屏幕，请再试一次。")
    }

    @Test func layoutComparisonIgnoresMenuBarChanges() {
        let s = ScreenSpace(frame: .init(x: 0, y: 0, width: 100, height: 100), scale: 2)
        let a = ScreenLayout(items: [.init(id: 1, space: s, topInset: 30)], primaryHeight: 100)
        var b = a
        b.items[0].topInset = 0
        #expect(a.isSameGeometry(as: b))
        b.items[0].space = ScreenSpace(frame: .init(x: 0, y: 0, width: 200, height: 100), scale: 1)
        #expect(!a.isSameGeometry(as: b))
    }
}
