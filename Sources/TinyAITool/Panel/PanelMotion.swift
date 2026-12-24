import AppKit
import Observation
import QuartzCore

/// 把外壳动力学接到屏幕刷新上。只有在动的时候才开帧时钟，停稳就关。
@MainActor
@Observable
final class PanelMotion {
    private(set) var shell = ShellSimulation.Snapshot()

    @ObservationIgnored private(set) var sim = ShellSimulation()
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTime: CFTimeInterval = 0
    @ObservationIgnored weak var hostView: NSView?

    /// 收起动画走完（窗口可以撤了）
    @ObservationIgnored var onHidden: (() -> Void)?
    @ObservationIgnored var onSettled: (() -> Void)?
    /// 每帧回调，给需要跟着外壳走的东西用
    @ObservationIgnored var onFrame: ((ShellSimulation.Snapshot) -> Void)?

    var phase: ShellSimulation.Phase { sim.phase }

    func open(from origin: ShellSimulation.Origin, to rest: ShellSimulation.Rest) {
        sim.reduced = Motion.isReduced
        sim.open(from: origin, to: rest)
        publish()
        startClock()
    }

    func close() {
        sim.reduced = Motion.isReduced
        sim.close()
        startClock()
    }

    func setRest(_ rest: ShellSimulation.Rest, animated: Bool = true) {
        sim.setRest(rest, animated: animated)
        publish()
        if !sim.isSettled { startClock() }
    }

    func setOrigin(_ origin: ShellSimulation.Origin) { sim.setOrigin(origin) }

    // MARK: - 帧时钟

    private func startClock() {
        guard link == nil, let hostView else { return }
        if DemoHarness.isSnapshotting {
            settleOffscreen()
            return
        }
        let link = hostView.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        lastTime = 0
        self.link = link
    }

    /// 离屏截图时屏幕不刷新，帧时钟不走：直接算到停稳
    private func settleOffscreen() {
        var n = 0
        while !sim.isSettled, n < 2000 { sim.step(1 / 240); n += 1 }
        publish()
        if sim.phase == .hidden { onHidden?() }
    }

    private func stopClock() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        // 掉帧时最多补 1/30 秒，宁可慢一点也不跳
        let dt = lastTime == 0 ? 1 / 120 : min(now - lastTime, 1.0 / 30)
        lastTime = now
        // 固定小步长推进，结果和刷新率无关
        var left = dt
        while left > 0 {
            let s = min(left, 1 / 240)
            sim.step(s)
            left -= s
        }
        publish()
        if sim.phase == .hidden {
            stopClock()
            onHidden?()
        } else if sim.isSettled {
            stopClock()
            onSettled?()
        }
    }

    private func publish() {
        let next = sim.snapshot
        if next != shell { shell = next }
        onFrame?(next)
    }
}
