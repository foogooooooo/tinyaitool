import AppKit
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

/// 某块屏幕定住的画面。
/// 色彩：这里保持显示器自己的色彩空间，原样贴回屏幕不做任何换算，所以定住的瞬间看不出变化；
/// 裁出来的结果统一转成 sRGB（模型一般不看色彩描述文件，直接给 P3 数值会发灰）。
struct FrozenFrame: @unchecked Sendable {
    let image: CGImage
    /// 直接给图层用的内容：真实截屏是 IOSurface，不复制；演示用 CGImage
    let layerContents: Any
    var size: PixelSize { .init(width: image.width, height: image.height) }

    init(image: CGImage) {
        self.image = image
        layerContents = image
    }

    /// 包住 SCK 给的像素缓冲，不复制
    init?(pixelBuffer: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
              let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue(),
              CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return nil }
        let w = CVPixelBufferGetWidth(pixelBuffer), h = CVPixelBufferGetHeight(pixelBuffer)
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
            return nil
        }
        // 从这里开始由 provider 负责解锁和释放
        guard let provider = CGDataProvider(
            dataInfo: Unmanaged.passRetained(pixelBuffer).toOpaque(), data: base, size: stride * h,
            releaseData: { info, _, _ in
                let px = Unmanaged<CVPixelBuffer>.fromOpaque(info!).takeRetainedValue()
                CVPixelBufferUnlockBaseAddress(px, .readOnly)
            }
        ) else {
            CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
            return nil
        }
        let space = CVImageBufferGetColorSpace(pixelBuffer)?.takeUnretainedValue()
            ?? CGColorSpace(name: CGColorSpace.displayP3)!
        guard let image = CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .relativeColorimetric
        ) else { return nil }
        self.image = image
        layerContents = surface
    }

    /// 裁出选区并转成 sRGB。复制成独立的小图，不拖着整屏画面不放
    func crop(_ r: PixelRect) -> CGImage? {
        guard let r = r.intersection(size.bounds), let part = image.cropping(to: r.cgRect), let ctx = CGContext(
            data: nil, width: r.width, height: r.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        return ctx.makeImage()
    }

    /// 只用「和上一行比」这一种过滤：整屏 3456×2234 从约 200ms 降到约 100ms，界面截图的体积还更小
    static func png(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let up = 0x10 // PNG_FILTER_UP
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGCompressionFilter: up]] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
