import CoreGraphics
import Foundation
import Testing
@testable import TinyAITool

private let bar: CGFloat = 34
private let icon = ShellSimulation.Origin.menuBar(iconCenterX: 575, barBottom: bar)
private let rest = ShellSimulation.Rest(centerX: 575, top: 42, width: 460, height: 180)

@Suite struct ShellSimulationTests {
    /// 推进到停稳，返回每帧快照和用时
    @discardableResult
    private func run(_ sim: inout ShellSimulation, limit: Double = 3, _ each: (ShellSimulation.Snapshot, Double) -> Void = { _, _ in }) -> Double {
        var t = 0.0
        while !sim.isSettled, t < limit {
            sim.step(1 / 240)
            t += 1 / 240
            each(sim.snapshot, t)
        }
        return t
    }

    @Test func dropLandsExactlyOnRest() {
        var sim = ShellSimulation()
        sim.open(from: icon, to: rest)
        let t = run(&sim)
        #expect(sim.phase == .open)
        #expect(t < 1.4)
        let s = sim.snapshot
        #expect(abs(s.rect.minX - rest.rect.minX) < 0.1 && abs(s.rect.maxY - rest.rect.maxY) < 0.1)
        #expect(s.lip == nil && s.spread == 1)
        #expect(s.reveal(3) == 1)
    }

    @Test func overshootStaysWithinLimit() {
        var sim = ShellSimulation()
        sim.open(from: icon, to: rest)
        var widest = 0.0, tallest = 0.0
        run(&sim) { s, _ in
            widest = max(widest, s.rect.width)
            tallest = max(tallest, s.rect.height)
        }
        #expect(widest > 460 && widest <= 460 * 1.08)
        #expect(tallest > 180 && tallest <= 180 * 1.08)
    }

    /// 一开始就能看到东西冒出来，但从头到尾不盖住菜单栏
    @Test func seepsOutUnderTheMenuBar() {
        var sim = ShellSimulation()
        sim.open(from: icon, to: rest)
        var seen: Double?
        run(&sim) { s, t in
            #expect(s.barBottom == bar)
            if seen == nil, s.rect.maxY > bar + 4 { seen = t }
        }
        #expect((seen ?? 1) < 0.03)
    }

    /// 收起的最后一段缩到菜单栏后面：消失前下沿已经抚平，不是整块不见
    @Test func closingSlipsBehindTheMenuBar() {
        var sim = ShellSimulation()
        sim.open(from: icon, to: rest)
        run(&sim)
        sim.close()
        var last = sim.snapshot
        var t = 0.0
        while sim.isVisible, t < 2 {
            last = sim.snapshot
            sim.step(1 / 240)
            t += 1 / 240
        }
        #expect(!sim.isVisible && t < 0.7)
        #expect(last.rect.maxY < bar + 1.5)
        #expect((last.lip?.maxY ?? 0) < bar + 1)
    }

    @Test func widthArrivesBeforeHeight() {
        var sim = ShellSimulation()
        sim.open(from: icon, to: rest)
        var tw = 0.0, th = 0.0
        run(&sim) { s, t in
            if tw == 0, s.rect.width >= 460 * 0.95 { tw = t }
            if th == 0, s.rect.height >= 180 * 0.95 { th = t }
        }
        #expect(tw < th)
    }

    /// 动画途中反向：形状连续，不会跳
    @Test(arguments: [0.05, 0.12, 0.2, 0.35, 0.6]) func reversingNeverJumps(at moment: Double) {
        var sim = ShellSimulation()
        sim.open(from: icon, to: rest)
        var t = 0.0
        var last = sim.snapshot
        var flips = 0
        while t < 2.5 {
            if t >= moment, flips == 0 { sim.close(); flips = 1 }
            if t >= moment + 0.1, flips == 1 { sim.open(from: icon, to: rest); flips = 2 }
            sim.step(1 / 240)
            t += 1 / 240
            let s = sim.snapshot
            #expect(abs(s.rect.width - last.rect.width) < 32 && abs(s.rect.minY - last.rect.minY) < 8)
            #expect((0..<4).allSatisfy { abs(s.reveal($0) - last.reveal($0)) < 0.09 })
            last = s
        }
        #expect(sim.phase == .open && abs(last.rect.width - 460) < 0.5)
    }

