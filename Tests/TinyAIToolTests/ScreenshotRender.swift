import AppKit
import Metal
import QuartzCore
import Testing
@testable import TinyAITool

/// 用 Core Animation 自己的渲染引擎把图层树画进纹理，不需要屏幕。
/// 和上屏走的是同一套合成（最近邻放大、连续圆角、正在进行的动画都是真的）。
@MainActor
final class LayerRenderer {
    let width: Int, height: Int
    private let queue: MTLCommandQueue
    private let texture: MTLTexture
    private let buffer: MTLBuffer
    private let renderer: CARenderer
    static let space = CGColorSpace(name: CGColorSpace.displayP3)!

    init?(layer: CALayer, scale: CGFloat) {
        width = Int(layer.bounds.width * scale)
        height = Int(layer.bounds.height * scale)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let texture = device.makeTexture(descriptor: d),
              let buffer = device.makeBuffer(length: width * height * 4, options: .storageModeShared) else { return nil }
        self.queue = queue
        self.texture = texture
        self.buffer = buffer
        renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue, kCARendererColorSpace: Self.space])
        // 纹理按像素算，根图层放大到像素尺寸
        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        root.anchorPoint = .zero
        root.position = .zero
        root.isGeometryFlipped = false
        root.sublayerTransform = CATransform3DMakeScale(scale, scale, 1)
        layer.anchorPoint = .zero
        layer.position = .zero
        root.addSublayer(layer)
        renderer.layer = root
        renderer.bounds = root.bounds
    }

    func frame(at time: CFTimeInterval = CACurrentMediaTime()) -> CGImage {
        CATransaction.flush()
        // 先清空：没盖住的地方应当是透明
        let clear = MTLRenderPassDescriptor()
        clear.colorAttachments[0].texture = texture
        clear.colorAttachments[0].loadAction = .clear
        clear.colorAttachments[0].storeAction = .store
        clear.colorAttachments[0].clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0)
        let c = queue.makeCommandBuffer()!
        c.makeRenderCommandEncoder(descriptor: clear)!.endEncoding()
        c.commit()

        renderer.beginFrame(atTime: time, timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()

        let b = queue.makeCommandBuffer()!
        let blit = b.makeBlitCommandEncoder()!
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(), sourceSize: .init(width: width, height: height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: width * 4, destinationBytesPerImage: width * height * 4)
        blit.endEncoding()
        b.commit()
        b.waitUntilCompleted()
        // 纹理是自下而上的，翻成图片的自上而下
        let stride = width * 4
        var data = Data(capacity: stride * height)
        for y in (0..<height).reversed() { data.append(buffer.contents().advanced(by: y * stride).assumingMemoryBound(to: UInt8.self), count: stride) }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride, space: Self.space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}

/// 按像素读一张图（BGRA）
struct Pixels {
    let width: Int, height: Int
    private let data: [UInt8]

    init(_ image: CGImage) {
        width = image.width
        height = image.height
        var d = [UInt8](repeating: 0, count: width * height * 4)
        d.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        data = d
    }

    subscript(x: Int, y: Int) -> SIMD3<Int> {
        let i = (y * width + x) * 4
        return .init(Int(data[i + 2]), Int(data[i + 1]), Int(data[i]))
    }

    static func distance(_ a: SIMD3<Int>, _ b: SIMD3<Int>) -> Int { max(abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z)) }
}

/// 画面验收：设了 `TINYAI_RENDER_DIR` 才跑，把每个演示场景逐帧存成 PNG，屏幕锁着也能看。
/// 用法：TINYAI_RENDER_DIR=/某目录 swift test --filter ScreenshotRenderDump
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TINYAI_RENDER_DIR"] != nil))
struct ScreenshotRenderDump {
    @Test(arguments: ScreenshotDemo.Tour.allCases)
    func dump(_ tour: ScreenshotDemo.Tour) async throws {
        let env = ProcessInfo.processInfo.environment
        if let only = env["TINYAI_RENDER_ONLY"], only != tour.rawValue { return }
        let dir = URL(fileURLWithPath: env["TINYAI_RENDER_DIR"]!).appendingPathComponent(tour.rawValue)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let demo = ScreenshotDemo(tour: tour)
        let desktop = CALayer()
        desktop.bounds = demo.view.bounds
        let live = CALayer()
        live.frame = desktop.bounds
        live.contents = demo.frozen.image
        desktop.addSublayer(live)
        desktop.addSublayer(demo.view.canvas.layer!)
        let renderer = try #require(LayerRenderer(layer: desktop, scale: 2))
        _ = renderer.frame()

        var done = false
        Task { @MainActor in
            await demo.play(tour)
            done = true
        }
        var frames: [(Double, CGImage)] = []
        let start = CACurrentMediaTime()
        var last = start
        while !done {
            let now = CACurrentMediaTime()
            demo.pointer.advance(to: now)
            demo.view.advance(min(now - last, 1 / 30))
            last = now
            frames.append((now - start, renderer.frame(at: now)))
            // 让脚本和延时回调有机会走；约 60fps
            try await Task.sleep(for: .milliseconds(max(1, 12 - Int((CACurrentMediaTime() - now) * 1000))))
        }
        demo.pointer.report()
        var times = ""
        for (i, f) in frames.enumerated() {
            let name = String(format: "%05d.png", i + 1)
            try #require(ImageAttachment.encode(f.1, as: .png)).write(to: dir.appendingPathComponent(name))
            times += String(format: "%@ %.4f\n", name, f.0)
        }
        try times.write(to: dir.appendingPathComponent("times.txt"), atomically: true, encoding: .utf8)
        print("\(tour.rawValue)：\(frames.count) 帧，\(String(format: "%.2f", frames.last?.0 ?? 0)) 秒")
    }
}
