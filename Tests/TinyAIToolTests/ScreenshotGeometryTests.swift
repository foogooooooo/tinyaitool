import CoreGraphics
import Foundation
import Testing
@testable import TinyAITool

@Suite struct ScreenshotCoordinateTests {
    /// 主屏 Retina；副屏 1x 在左边偏下（负坐标）；第三块 Retina 在正上方
    let main = ScreenSpace(frame: .init(x: 0, y: 0, width: 1728, height: 1117), scale: 2)
    let left = ScreenSpace(frame: .init(x: -1920, y: -200, width: 1920, height: 1080), scale: 1)
    let above = ScreenSpace(frame: .init(x: 100, y: 1117, width: 1512, height: 982), scale: 2)

    @Test func pixelSizeFollowsScale() {
        #expect(main.size == .init(width: 3456, height: 2234))
        #expect(left.size == .init(width: 1920, height: 1080))
    }

    @Test func pointerMapsToPixelUnderItsTip() {
        // 左上角：Cocoa 的 y 在最顶上等于 maxY
        #expect(main.pixel(at: .init(x: 0, y: 1117)) == .init(x: 0, y: 0))
        #expect(main.pixel(at: .init(x: 0.5, y: 1116.5)) == .init(x: 1, y: 1))
        #expect(main.pixel(at: .init(x: 10.25, y: 1100)) == .init(x: 20, y: 34))
        // 负坐标屏
        #expect(left.pixel(at: .init(x: -1920, y: 880)) == .init(x: 0, y: 0))
        #expect(left.pixel(at: .init(x: -1, y: -199)) == .init(x: 1919, y: 1079))
        // 屏幕外夹到边上
        #expect(main.pixel(at: .init(x: 5000, y: -50)) == .init(x: 3455, y: 2233))
        #expect(left.pixel(at: .init(x: -9999, y: 9999)) == .init(x: 0, y: 0))
    }

    @Test(arguments: [0, 1, 2]) func pixelCenterRoundTrips(_ which: Int) {
        let s = [main, left, above][which]
        for p in [PixelPoint(x: 0, y: 0), .init(x: 7, y: 13), .init(x: s.size.width - 1, y: s.size.height - 1)] {
            #expect(s.pixel(at: s.cocoaPoint(centerOf: p)) == p)
        }
    }

    @Test(arguments: [0, 1, 2]) func rectRoundTrips(_ which: Int) {
        let s = [main, left, above][which]
        let r = PixelRect(x: 31, y: 47, width: 300, height: 201)
        #expect(s.pixelRect(fromCocoa: s.cocoaRect(r)) == r)
        #expect(s.cocoaRect(s.size.bounds) == s.frame)
    }

    @Test func cocoaRectOnNegativeScreen() {
        #expect(left.cocoaRect(.init(x: 10, y: 20, width: 100, height: 50)) == .init(x: -1910, y: 810, width: 100, height: 50))
    }