    @Test func closeIsAbsorbedByMenuBar() {
        var sim = ShellSimulation()
        sim.open(from: icon, to: rest)
        run(&sim)
        sim.close()
        var sawLip = false
        let t = run(&sim) { s, _ in if s.lip != nil { sawLip = true } }
        #expect(sim.phase == .hidden && sawLip)
        #expect(t < 0.6)
    }

    /// 还没落地就点关，也要能收干净
    @Test func closeDuringDrop() {
        var sim = ShellSimulation()
        sim.open(from: icon, to: rest)
        sim.step(1 / 240)
        sim.close()
        #expect(run(&sim) < 0.8 && sim.phase == .hidden)
    }

    @Test func pointOriginFadesOut() {
        var sim = ShellSimulation()
        sim.open(from: .point(CGPoint(x: 200, y: 300)), to: rest)
        run(&sim)
        #expect(sim.phase == .open && sim.snapshot.alpha == 1)
        sim.close()
        #expect(run(&sim) < 0.6 && sim.phase == .hidden)
    }

    /// 减弱动态效果：外壳不移动，只有透明度变
    @Test func reducedMotionOnlyFades() {
        var sim = ShellSimulation()
        sim.reduced = true
        sim.open(from: icon, to: rest)
        run(&sim) { s, _ in #expect(s.rect == rest.rect) }
        sim.close()
        run(&sim) { s, _ in #expect(s.rect == rest.rect) }
        #expect(sim.phase == .hidden)
    }

    /// 内容长高时没有过冲
    @Test func growthHasNoOvershoot() {
        var sim = ShellSimulation()
        sim.open(from: icon, to: rest)
        run(&sim)
        var taller = rest
        taller.height = 420
        sim.setRest(taller)
        var peak = 0.0
        run(&sim) { s, _ in peak = max(peak, s.rect.height) }
        #expect(peak <= 420.5 && abs(sim.snapshot.rect.height - 420) < 0.1)
    }

    /// 打开途中内容不跟着玻璃晃
    @Test func contentStaysPutWhileOpening() {
        var sim = ShellSimulation()
        sim.open(from: icon, to: rest)
        run(&sim) { s, t in if t < 0.5 { #expect(s.content == rest.rect) } }
    }
}

@Suite struct PanelLayoutTests {
    private let usable = CGRect(x: 10, y: 40, width: 1708, height: 1000)

    @Test func prefersBelowRight() {
        let p = PanelLayout.anchorNear(CGRect(x: 600, y: 300, width: 100, height: 20), width: 460, height: 180, usable: usable)
        #expect(p.top == 330 && p.centerX == 600 + 230 - 24)
    }

    @Test func flipsAboveNearBottom() {
        let p = PanelLayout.anchorNear(CGRect(x: 600, y: 950, width: 100, height: 20), width: 460, height: 180, usable: usable)
        #expect(p.top == 760, "\(p)")
    }

    @Test(arguments: [CGPoint(x: 0, y: 0), CGPoint(x: 1727, y: 1116), CGPoint(x: 1727, y: 0), CGPoint(x: 0, y: 1116)])
    func neverLeavesScreen(corner: CGPoint) {
        let p = PanelLayout.anchorNear(CGRect(origin: corner, size: CGSize(width: 1, height: 1)), width: 460, height: 180, usable: usable)
        #expect(usable.contains(CGRect(x: p.centerX - 230, y: p.top, width: 460, height: 180)))
    }

    @Test func growsUpwardOnlyWhenBlocked() {
        let small = PanelLayout.rest(centerX: 500, top: 700, width: 460, height: 200, usable: usable)
        #expect(small.top == 700)
        let tall = PanelLayout.rest(centerX: 500, top: 700, width: 460, height: 600, usable: usable)
        #expect(tall.top == 440)
    }
}
