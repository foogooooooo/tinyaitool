import CoreGraphics
import Foundation

// 截图用到的全部几何，纯函数。
//
// 三套坐标：
// - Cocoa 全局：左下原点、y 向上，单位 pt。窗口、鼠标、返回给调用方的 screenRect 用它
// - CG 全局：主屏左上原点、y 向下，单位 pt。系统窗口列表用它
// - 屏幕像素：某一块屏幕定住的画面，左上原点、整数。选区只存这一种，所以永远对齐物理像素

struct PixelPoint: Equatable, Hashable, Sendable {
    var x: Int
    var y: Int

    static func + (a: PixelPoint, b: PixelPoint) -> PixelPoint { .init(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: PixelPoint, b: PixelPoint) -> PixelPoint { .init(x: a.x - b.x, y: a.y - b.y) }
}

struct PixelSize: Equatable, Hashable, Sendable {
    var width: Int
    var height: Int

    func clamp(_ p: PixelPoint) -> PixelPoint {
        .init(x: min(max(p.x, 0), max(width - 1, 0)), y: min(max(p.y, 0), max(height - 1, 0)))
    }

    var bounds: PixelRect { .init(x: 0, y: 0, width: width, height: height) }
}

struct PixelRect: Equatable, Hashable, Sendable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    var maxX: Int { x + width }
    var maxY: Int { y + height }
    var size: PixelSize { .init(width: width, height: height) }
    var isEmpty: Bool { width <= 0 || height <= 0 }
    var center: PixelPoint { .init(x: x + width / 2, y: y + height / 2) }
    var cgRect: CGRect { .init(x: x, y: y, width: width, height: height) }

    func contains(_ p: PixelPoint) -> Bool { p.x >= x && p.x < maxX && p.y >= y && p.y < maxY }

    func intersection(_ o: PixelRect) -> PixelRect? {
        let l = max(x, o.x), t = max(y, o.y), r = min(maxX, o.maxX), b = min(maxY, o.maxY)
        return r > l && b > t ? .init(x: l, y: t, width: r - l, height: b - t) : nil
    }

    func offset(by d: PixelPoint) -> PixelRect { .init(x: x + d.x, y: y + d.y, width: width, height: height) }
}

// MARK: - 坐标系换算

/// 一块屏幕：Cocoa 全局位置 + 缩放比例 + 像素尺寸
struct ScreenSpace: Equatable, Sendable {
    var frame: CGRect
    var scale: CGFloat
    var size: PixelSize

    init(frame: CGRect, scale: CGFloat) {
        self.frame = frame
        self.scale = scale
        size = .init(width: Int((frame.width * scale).rounded()), height: Int((frame.height * scale).rounded()))
    }

    /// 鼠标尖端落在哪个像素上；屏幕外的点夹到边上
    func pixel(at cocoa: CGPoint) -> PixelPoint {
        size.clamp(.init(x: Int(((cocoa.x - frame.minX) * scale).rounded(.down)),
                         y: Int(((frame.maxY - cocoa.y) * scale).rounded(.down))))
    }

    /// 像素中心的 Cocoa 全局坐标
    func cocoaPoint(centerOf p: PixelPoint) -> CGPoint {
        .init(x: frame.minX + (CGFloat(p.x) + 0.5) / scale, y: frame.maxY - (CGFloat(p.y) + 0.5) / scale)
    }

    /// 窗口位置 → 本屏像素，四舍五入到像素并裁到屏幕内；不在本屏则 nil
    func pixelRect(fromCocoa r: CGRect) -> PixelRect? {
        let l = Int(((r.minX - frame.minX) * scale).rounded()), t = Int(((frame.maxY - r.maxY) * scale).rounded())
        let right = Int(((r.maxX - frame.minX) * scale).rounded()), b = Int(((frame.maxY - r.minY) * scale).rounded())
        return PixelRect(x: l, y: t, width: right - l, height: b - t).intersection(size.bounds)
    }

    /// 像素 → 本屏视图坐标（左下原点，pt）
    func localRect(_ r: PixelRect) -> CGRect {
        .init(x: CGFloat(r.x) / scale, y: frame.height - CGFloat(r.maxY) / scale,
              width: CGFloat(r.width) / scale, height: CGFloat(r.height) / scale)
    }

    func localPoint(centerOf p: PixelPoint) -> CGPoint {
        .init(x: (CGFloat(p.x) + 0.5) / scale, y: frame.height - (CGFloat(p.y) + 0.5) / scale)
    }