    @Test func windowListCoordinatesFlipAroundPrimaryScreen() {
        // CG：主屏左上原点。菜单栏下方的窗口
        #expect(ScreenSpace.cocoaRect(fromCG: .init(x: 0, y: 33, width: 1728, height: 994), primaryHeight: 1117)
            == .init(x: 0, y: 90, width: 1728, height: 994))
        // 在主屏上方那块屏幕里，CG 的 y 是负的
        let r = ScreenSpace.cocoaRect(fromCG: .init(x: 200, y: -900, width: 400, height: 300), primaryHeight: 1117)
        #expect(r == .init(x: 200, y: 1717, width: 400, height: 300))
        #expect(above.frame.contains(r))
        #expect(ScreenSpace.cgPoint(fromCocoa: .init(x: 5, y: 1117), primaryHeight: 1117) == .init(x: 5, y: 0))
    }

    @Test func windowPartlyOffScreenIsClipped() {
        // 横跨左屏和主屏
        let w = CGRect(x: -100, y: 100, width: 300, height: 200)
        #expect(main.pixelRect(fromCocoa: w) == .init(x: 0, y: 1634, width: 400, height: 400))
        #expect(left.pixelRect(fromCocoa: w) == .init(x: 1820, y: 580, width: 100, height: 200))
        #expect(above.pixelRect(fromCocoa: w) == nil)
    }

    @Test func picksScreenUnderPointer() {
        let all = [main, left, above]
        #expect(ScreenSpace.index(containing: .init(x: 800, y: 500), in: all) == 0)
        #expect(ScreenSpace.index(containing: .init(x: -1, y: 0), in: all) == 1)
        // y == 1117 是主屏最顶上一行，不是上面那块屏的最底下
        #expect(ScreenSpace.index(containing: .init(x: 800, y: 1117), in: all) == 0)
        #expect(ScreenSpace.index(containing: .init(x: 800, y: 1117.5), in: all) == 2)
        // 不在任何屏幕里：取最近的
        #expect(ScreenSpace.index(containing: .init(x: -500, y: 2000), in: all) == 2)
        #expect(ScreenSpace.index(containing: .zero, in: []) == nil)
    }
}

@Suite struct SelectionMathTests {
    let size = PixelSize(width: 1000, height: 600)

    @Test func bothEndsAreIncludedWhicheverWayYouDrag() {
        let a = PixelPoint(x: 100, y: 50), b = PixelPoint(x: 299, y: 149)
        let r = PixelRect(x: 100, y: 50, width: 200, height: 100)
        #expect(SelectionMath.rect(anchor: a, head: b, square: false, in: size) == r)
        #expect(SelectionMath.rect(anchor: b, head: a, square: false, in: size) == r)
        #expect(SelectionMath.rect(anchor: .init(x: 299, y: 50), head: .init(x: 100, y: 149), square: false, in: size) == r)
    }

    @Test func fullScreenIsReachable() {
        #expect(SelectionMath.rect(anchor: .init(x: 0, y: 0), head: .init(x: 999, y: 599), square: false, in: size) == size.bounds)
    }

    @Test func squareUsesLongerSideAndKeepsAnchorCorner() {
        let r = SelectionMath.rect(anchor: .init(x: 500, y: 300), head: .init(x: 400, y: 290), square: true, in: size)
        #expect(r == .init(x: 400, y: 200, width: 101, height: 101))
        #expect(r.maxX == 501 && r.maxY == 301)
    }

    @Test func squareStopsAsAWholeAtScreenEdge() {
        // 往右下拖很远，但下面只剩 100 像素
        let r = SelectionMath.rect(anchor: .init(x: 200, y: 500), head: .init(x: 900, y: 510), square: true, in: size)
        #expect(r == .init(x: 200, y: 500, width: 100, height: 100))
        let up = SelectionMath.rect(anchor: .init(x: 50, y: 500), head: .init(x: 0, y: 0), square: true, in: size)
        #expect(up == .init(x: 0, y: 450, width: 51, height: 51))
    }

    @Test func offsetIsClampedToScreen() {
        let r = PixelRect(x: 100, y: 100, width: 200, height: 100)
        #expect(SelectionMath.clampedOffset(.init(x: -500, y: 10), for: r, in: size) == .init(x: -100, y: 10))
        #expect(SelectionMath.clampedOffset(.init(x: 5000, y: 5000), for: r, in: size) == .init(x: 700, y: 400))
        // 选区和屏幕一样大：哪儿也去不了
        #expect(SelectionMath.clampedOffset(.init(x: 9, y: -9), for: size.bounds, in: size) == .init(x: 0, y: 0))
    }

