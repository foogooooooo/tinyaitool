import CoreGraphics
import SwiftUI

/// 浮窗玻璃外壳的动力学。纯数值、不碰界面，所以能单测、能按固定步长回放。
///
/// 坐标系：舞台（透明窗口）左上角为原点，y 向下。宽、高、位置、圆角各是一根弹簧，
/// 换目标不丢速度 —— 动画途中再点一次，就从当前形状直接反向。
struct ShellSimulation {
    enum Origin: Equatable {
        /// 从图标正下方、菜单栏的下沿渗出来。`iconCenterX` 图标中心；`barBottom` 菜单栏下沿
        case menuBar(iconCenterX: CGFloat, barBottom: CGFloat)
        /// 从某一点绽开
        case point(CGPoint)
    }

    enum Phase: Equatable {
        case hidden
        /// 渗出、拉长、和顶栏之间拉着液桥
        case dropping
        case open
        /// 收成一滴
        case gathering
        /// 被吸回菜单栏下沿
        case absorbing
    }

    /// 面板停稳后的位置：中心 x、上沿、宽、高
    struct Rest: Equatable {
        var centerX: CGFloat
        var top: CGFloat
        var width: CGFloat
        var height: CGFloat
        var rect: CGRect { CGRect(x: centerX - width / 2, y: top, width: width, height: height) }
    }

    /// 一帧要画的东西
    struct Snapshot: Equatable {
        var rect: CGRect = .zero
        var radius: CGFloat = 0
        /// 挂在菜单栏下沿的那一点水；靠近外壳时系统玻璃会自己拉出液桥
        var lip: CGRect?
        /// 菜单栏下沿。这条线以上什么都不画，图标始终露着；nil = 不是从菜单栏出来的
        var barBottom: CGFloat?
        /// 摊开了多少：0 = 还是一滴全透的水，1 = 面板
        var spread: Double = 1
        /// 内容出场时钟（秒），各块按自己的次序取进度
        var revealClock: Double = 0
        /// 收起时内容整体淡掉，1 = 完全可见
        var contentFade: Double = 1
        /// 外壳透明度（只有从点绽开和「减弱动态效果」时用）
        var alpha: Double = 1
        /// 内容摆在哪：打开过程中直接用终值（字不跟着玻璃弹），之后跟随外壳
        var content: CGRect = .zero
        /// 外壳正在开合。这期间内容不接受点击
        var isMoving = false

        /// 第 index 块内容的出场进度 0…1
        func reveal(_ index: Int) -> Double {
            let t = (revealClock - Double(index) * Motion.contentStagger) / ShellSimulation.revealDuration
            let c = min(1, max(0, t))
            return (1 - pow(1 - c, 3)) * contentFade
        }
    }

    /// 从撑开到落稳
    static let landing = 0.5
    static let revealDuration = 0.24
    static let revealMax = revealDuration + Motion.contentStagger * 5

    private(set) var phase: Phase = .hidden
    private(set) var origin: Origin = .point(.zero)
    private(set) var rest = Rest(centerX: 0, top: 0, width: 460, height: 160)
    var reduced = false

    private var cx = SpringValue(0), top = SpringValue(0), w = SpringValue(0), h = SpringValue(0), r = SpringValue(0)
    private var lip = SpringValue(0)
    private var alpha = 0.0
    private var clock = 0.0
    private var fade = 1.0
    private var fall = Fall(bottom: 0, velocity: 0)
    private var phaseTime = 0.0
    /// 打开后经过的时间；落定之前内容高度取终值
    private var openTime = 0.0

    private static let restRadius = Double(Theme.radiusPanel)

    var isVisible: Bool { phase != .hidden }
    var isClosing: Bool { phase == .gathering || phase == .absorbing || (phase == .hidden) }

    /// 没有任何东西在动，可以停掉帧时钟
    var isSettled: Bool {
        switch phase {
        case .hidden: true
        case .open:
            [cx, top, w, h, r, lip].allSatisfy(\.isSettled) && clock >= Self.revealMax && alpha >= 1 && fade >= 1
        default: false
        }
    }

    // MARK: - 指令

    mutating func open(from origin: Origin, to rest: Rest) {
        self.rest = rest
        guard phase == .hidden else {
            // 正在收起：原地反向，保留速度；出发点不变
            if phase != .open { enterOpen() }
            return
        }
        self.origin = origin
        clock = 0
        if reduced {
            snapToRest()
            alpha = 0
            lip.snap(to: 0)
            set(.open)
            return
        }
        switch origin {
        case .menuBar(let x, let bar):
            cx.snap(to: x)
            // 上半截藏在菜单栏后面，一开始只看得到下沿鼓起来一点
            top.snap(to: bar - Self.hidden)
            w.snap(to: 26)
            h.snap(to: Self.hidden)
            r.snap(to: 10)
            lip.snap(to: 0)
            alpha = 1
            fall = Fall(bottom: bar, velocity: 190)
            set(.dropping)
            lip.spring = Spring(duration: 0.16, bounce: 0)
            lip.target = 1
        case .point(let p):
            cx.snap(to: p.x)
            top.snap(to: p.y)
            w.snap(to: 34)
            h.snap(to: 34)
            r.snap(to: 17)
            lip.snap(to: 0)
            alpha = 0
            enterOpen()
        }
    }

