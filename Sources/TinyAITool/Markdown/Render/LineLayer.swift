import AppKit
import CoreText

/// 一行文字一个图层。流式追加时没变的行不会重画；正在淡入的行每帧重画自己这一小条。
final class LineLayer: QuietLayer {
    static let padX: CGFloat = 8
    static let padY: CGFloat = 3
    /// 一行最多这么宽，超长代码行切成几张
    static let tile: CGFloat = 1600
    /// 淡入时从下方 1.5pt 升上来
    static let rise: CGFloat = 1.5

    private(set) var line: TextLine?
    private var tileX: CGFloat = 0
    /// 行首的小数位置（居中、右对齐的单元格才有）
    private var fraction: CGFloat = 0
    private var context: RenderContext?
    /// 整段共用一份。换了一份时，只有这一行里真有字在淡入才重画
    private var reveal: UnitReveal?
    var hoveredLink = -1 {
        didSet { if hoveredLink != oldValue { setNeedsDisplay() } }
    }

    static func tiles(for line: TextLine) -> Int { max(1, Int((line.width / tile).rounded(.up))) }

    @MainActor
    func show(_ line: TextLine, tile k: Int, origin: CGPoint, reveal: UnitReveal?, context: RenderContext) {
        let x = CGFloat(k) * Self.tile
        let w = min(Self.tile, max(line.width, 1) - x)
        // 图层落在整数点上，字才不会发虚；剩下的小数在里面补
        let left = (origin.x + line.frame.minX + x).rounded(.down)
        let f = CGRect(x: left - Self.padX, y: origin.y + line.frame.minY - Self.padY,
                       width: (w + 1).rounded(.up) + Self.padX * 2, height: line.frame.height + Self.padY * 2)
        let part = origin.x + line.frame.minX + x - left
        let changed = line !== self.line || tileX != x || abs(part - fraction) > 0.01 || contentsScale != context.scale || bounds.size != f.size
        self.context = context
        if frame != f {
            if context.glidesColumns, self.line != nil { glide(from: frame, to: f) }
            frame = f
        }
        self.line = line
        self.reveal = reveal
        guard changed || isUnfinished || isRevealing else { return }
        tileX = x
        fraction = part
        contentsScale = context.scale
        setNeedsDisplay()
    }

    /// 上次画的时候还有字没显示完，下一帧要接着画
    private(set) var isUnfinished = false

    @MainActor
    private var isRevealing: Bool {
        guard let line, let reveal, let context else { return false }
        return reveal.isActive(line.start, max(line.end, line.start + 1), context.now)
    }

    override func draw(in ctx: CGContext) {
        MainActor.assumeIsolated { paint(ctx) }
    }