    func cocoaRect(_ r: PixelRect) -> CGRect { localRect(r).offsetBy(dx: frame.minX, dy: frame.minY) }

    /// CG 全局 → Cocoa 全局。`primaryHeight` 是主屏（原点在 0,0 的那块）高度
    static func cocoaRect(fromCG r: CGRect, primaryHeight: CGFloat) -> CGRect {
        .init(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    static func cgPoint(fromCocoa p: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        .init(x: p.x, y: primaryHeight - p.y)
    }

    /// 点所在的屏幕；落在屏幕之间的缝里时取最近的一块
    static func index(containing p: CGPoint, in spaces: [ScreenSpace]) -> Int? {
        // 鼠标坐标的上沿是闭区间（最顶上一行 y == maxY），和 CGRect.contains 相反
        if let i = spaces.firstIndex(where: {
            p.x >= $0.frame.minX && p.x < $0.frame.maxX && p.y > $0.frame.minY && p.y <= $0.frame.maxY
        }) { return i }
        func distance(_ r: CGRect) -> CGFloat {
            hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
        }
        return spaces.indices.min { distance(spaces[$0].frame) < distance(spaces[$1].frame) }
    }
}

// MARK: - 选区

enum SelectionMath {
    /// 起点像素和当前像素都算在内：放大镜中心格就是选区角上的那个像素，正着拖、反着拖结果一样
    static func rect(anchor: PixelPoint, head: PixelPoint, square: Bool, in size: PixelSize) -> PixelRect {
        let a = size.clamp(anchor)
        var w = abs(head.x - anchor.x) + 1, h = abs(head.y - anchor.y) + 1
        let goesRight = head.x >= anchor.x, goesDown = head.y >= anchor.y
        let roomX = goesRight ? size.width - a.x : a.x + 1
        let roomY = goesDown ? size.height - a.y : a.y + 1
        if square {
            // 取长边；碰到屏幕边时整个正方形一起停住，不会变成长方形
            let side = min(max(w, h), roomX, roomY)
            w = side
            h = side
        } else {
            w = min(w, roomX)
            h = min(h, roomY)
        }
        return .init(x: goesRight ? a.x : a.x - w + 1, y: goesDown ? a.y : a.y - h + 1, width: w, height: h)
    }

    /// 平移量夹到不出屏幕
    static func clampedOffset(_ d: PixelPoint, for r: PixelRect, in size: PixelSize) -> PixelPoint {
        .init(x: min(max(d.x, -r.x), max(size.width - r.maxX, -r.x)),
              y: min(max(d.y, -r.y), max(size.height - r.maxY, -r.y)))
    }

    static let clickSlop: CGFloat = 4
    static let minimumSide: CGFloat = 8

    static func exceedsClick(from a: PixelPoint, to b: PixelPoint, scale: CGFloat) -> Bool {
        hypot(CGFloat(b.x - a.x), CGFloat(b.y - a.y)) > clickSlop * scale
    }

    /// 任一边小于 8pt 视为误触
    static func isMisfire(_ r: PixelRect, scale: CGFloat) -> Bool {
        CGFloat(min(r.width, r.height)) < minimumSide * scale
    }
}

// MARK: - 放大镜

/// 放大镜在光标的哪一侧
struct LoupeSide: Equatable, Sendable {
    var right = true
    var below = true
}

enum LoupeMath {
    /// 一边看得到多少个像素（奇数，正中是光标所在像素）
    static let cells = 15

    /// 放在哪一侧：优先 `preferred`，放不下就换边。
    /// 换过去之后要多让出 `slack` 才换回来，光标在临界处来回抖时不会跳。
    static func side(pointer: CGPoint, bounds: CGSize, block: CGSize, gap: CGFloat,
                     preferred: LoupeSide, current: LoupeSide?, slack: CGFloat = 16) -> LoupeSide {
        func pick(want: Bool, now: Bool?, roomPositive: CGFloat, roomNegative: CGFloat, need: CGFloat) -> Bool {
            let roomWanted = want ? roomPositive : roomNegative
            let roomOther = want ? roomNegative : roomPositive
            let extra = now == !want ? slack : 0
            if roomWanted >= need + extra { return want }
            // 两边都放不下时选宽敞的一侧
            if roomOther < need { return roomPositive >= roomNegative }
            return !want
        }
        return .init(
            right: pick(want: preferred.right, now: current?.right,
                        roomPositive: bounds.width - pointer.x, roomNegative: pointer.x, need: gap + block.width),
            // 视图坐标 y 向上：下方的空间就是 pointer.y
            below: pick(want: preferred.below, now: current?.below,
                        roomPositive: pointer.y, roomNegative: bounds.height - pointer.y, need: gap + block.height)
        )
    }

    /// 拖动时放大镜待在选区外侧；位移太小看不出方向时保持原样
    static func preferredSide(anchor: PixelPoint, head: PixelPoint, scale: CGFloat, current: LoupeSide) -> LoupeSide {
        let dx = CGFloat(head.x - anchor.x) / scale, dy = CGFloat(head.y - anchor.y) / scale
        return .init(right: abs(dx) < 14 ? current.right : dx > 0, below: abs(dy) < 14 ? current.below : dy > 0)
    }

    /// 从光标到放大镜整块中心的位移（y 向上）
    static func offset(for side: LoupeSide, block: CGSize, gap: CGFloat) -> CGPoint {
        .init(x: (side.right ? 1 : -1) * (gap + block.width / 2), y: (side.below ? -1 : 1) * (gap + block.height / 2))
    }

    /// 放大镜取样区。靠近屏幕边时 `sample` 会被裁掉一部分，`frame` 是它在镜片里的位置（左上原点，单位：格）
    static func sample(around p: PixelPoint, in size: PixelSize) -> (sample: PixelRect, frame: PixelRect) {
        let r = cells / 2
        let want = PixelRect(x: p.x - r, y: p.y - r, width: cells, height: cells)
        let got = want.intersection(size.bounds) ?? .init(x: p.x, y: p.y, width: 1, height: 1)
        return (got, got.offset(by: .init(x: -want.x, y: -want.y)))
    }
}

/// 图层 contentsRect：归一化、左下原点
func unitContentsRect(_ r: PixelRect, in size: PixelSize) -> CGRect {
    .init(x: CGFloat(r.x) / CGFloat(size.width), y: CGFloat(size.height - r.maxY) / CGFloat(size.height),
          width: CGFloat(r.width) / CGFloat(size.width), height: CGFloat(r.height) / CGFloat(size.height))
}

// MARK: - 窗口

/// 抓图那一刻屏幕上的一个窗口
struct WindowInfo: Equatable, Sendable {
    var id: CGWindowID
    var pid: pid_t
    var app: String?
    var layer: Int
    var alpha: CGFloat
    /// Cocoa 全局坐标
    var frame: CGRect
    var isShareable = true
}

enum WindowPicking {
    static let minimumSide: CGFloat = 40

    /// 留下能点选的窗口，保持从前到后的顺序
    static func selectable(_ windows: [WindowInfo], screens: [CGRect], ownPID: pid_t) -> [WindowInfo] {
        windows.filter { w in
            guard w.pid != ownPID, w.isShareable, w.alpha > 0.05, w.layer >= 0,
                  w.frame.width >= minimumSide, w.frame.height >= minimumSide else { return false }
            // 程序坞、通知中心这类：高层级、铺满全屏、大部分透明的壳子，不是用户眼里的窗口
            if w.layer > 0, screens.contains(where: { s in
                let i = s.intersection(w.frame)
                return !i.isNull && i.width * i.height >= s.width * s.height * 0.9
            }) { return false }
            return screens.contains { $0.intersects(w.frame) }
        }
    }

    /// 光标下最上面的窗口
    static func topmost(at p: PixelPoint, in rects: [PixelRect?]) -> Int? {
        rects.firstIndex { $0?.contains(p) ?? false }
    }

    /// 由窗口左上角的透明度求圆角半径（pt）。`alpha` 是左上角一小块，行优先，边长 `side` 像素。
    /// 沿对角线找到半透明的位置：半径为 r 的圆角，对角线上空出 r × (1 − 1/√2)。
    static func cornerRadius(alpha: [UInt8], side: Int, scale: CGFloat) -> CGFloat? {
        guard side > 1, alpha.count >= side * side else { return nil }
        let diagonal = (0..<side).map { CGFloat(alpha[$0 * side + $0]) / 255 }
        guard let i = diagonal.firstIndex(where: { $0 >= 0.5 }) else { return nil }
        var edge = CGFloat(i) + 0.5
        if i == 0 {
            // 第一个像素就不透明：直角
            if diagonal[0] > 0.9 { return 0 }
        } else {
            let a = diagonal[i - 1], b = diagonal[i]
            edge = CGFloat(i) - 0.5 + (0.5 - a) / max(b - a, 0.001)
        }
        return edge / (1 - 1 / 2.squareRoot()) / scale
    }
}
