import AppKit
import QuartzCore
import SwiftUI

/// 截图界面的尺寸、颜色、动效参数。遮罩压在任意画面上，所以颜色不随深浅主题变
enum ScreenshotStyle {
    static let dim: CGFloat = 0.35

    // 时长
    static let dimIn = 0.15
    static let fadeOut = 0.15
    static let flash = 0.08
    static let loupeIn = 0.12
    /// 高亮框进出
    static let highlightIn = 0.14
    static let highlightOut = 0.12
    static let hintSeconds = 1.8

    /// 与 Motion.slide 同参数
    static let slide = Spring(duration: 0.34, bounce: 0.18)
    /// 放大镜换边
    static let loupeFlip = Spring(duration: 0.26, bounce: 0.12)

    static let accent = NSColor(hex: 0x4C8DFF)
    static let highlightWidth: CGFloat = 2

    static let loupeDiameter: CGFloat = 120
    static let loupeGap: CGFloat = 20
    static let labelHeight: CGFloat = 24
    static let labelGap: CGFloat = 8
    /// 镜片 + 尺寸标签整块
    static let loupeBlock = CGSize(width: loupeDiameter, height: loupeDiameter + labelGap + labelHeight)
}

extension CALayer {
    /// 不带隐式动画地改图层
    static func still(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    /// 从眼下看到的透明度淡到目标值，随时可以打断反向。`start` 指定起点时不看当前值
    func fade(to value: Float, _ duration: Double, _ timing: CAMediaTimingFunctionName = .easeOut, from start: Float? = nil) {
        guard opacity != value || start != nil else { return }
        let from = start ?? presentation()?.opacity ?? opacity
        CALayer.still { opacity = value }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = value
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: timing)
        // 动画真正开始前的那一帧也保持起始值，否则会闪一下终态
        a.fillMode = .backwards
        add(a, forKey: "fade")
    }
}

/// 用 CG 画一张静态贴图，之后只移动不重画
func drawTexture(_ size: CGSize, scale: CGFloat, _ draw: (CGContext) -> Void) -> CGImage? {
    guard let ctx = CGContext(
        data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()),
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    ) else { return nil }
    ctx.scaleBy(x: scale, y: scale)
    draw(ctx)
    return ctx.makeImage()
}

/// 光标处的十字：中间留空，不挡住要对准的那个像素
@MainActor
enum CrosshairCursor {
    static let side: CGFloat = 33

    static func draw(_ ctx: CGContext) {
        let c = side / 2
        // 四条臂，1pt 白芯 + 深色描边，任何底色上都看得清
        let arms = [CGRect(x: c + 4, y: c - 0.5, width: 10, height: 1), CGRect(x: c - 14, y: c - 0.5, width: 10, height: 1),
                    CGRect(x: c - 0.5, y: c + 4, width: 1, height: 10), CGRect(x: c - 0.5, y: c - 14, width: 1, height: 10)]
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        arms.forEach { ctx.fill($0.insetBy(dx: -0.5, dy: -0.5)) }
        ctx.setFillColor(.white)
        ctx.fill(arms)
    }

    static func texture(scale: CGFloat) -> CGImage? { drawTexture(.init(width: side, height: side), scale: scale, draw) }

    /// 系统硬件光标：由窗口服务器直接画，零延迟
    static let system: NSCursor = {
        let image = NSImage(size: NSSize(width: side, height: side))
        for scale in [1.0, 2.0] {
            guard let cg = texture(scale: scale) else { continue }
            let rep = NSBitmapImageRep(cgImage: cg)
            rep.size = image.size
            image.addRepresentation(rep)
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: side / 2, y: side / 2))
    }()
}