    @MainActor
    private func paint(_ ctx: CGContext) {
        guard let line, let context else { return }
        if contentsAreFlipped() { // 统一成 y 向上
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.textMatrix = .identity
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        let x0 = Self.padX + fraction - tileX
        let y0 = bounds.height - Self.padY - line.baseline
        let palette = context.palette, now = context.now
        let reveal = isRevealing ? self.reveal : nil
        isUnfinished = reveal != nil

        paintCode(ctx, line, x0, y0, palette, reveal, now)
        for r in line.runs {
            let left = x0 + r.x
            if left > bounds.width || left + r.width < 0 { continue }
            ctx.setFillColor(palette[r.role])
            if let math = r.math {
                let p = reveal?.progress(r.start, now) ?? 1
                guard p > 0 else { continue }
                ctx.saveGState()
                ctx.setAlpha(p)
                ctx.setStrokeColor(palette[r.role])
                math.draw(in: ctx, at: CGPoint(x: left, y: y0 - Self.rise * (1 - p)), scale: math.shrink)
                ctx.restoreGState()
                continue
            }
            let shown = glyphs(ctx, r, base: line.base, at: CGPoint(x: x0, y: y0), reveal, now)
            guard shown > 0 else { continue }
            let hovered = r.link >= 0 && r.link == hoveredLink
            if hovered || r.style.contains(.underline) {
                ctx.fill(CGRect(x: left, y: y0 - 3, width: r.width * shown - r.kern, height: 1))
            }
            if r.style.contains(.strike) {
                ctx.setFillColor(palette[.secondary])
                ctx.fill(CGRect(x: left, y: (y0 + context.style.textSize * 0.28).rounded(), width: r.width * shown - r.kern, height: 1))
            }
        }
    }

    /// 画一个 run，返回已经显示的宽度比例（下划线、删除线跟着字往前长）
    @MainActor
    private func glyphs(_ ctx: CGContext, _ r: TextLine.Run, base: Int, at p: CGPoint, _ reveal: UnitReveal?, _ now: Double) -> CGFloat {
        guard let reveal, reveal.isActive(r.start, r.end, now) else {
            draw(r.run, ctx, p, 0, 0)
            return 1
        }
        var indices = [CFIndex](repeating: 0, count: r.count)
        CTRunGetStringIndices(r.run, CFRange(location: 0, length: 0), &indices)
        var solid = 0
        var shown: CGFloat = 0
        for g in 0..<r.count {
            let a = reveal.progress(base + indices[g], now)
            shown += a
            if a >= 1, g == solid { solid += 1; continue }
            guard a > 0 else { continue }
            ctx.saveGState()
            ctx.setAlpha(a)
            draw(r.run, ctx, CGPoint(x: p.x, y: p.y - Self.rise * (1 - a)), g, 1)
            ctx.restoreGState()
        }
        if solid > 0 { draw(r.run, ctx, p, 0, solid) }
        return shown / CGFloat(r.count)
    }

    /// 倾斜的中文靠文字矩阵，CTRunDraw 不会自己设
    private func draw(_ run: CTRun, _ ctx: CGContext, _ p: CGPoint, _ from: Int, _ count: Int) {
        ctx.textMatrix = CTRunGetTextMatrix(run)
        ctx.textPosition = p
        CTRunDraw(run, ctx, CFRange(location: from, length: count))
    }

    /// 行内代码的浅底。同一段代码里中英文是几个 run，底色连成一块。
    @MainActor
    private func paintCode(_ ctx: CGContext, _ line: TextLine, _ x0: CGFloat, _ y0: CGFloat, _ palette: ResolvedPalette, _ reveal: UnitReveal?, _ now: Double) {
        var k = 0
        let runs = line.runs
        while k < runs.count {
            guard runs[k].style.contains(.code) else { k += 1; continue }
            var e = k
            while e + 1 < runs.count, runs[e + 1].style.contains(.code) { e += 1 }
            let a = x0 + runs[k].x - TextLayout.codePadding
            var b = x0 + runs[e].x + runs[e].width - runs[e].kern
            var alpha: CGFloat = 1
            if let reveal {
                alpha = reveal.progress(runs[k].start, now)
                var width: CGFloat = 0
                for r in runs[k...e] {
                    let n = max(1, r.end - r.start)
                    for i in r.start..<r.end { width += r.width / CGFloat(n) * reveal.progress(i, now) }
                }
                b = min(b, x0 + runs[k].x + width)
            }
            if alpha > 0 {
                let size = CTFontGetSize((CTRunGetAttributes(runs[k].run) as NSDictionary)[kCTFontAttributeName] as! CTFont)
                let h = (size * 1.2 + 3).rounded()
                let bottom = (y0 - size * 0.25 - 1.5).rounded()
                let rect = CGRect(x: a, y: bottom, width: b - a + TextLayout.codePadding, height: h)
                ctx.saveGState()
                ctx.setAlpha(alpha)
                ctx.setFillColor(palette.slot)
                let radius = min(5, rect.width / 2, rect.height / 2)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.fillPath()
                ctx.restoreGState()
            }
            k = e + 1
        }
    }
}