    mutating func close() {
        guard phase == .open || phase == .dropping else { return }
        if reduced {
            set(.gathering)
            return
        }
        let s = Spring(duration: 0.3, bounce: 0)
        for k in [\Self.cx, \Self.top, \Self.w, \Self.h, \Self.r] { self[keyPath: k].spring = s }
        switch origin {
        case .menuBar(let x, _):
            cx.target = x
            top.target = Double(rest.top)
            w.target = 44
            h.target = 50
            r.target = 22
        case .point(let p):
            cx.target = p.x
            top.target = p.y
            w.target = 34
            h.target = 34
            r.target = 17
        }
        set(.gathering)
    }

    /// 内容变化：面板跟着长高 / 变矮，临界阻尼，无过冲
    mutating func setRest(_ new: Rest, animated: Bool = true) {
        guard new != rest else { return }
        rest = new
        guard phase == .open else { return }
        if !animated || reduced {
            snapToRest()
            return
        }
        if openTime > Self.landing {
            let s = Spring(duration: 0.34, bounce: 0)
            cx.spring = s; top.spring = s; w.spring = s; h.spring = s
        }
        cx.target = rest.centerX; top.target = rest.top; w.target = rest.width; h.target = rest.height
    }

    /// 出发点变了（面板被拖走后，收起时缩回自己中间而不是旧的图标位置）
    mutating func setOrigin(_ new: Origin) { origin = new }

    // MARK: - 推进

    mutating func step(_ dt: Double) {
        guard phase != .hidden else { return }
        phaseTime += dt
        if phase == .dropping {
            lip.step(dt)
        } else {
            for k in [\Self.cx, \Self.top, \Self.w, \Self.h, \Self.r, \Self.lip] { self[keyPath: k].step(dt) }
        }

        switch phase {
        case .hidden:
            break
        case .dropping:
            stepFall(dt)
        case .open:
            openTime += dt
            fade = min(1, fade + dt / 0.16)
            alpha = min(1, alpha + dt / (reduced ? 0.15 : 0.07))
            // 让外壳先撑开一点，字再出来，避免字被挤在水滴里
            if reduced || w.value > Double(rest.width) * 0.42 { clock = min(Self.revealMax, clock + dt) }
        case .gathering:
            fade = max(0, fade - dt / 0.1)
            if reduced {
                alpha = max(0, alpha - dt / 0.13)
                if alpha <= 0 { finishHide() }
                return
            }
            switch origin {
            case .menuBar(_, let bar):
                if w.value < 118 {
                    // 上沿先被吸上去，下沿慢半拍，水滴被拉长
                    cx.spring = Spring(duration: 0.12, bounce: 0)
                    top.spring = Spring(duration: 0.2, bounce: 0)
                    w.spring = Spring(duration: 0.17, bounce: 0)
                    h.spring = Spring(duration: 0.3, bounce: 0)
                    r.spring = Spring(duration: 0.2, bounce: 0)
                    top.target = bar - Self.hidden - 8
                    w.target = 26
                    h.target = Self.hidden
                    r.target = 10
                    lip.spring = Spring(duration: 0.14, bounce: 0)
                    lip.target = 1
                    set(.absorbing)
                }
            case .point:
                let progress = 1 - min(1, max(0, (w.value - 34) / max(1, Double(rest.width) - 34)))
                alpha = min(alpha, 1 - max(0, (progress - 0.55) / 0.4))
                if alpha <= 0.01 { finishHide() }
            }
        case .absorbing:
            fade = 0
            // 水滴整个缩到菜单栏后面，下沿鼓着的那点水再抚平，而不是整块消失
            guard case .menuBar(_, let bar) = origin else { return finishHide() }
            let below = top.value + h.value - bar
            if below < 14 {
                lip.spring = Spring(duration: 0.12, bounce: 0)
                lip.target = 0
            }
            if (below <= 0 && lip.value < 0.12) || phaseTime > 0.5 { finishHide() }
        }
    }

