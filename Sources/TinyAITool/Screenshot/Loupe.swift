import AppKit
import QuartzCore

/// 放大镜。画面直接取自定住的那张图（最近邻放大，一格 = 一个屏幕像素），
/// 外圈、网格、中心格是一张画好的静态贴图；移动时只改图层位置和取样区，不重画。
@MainActor
final class Loupe {
    let root = CALayer()
    private static let cell = ScreenshotStyle.loupeDiameter / CGFloat(LoupeMath.cells)
    private static let margin: CGFloat = 32

    private let imageSize: PixelSize
    private let pixelScale: CGFloat
    private let lens = CALayer()
    private let picture = CALayer()
    /// 拖动时，镜片里选区外的部分同样压暗：能直接看清哪一格算在内
    private let shade = CALayer()
    private let lit = CALayer()
    /// 镜片里的选区边线；画面很暗时光靠明暗看不出边界
    private let litEdge = CALayer()
    private let chrome = CALayer()
    private let label = CALayer()
    private let text = CATextLayer()
    private var shownSize: PixelSize?

    init(frame source: FrozenFrame, scale: CGFloat) {
        imageSize = source.size
        pixelScale = scale
        let d = ScreenshotStyle.loupeDiameter
        let block = ScreenshotStyle.loupeBlock
        root.bounds = CGRect(origin: .zero, size: block)

        lens.frame = CGRect(x: 0, y: block.height - d, width: d, height: d)
        lens.cornerRadius = d / 2
        lens.masksToBounds = true
        // 屏幕外的部分
        lens.backgroundColor = NSColor(hex: 0x14171D).cgColor
        for l in [picture, lit] {
            l.contents = source.layerContents
            l.contentsGravity = .resize
            l.magnificationFilter = .nearest
            l.minificationFilter = .nearest
            l.isOpaque = true
        }
        shade.frame = lens.bounds
        shade.backgroundColor = NSColor.black.withAlphaComponent(ScreenshotStyle.dim).cgColor
        shade.isHidden = true
        lit.isHidden = true
        litEdge.isHidden = true
        litEdge.borderWidth = 1
        litEdge.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
        lens.sublayers = [picture, shade, lit, litEdge]

        chrome.frame = lens.frame.insetBy(dx: -Self.margin, dy: -Self.margin)
        chrome.contents = Self.chromeTexture(scale: scale)

        label.backgroundColor = NSColor(hex: 0x14171D, alpha: 0.94).cgColor
        label.cornerRadius = ScreenshotStyle.labelHeight / 2
        label.cornerCurve = .continuous
        label.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        label.borderWidth = 1 / scale
        text.contentsScale = scale
        text.alignmentMode = .center
        // 文字图层换字时默认会交叉淡化，拖动时数字会叠出重影
        text.actions = ["contents": NSNull()]
        label.addSublayer(text)
        root.sublayers = [chrome, lens, label]
        // 外圈压在镜片上面，投影在镜片外面，所以贴图放在最上层
        chrome.zPosition = 1
    }

    /// 把取样区移到某个像素。调用方负责关掉隐式动画
    func show(_ p: PixelPoint, selection: PixelRect?, size: PixelSize) {
        let (sample, at) = LoupeMath.sample(around: p, in: imageSize)
        picture.contentsRect = unitContentsRect(sample, in: imageSize)
        picture.frame = Self.cellRect(at)
        shade.isHidden = selection == nil
        litEdge.isHidden = selection == nil
        let toLens = PixelPoint(x: at.x - sample.x, y: at.y - sample.y)
        if let selection {
            // 离得远的边放到镜片外一格，自然看不见
            let near = PixelRect(x: sample.x - 1, y: sample.y - 1, width: sample.width + 2, height: sample.height + 2)
            if let r = selection.intersection(near) {
                litEdge.frame = Self.cellRect(r.offset(by: toLens)).insetBy(dx: -1, dy: -1)
            } else {
                litEdge.isHidden = true
            }
        }
        if let part = selection?.intersection(sample) {
            lit.isHidden = false
            lit.contentsRect = unitContentsRect(part, in: imageSize)
            lit.frame = Self.cellRect(part.offset(by: toLens))
        } else {
            lit.isHidden = true
        }
        if size != shownSize {
            shownSize = size
            setLabel("\(size.width) × \(size.height)")
        }
    }

    private static func cellRect(_ r: PixelRect) -> CGRect {
        CGRect(x: CGFloat(r.x) * cell, y: ScreenshotStyle.loupeDiameter - CGFloat(r.maxY) * cell,
               width: CGFloat(r.width) * cell, height: CGFloat(r.height) * cell)
    }

    private static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

