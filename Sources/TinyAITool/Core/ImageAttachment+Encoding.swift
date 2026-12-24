import AppKit
import ImageIO
import UniformTypeIdentifiers

extension ImageAttachment {
    /// 任意图片数据 → 适合发给模型的附件：最长边 2048，截图类保持 PNG，照片过大时转 JPEG。
    init?(imageData: Data, source: String?, maxEdge: Int = 2048) {
        guard let src = CGImageSourceCreateWithData(imageData as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0
        else { return nil }

        let type = CGImageSourceGetType(src).flatMap { UTType($0 as String) }
        let passthrough = (type == .png || type == .jpeg) && max(w, h) <= maxEdge && imageData.count < 4_000_000
            && (props[kCGImagePropertyOrientation] as? Int ?? 1) == 1
        if passthrough {
            self.init(data: imageData, mimeType: type == .jpeg ? "image/jpeg" : "image/png",
                      pixelWidth: w, pixelHeight: h, source: source)
            return
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxEdge, max(w, h))
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        self.init(cgImage: cg, source: source)
    }

    init?(cgImage: CGImage, source: String?, maxEdge: Int = 2048) {
        var image = cgImage
        if max(cgImage.width, cgImage.height) > maxEdge {
            let k = Double(maxEdge) / Double(max(cgImage.width, cgImage.height))
            let w = max(1, Int(Double(cgImage.width) * k)), h = max(1, Int(Double(cgImage.height) * k))
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let scaled = ctx.makeImage() else { return nil }
            image = scaled
        }
        guard var data = Self.encode(image, as: .png) else { return nil }
        var mime = "image/png"
        if data.count > 3_000_000, let jpeg = Self.encode(image, as: .jpeg, quality: 0.88) {
            data = jpeg
            mime = "image/jpeg"
        }
        self.init(data: data, mimeType: mime, pixelWidth: image.width, pixelHeight: image.height, source: source)
    }

    static func encode(_ image: CGImage, as type: UTType, quality: Double = 1) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