    var snapshot: Snapshot {
        var s = Snapshot()
        let width = max(2, w.value), height = max(2, h.value)
        s.rect = CGRect(x: cx.value - width / 2, y: top.value, width: width, height: height)
        s.radius = min(r.value, min(width, height) / 2)
        s.spread = reduced ? 1 : min(1, max(0, (width - 50) / 110))
        s.alpha = alpha
        s.revealClock = clock
        s.contentFade = fade
        let settled = phase == .open && openTime > Self.landing
        s.content = settled
            ? CGRect(x: cx.value - rest.width / 2, y: top.value, width: rest.width, height: height)
            : rest.rect
        s.isMoving = !settled
        if case .menuBar(let x, let bar) = origin {
            s.barBottom = bar
            if lip.value > 0.06 {
                // 只露出下沿一点点，大半藏在菜单栏后面
                let lw = 46 * lip.value
                s.lip = CGRect(x: x - lw / 2, y: bar - 16 + 5 * lip.value - 0.5, width: lw, height: 16)
            }
        }
        return s
    }

    // MARK: - 水滴下坠

    /// 下沿受重力往下掉；上沿先被菜单栏的表面张力拉住，拉到极限才断开追上去
    private struct Fall {
        var bottom: Double
        var velocity: Double
        /// 拉断后上沿的速度；nil = 还连着
        var release: Double?
    }

    private static let gravity = 3500.0
    /// 水滴藏在菜单栏后面的那一截
    private static let hidden = 20.0
    /// 液桥拉到这么长就断
    private static let neck = 60.0
    /// 落地时水滴下沿离菜单栏的距离
    private static let landingDepth = 96.0

    private mutating func stepFall(_ dt: Double) {
        guard case .menuBar(_, let bar) = origin else { return enterOpen() }
        let (oldTop, oldW, oldH) = (top.value, w.value, h.value)
        fall.velocity += Self.gravity * dt
        fall.bottom += fall.velocity * dt
        if fall.release == nil, fall.bottom - top.value > Self.neck {
            fall.release = fall.velocity * 0.55
            lip.spring = Spring(duration: 0.22, bounce: 0)
            lip.target = 0
        }
        if let v = fall.release {
            // 断开的一端被弹力拽下来，比下沿快，水滴重新变圆
            fall.release = v + 9000 * dt
            top.value = min(top.value + v * dt, fall.bottom - 34)
        }
        h.value = fall.bottom - top.value
        // 越长越细，断开后鼓回来；同时一直有水灌进来
        let full = 30 + 16 * min(1, phaseTime / 0.2)
        let slim = full * (1 - 0.34 * min(1, max(0, (h.value - 34) / 40)))
        w.value += (slim - w.value) * min(1, dt * 26)
        r.value = min(w.value, h.value) / 2
        top.velocity = (top.value - oldTop) / dt
        w.velocity = (w.value - oldW) / dt
        h.velocity = (h.value - oldH) / dt
        if fall.bottom >= bar + Self.landingDepth || phaseTime > 0.4 { enterOpen(impact: true) }
    }

    /// 过冲最多 `limit` 点：距离越大弹性越小，大面板不会甩
    static func bounce(distance: Double, limit: Double, cap: Double) -> Double {
        guard distance > limit else { return cap }
        let l = -log(limit / distance)
        return min(cap, max(0, 1 - l / (Double.pi * Double.pi + l * l).squareRoot()))
    }

    // MARK: - 私有

    private mutating func enterOpen(impact: Bool = false) {
        cx.spring = Spring(duration: 0.44, bounce: 0.1)
        top.spring = Spring(duration: 0.36, bounce: 0.2)
        // 宽比高早到一点，像水摊开；高带一点落地的回弹
        w.spring = Spring(duration: 0.4, bounce: Self.bounce(distance: Double(rest.width), limit: 13, cap: 0.3))
        h.spring = Spring(duration: 0.5, bounce: Self.bounce(distance: Double(rest.height), limit: 12, cap: 0.34))
        r.spring = Spring(duration: 0.4, bounce: 0)
        lip.spring = Spring(duration: 0.2, bounce: 0)
        if impact {
            // 砸在「地上」：纵向压扁，横向溅开
            top.velocity = 0
            h.velocity = -560
            w.velocity = 1500
        }
        cx.target = rest.centerX
        top.target = rest.top
        w.target = rest.width
        h.target = rest.height
        r.target = Self.restRadius
        lip.target = 0
        openTime = 0
        set(.open)
    }

    private mutating func snapToRest() {
        cx.snap(to: rest.centerX)
        top.snap(to: rest.top)
        w.snap(to: rest.width)
        h.snap(to: rest.height)
        r.snap(to: Self.restRadius)
        openTime = 1
    }

    private mutating func finishHide() {
        clock = 0
        fade = 1
        lip.snap(to: 0)
        set(.hidden)
    }

    private mutating func set(_ p: Phase) {
        phase = p
        phaseTime = 0
    }
}