    @Test func thresholdsAreInPoints() {
        let a = PixelPoint(x: 0, y: 0)
        #expect(!SelectionMath.exceedsClick(from: a, to: .init(x: 8, y: 0), scale: 2))
        #expect(SelectionMath.exceedsClick(from: a, to: .init(x: 9, y: 0), scale: 2))
        #expect(!SelectionMath.exceedsClick(from: a, to: .init(x: 4, y: 0), scale: 1))
        #expect(SelectionMath.exceedsClick(from: a, to: .init(x: 5, y: 0), scale: 1))
        #expect(SelectionMath.isMisfire(.init(x: 0, y: 0, width: 300, height: 15), scale: 2))
        #expect(!SelectionMath.isMisfire(.init(x: 0, y: 0, width: 16, height: 16), scale: 2))
        #expect(!SelectionMath.isMisfire(.init(x: 0, y: 0, width: 8, height: 8), scale: 1))
    }
}

@Suite struct LoupeMathTests {
    let bounds = CGSize(width: 1000, height: 600)
    let block = CGSize(width: 120, height: 152)

    private func side(_ x: CGFloat, _ y: CGFloat, _ preferred: LoupeSide = .init(), _ current: LoupeSide? = nil) -> LoupeSide {
        LoupeMath.side(pointer: .init(x: x, y: y), bounds: bounds, block: block, gap: 20, preferred: preferred, current: current)
    }

    @Test func flipsNearEachEdge() {
        #expect(side(500, 300) == .init(right: true, below: true))
        #expect(side(990, 300) == .init(right: false, below: true))
        #expect(side(500, 10) == .init(right: true, below: false))
        #expect(side(990, 10) == .init(right: false, below: false))
        // 倾向左上，但左上角放不下
        #expect(side(10, 590, .init(right: false, below: false)) == .init(right: true, below: true))
    }

    @Test func wholeBlockStaysOnScreenEverywhere() {
        for x in stride(from: 0.0, through: 1000, by: 7) {
            for y in stride(from: 0.0, through: 600, by: 7) {
                for p in [LoupeSide(), .init(right: false, below: false)] {
                    let s = side(x, y, p)
                    let o = LoupeMath.offset(for: s, block: block, gap: 20)
                    let r = CGRect(x: x + o.x - 60, y: y + o.y - 76, width: 120, height: 152)
                    #expect(CGRect(origin: .zero, size: bounds).contains(r))
                    #expect(!r.contains(CGPoint(x: x, y: y)))
                }
            }
        }
    }

    @Test func doesNotFlickerAtTheThreshold() {
        // 需要 140pt。刚好不够时换到左边
        let flipped = side(861, 300)
        #expect(!flipped.right)
        // 往回一点点：还待在左边；让出足够余量才换回来
        #expect(!side(855, 300, .init(), flipped).right)
        #expect(side(840, 300, .init(), flipped).right)
        // 本来就在右边的，在同一位置不动
        #expect(side(855, 300, .init(), .init()).right)
    }

    @Test func tinyScreenPicksRoomierSide() {
        let s = LoupeMath.side(pointer: .init(x: 150, y: 50), bounds: .init(width: 200, height: 200), block: block, gap: 20, preferred: .init(), current: nil)
        #expect(!s.right)
        #expect(!s.below)
    }

    @Test func staysOutsideTheSelection() {
        let a = PixelPoint(x: 500, y: 500), now = LoupeSide()
        #expect(LoupeMath.preferredSide(anchor: a, head: .init(x: 600, y: 700), scale: 2, current: now) == .init(right: true, below: true))
        #expect(LoupeMath.preferredSide(anchor: a, head: .init(x: 400, y: 300), scale: 2, current: now) == .init(right: false, below: false))
        // 位移太小不改主意
        #expect(LoupeMath.preferredSide(anchor: a, head: .init(x: 490, y: 700), scale: 2, current: now).right)
    }