    private func setLabel(_ s: String) {
        let string = NSAttributedString(string: s, attributes: [.font: Self.labelFont, .foregroundColor: NSColor.white])
        text.string = string
        let measured = string.size()
        // 宽度取偶数，位数不变时胶囊不动
        let w = (ceil(measured.width) + 22) / 2
        let width = ceil(w) * 2, height = ScreenshotStyle.labelHeight
        label.frame = CGRect(x: (root.bounds.width - width) / 2, y: 0, width: width, height: height)
        let line = ceil(measured.height)
        text.frame = CGRect(x: 0, y: ((height - line) / 2 * pixelScale).rounded() / pixelScale, width: width, height: line)
    }

    private static func chromeTexture(scale: CGFloat) -> CGImage? {
        let d = ScreenshotStyle.loupeDiameter, r = d / 2, px = 1 / scale
        let side = d + margin * 2
        return drawTexture(.init(width: side, height: side), scale: scale) { ctx in
            let c = CGPoint(x: side / 2, y: side / 2)
            func circle(_ radius: CGFloat) -> CGRect { .init(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2) }

            // 投影，只画在镜片外面
            ctx.saveGState()
            ctx.addRect(CGRect(x: 0, y: 0, width: side, height: side))
            ctx.addEllipse(in: circle(r))
            ctx.clip(using: .evenOdd)
            for (blur, dy, a) in [(20.0, -7.0, 0.36), (4.0, -1.0, 0.30)] {
                // CG 的投影按像素算，不受缩放影响
                ctx.setShadow(offset: .init(width: 0, height: dy * scale), blur: blur * scale,
                              color: NSColor.black.withAlphaComponent(a).cgColor)
                ctx.setFillColor(.black)
                ctx.fillEllipse(in: circle(r))
            }
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addEllipse(in: circle(r))
            ctx.clip()
            // 十字带：光标所在的行和列
            let mid = CGFloat(LoupeMath.cells / 2) * cell
            ctx.setFillColor(ScreenshotStyle.accent.withAlphaComponent(0.20).cgColor)
            ctx.fill([CGRect(x: margin, y: margin + mid, width: mid, height: cell),
                      CGRect(x: margin + mid + cell, y: margin + mid, width: mid, height: cell),
                      CGRect(x: margin + mid, y: margin, width: cell, height: mid),
                      CGRect(x: margin + mid, y: margin + mid + cell, width: cell, height: mid)])
            // 像素格：中灰，深色浅色画面上都看得见。中心格不画，露出纯色
            let center = CGRect(x: margin + mid, y: margin + mid, width: cell, height: cell)
            ctx.saveGState()
            ctx.addRect(CGRect(x: 0, y: 0, width: side, height: side))
            ctx.addRect(center)
            ctx.clip(using: .evenOdd)
            ctx.setFillColor(NSColor(white: 0.5, alpha: 0.30).cgColor)
            for i in 1..<LoupeMath.cells {
                let at = margin + CGFloat(i) * cell - px / 2
                let snapped = (at * scale).rounded(.down) / scale
                ctx.fill(CGRect(x: snapped, y: margin, width: px, height: d))
                ctx.fill(CGRect(x: margin, y: snapped, width: d, height: px))
            }
            ctx.restoreGState()
            // 边缘微暗，像镜片有厚度
            if let g = CGGradient(colorsSpace: nil, colors: [NSColor.black.withAlphaComponent(0).cgColor,
                                                             NSColor.black.withAlphaComponent(0.18).cgColor] as CFArray, locations: [0, 1]) {
                ctx.drawRadialGradient(g, startCenter: c, startRadius: r - 13, endCenter: c, endRadius: r, options: [])
            }
            // 中心格描边，画在格子外面，格子本身的颜色完整露出
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.6).cgColor)
            ctx.addRect(center.insetBy(dx: -1.5 - px, dy: -1.5 - px))
            ctx.addRect(center)
            ctx.fillPath(using: .evenOdd)
            ctx.setFillColor(.white)
            ctx.addRect(center.insetBy(dx: -1.5, dy: -1.5))
            ctx.addRect(center)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()

            // 外圈：左上亮、右下暗一点（光源固定左上）
            ctx.saveGState()
            ctx.addEllipse(in: circle(r + 0.75))
            ctx.addEllipse(in: circle(r - 2))
            ctx.clip(using: .evenOdd)
            if let g = CGGradient(colorsSpace: nil, colors: [NSColor.white.cgColor, NSColor(white: 0.78, alpha: 1).cgColor] as CFArray,
                                  locations: [0, 1]) {
                ctx.drawLinearGradient(g, start: .init(x: c.x - r * 0.7, y: c.y + r * 0.7), end: .init(x: c.x + r * 0.7, y: c.y - r * 0.7),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            ctx.restoreGState()
            ctx.setLineWidth(px)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.30).cgColor)
            ctx.strokeEllipse(in: circle(r + 0.75 + px / 2))
            ctx.strokeEllipse(in: circle(r - 2 - px / 2))
        }
    }
}