    @Test func sampleIsCutAtScreenEdge() {
        let size = PixelSize(width: 100, height: 80)
        let mid = LoupeMath.sample(around: .init(x: 50, y: 40), in: size)
        #expect(mid.sample == .init(x: 43, y: 33, width: 15, height: 15))
        #expect(mid.frame == .init(x: 0, y: 0, width: 15, height: 15))
        let corner = LoupeMath.sample(around: .init(x: 0, y: 79), in: size)
        #expect(corner.sample == .init(x: 0, y: 72, width: 8, height: 8))
        // 光标所在像素始终在正中（第 7 格）
        #expect(corner.frame == .init(x: 7, y: 0, width: 8, height: 8))
    }

    @Test func contentsRectIsBottomUp() {
        let u = unitContentsRect(.init(x: 10, y: 0, width: 20, height: 40), in: .init(width: 100, height: 80))
        #expect(u == .init(x: 0.1, y: 0.5, width: 0.2, height: 0.5))
    }
}

@Suite struct WindowPickingTests {
    let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)

    private func window(_ id: CGWindowID, _ frame: CGRect, layer: Int = 0, alpha: CGFloat = 1, pid: pid_t = 9, shareable: Bool = true) -> WindowInfo {
        .init(id: id, pid: pid, app: "A", layer: layer, alpha: alpha, frame: frame, isShareable: shareable)
    }

    @Test func dropsThingsThatAreNotWindows() {
        let normal = CGRect(x: 100, y: 100, width: 600, height: 400)
        let list = [
            window(1, screen, layer: 20),                                             // 程序坞的全屏壳子
            window(2, .init(x: 0, y: 1084, width: 1728, height: 33), layer: 24),       // 菜单栏
            window(3, normal, pid: 1),                                                // 自己
            window(4, normal, alpha: 0),
            window(5, .init(x: 5, y: 5, width: 20, height: 20)),
            window(6, normal, layer: -2_147_483_603),                                 // 桌面
            window(7, normal, shareable: false),
            window(8, .init(x: 4000, y: 0, width: 500, height: 500)),                  // 不在任何屏幕上
            window(9, .init(x: 300, y: 500, width: 200, height: 300), layer: 101),     // 弹出菜单：要能截
            window(10, normal),
            window(11, screen)                                                        // 铺满全屏的普通窗口：要能截
        ]
        #expect(WindowPicking.selectable(list, screens: [screen], ownPID: 1).map(\.id) == [9, 10, 11])
    }

    @Test func topmostWinsAndGapsFallThrough() {
        let rects: [PixelRect?] = [nil, .init(x: 100, y: 100, width: 100, height: 100), .init(x: 0, y: 0, width: 300, height: 300)]
        #expect(WindowPicking.topmost(at: .init(x: 150, y: 150), in: rects) == 1)
        #expect(WindowPicking.topmost(at: .init(x: 200, y: 150), in: rects) == 2)
        #expect(WindowPicking.topmost(at: .init(x: 299, y: 299), in: rects) == 2)
        #expect(WindowPicking.topmost(at: .init(x: 300, y: 0), in: rects) == nil)
    }

    @Test(arguments: [0.0, 9, 16, 20, 26], [1.0, 2]) func measuresCornerRadius(_ radius: Double, _ scale: Double) throws {
        // 画一个圆角矩形的左上角，只留透明度
        let side = Int(36 * scale), r = radius * scale
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.addPath(CGPath(roundedRect: .init(x: 0, y: -200, width: 400, height: 200 + Double(side)), cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let alpha = (0..<side * side).map { p[$0 * 4 + 3] }
        let measured = try #require(WindowPicking.cornerRadius(alpha: alpha, side: side, scale: scale))
        #expect(abs(measured - radius) < 1.2)
    }

    @Test func fullyTransparentCornerGivesNothing() {
        #expect(WindowPicking.cornerRadius(alpha: [UInt8](repeating: 0, count: 100), side: 10, scale: 2) == nil)
        #expect(WindowPicking.cornerRadius(alpha: [], side: 10, scale: 2) == nil)
    }
}

@Suite struct SelectionMachineTests {
    let size = PixelSize(width: 2000, height: 1280)

    private func machine(at p: PixelPoint) -> SelectionMachine { .init(size: size, scale: 2, pointer: p) }

    @Test func smallMoveIsAClick() {
        var m = machine(at: .init(x: 500, y: 500))
        m.press()
        m.move(to: .init(x: 505, y: 505))
        #expect(m.phase == .pressed && m.selection == nil)
        #expect(m.release() == .click)
        #expect(m.phase == .hovering)
    }

    @Test func dragStartsFromPressPointNotFromThreshold() {
        var m = machine(at: .init(x: 500, y: 500))
        m.press()
        m.move(to: .init(x: 599, y: 549))
        #expect(m.release() == .selection(.init(x: 500, y: 500, width: 100, height: 50)))
    }

    @Test func comingBackAfterDragIsAMisfireNotAClick() {
        var m = machine(at: .init(x: 500, y: 500))
        m.press()
        m.move(to: .init(x: 600, y: 600))
        m.move(to: .init(x: 501, y: 501))
        #expect(m.phase == .dragging)
        #expect(m.release() == .misfire)
        #expect(m.phase == .hovering && m.selection == nil)
    }

    @Test func releaseWithoutPressIsIgnored() {
        // 界面出现时鼠标键本来就按着
        var m = machine(at: .init(x: 1, y: 1))
        #expect(m.release() == .ignored)
    }

    @Test func panMovesWholeSelection() throws {
        var m = machine(at: .init(x: 100, y: 100))
        m.press()
        m.move(to: .init(x: 299, y: 199))
        m.setPanning(true)
        m.move(to: .init(x: 399, y: 149))
        #expect(m.selection == .init(x: 200, y: 50, width: 200, height: 100))
        m.setPanning(false)
        // 松开空格后继续从光标处改大小
        m.move(to: .init(x: 409, y: 159))
        #expect(m.selection == .init(x: 200, y: 50, width: 210, height: 110))
    }

    @Test func panClampsAtEdgeAndDoesNotJumpAfterwards() {
        var m = machine(at: .init(x: 100, y: 100))
        m.press()
        m.move(to: .init(x: 299, y: 199))
        m.setPanning(true)
        // 往左上推过头：选区停在边上，光标多走了
        m.move(to: .init(x: 50, y: 20))
        #expect(m.selection == .init(x: 0, y: 0, width: 200, height: 100))
        // 往回走时，先把多走的补回来再动
        m.move(to: .init(x: 150, y: 90))
        #expect(m.selection == .init(x: 0, y: 0, width: 200, height: 100))
        m.setPanning(false)
        #expect(m.selection == .init(x: 0, y: 0, width: 200, height: 100))
        m.move(to: .init(x: 160, y: 100))
        #expect(m.selection == .init(x: 0, y: 0, width: 210, height: 110))
    }

    @Test func spaceOutsideADragDoesNothing() {
        var m = machine(at: .init(x: 100, y: 100))
        m.setPanning(true)
        #expect(!m.isPanning)
        m.press()
        m.setPanning(true)
        #expect(!m.isPanning)
    }

    @Test func squareIsReversible() {
        var m = machine(at: .init(x: 500, y: 500))
        m.press()
        m.move(to: .init(x: 699, y: 549))
        m.isSquare = true
        #expect(m.selection == .init(x: 500, y: 500, width: 200, height: 200))
        m.isSquare = false
        #expect(m.selection == .init(x: 500, y: 500, width: 200, height: 50))
    }

    @Test func nudgeMovesOnePixelAndStopsAtEdge() {
        var m = machine(at: .init(x: 1, y: 1))
        m.nudge(dx: -1, dy: 0)
        m.nudge(dx: -10, dy: -10)
        #expect(m.pointer == .init(x: 0, y: 0))
        m.nudge(dx: 10, dy: 1)
        #expect(m.pointer == .init(x: 10, y: 1))
    }
}
