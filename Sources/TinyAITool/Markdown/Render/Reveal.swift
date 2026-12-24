import Foundation

/// 一段文字里每个字什么时候开始淡入。字的时间一旦开始就不再改，所以旧字不会重新淡入。
final class UnitReveal {
    struct Span {
        var start: Int
        var count: Int
        /// 第一个字的开始时间
        var t0: Double
        /// 相邻两个字隔多久
        var step: Double
        var end: Int { start + count }
    }

    static let fade = 0.18

    fileprivate(set) var spans: [Span] = []

    /// 0 = 还没出现，1 = 完全显示。ease-out，不回弹。
    func progress(_ i: Int, _ now: Double) -> CGFloat {
        guard let first = spans.first, i >= first.start else { return 1 }
        for s in spans where i < s.end {
            let p = (now - s.t0 - Double(i - s.start) * s.step) / Self.fade
            if p <= 0 { return 0 }
            if p >= 1 { return 1 }
            return CGFloat(1 - (1 - p) * (1 - p))
        }
        return 1
    }

    /// [a, b) 里还有没显示完的字
    func isActive(_ a: Int, _ b: Int, _ now: Double) -> Bool {
        spans.contains { $0.start < b && $0.end > a && now < $0.t0 + Double(min(b, $0.end) - 1 - $0.start) * $0.step + Self.fade }
    }

    var finish: Double { spans.reduce(0) { max($0, $1.t0 + Double($1.count - 1) * $1.step + Self.fade) } }

    /// 已经开始淡入的部分留下，没开始的收回来重新排
    fileprivate func trim(_ now: Double) {
        for k in spans.indices.reversed() {
            let s = spans[k]
            if s.t0 > now { spans.remove(at: k); continue }
            guard s.step > 0 else { continue }
            let started = Int((now - s.t0) / s.step) + 1
            if started < s.count { spans[k].count = started }
        }
    }

    fileprivate func prune(_ now: Double) {
        while let s = spans.first, now >= s.t0 + Double(s.count - 1) * s.step + Self.fade { spans.removeFirst() }
    }
}

/// 整篇的淡入时间线。
///
/// 每次来新字，把「还没开始淡入的字」和新字一起，均匀铺在下一批到来之前的这段时间里。
/// 所以到字再快、再一阵一阵，看起来都是匀速流出，并且最多落后 `maxSpread` 秒，不会越积越慢。
struct RevealTimeline {
    struct Key: Hashable {
        var block: Int
        /// -1 = 块本身的装饰（底色、标记、分隔线）
        var unit: Int
    }

    struct Pending {
        var key: Key
        var length: Int
        /// 之前就有、不用淡入的字数
        var known: Int
    }

    static let maxSpread = 0.24
    /// 行尾半个英文单词晚一点再露面：它可能还会长长，换到下一行去
    static let wordHold = 0.08

    private(set) var units: [Key: UnitReveal] = [:]
    private var lastArrival = -1.0
    private var interval = 0.04

    var isEmpty: Bool { units.isEmpty }
    var finish: Double { units.values.reduce(0) { max($0, $1.finish) } }

    /// tail = 最后一段文字结尾的半个单词有几个字
    mutating func schedule(_ list: [Pending], tail: Int, now: Double) {
        if lastArrival >= 0 { interval += (min(max(now - lastArrival, 0.008), 0.3) - interval) * 0.3 }
        lastArrival = now
        prune(now)
        for (_, u) in units { u.trim(now) }
        units = units.filter { !$0.value.spans.isEmpty }

        var todo: [(Key, Int, Int)] = []
        var total = 0
        for p in list {
            let from = units[p.key]?.spans.last?.end ?? min(p.known, p.length)
            guard from < p.length else { continue }
            todo.append((p.key, from, p.length))
            total += p.length - from
        }
        guard total > 0 else { return }
        let spread = min(max(interval * 1.15, 0.03), Self.maxSpread)
        let step = min(spread / Double(total), 0.03)
        var t = now
        for (n, (key, from, to)) in todo.enumerated() {
            let u = units[key] ?? UnitReveal()
            units[key] = u
            let held = n == todo.count - 1 ? min(tail, to - from) : 0
            let main = to - from - held
            if main > 0 { u.spans.append(.init(start: from, count: main, t0: t, step: step)) }
            t += Double(main) * step
            if held > 0 { u.spans.append(.init(start: from + main, count: held, t0: t + Self.wordHold, step: step)) }
        }
    }

    mutating func prune(_ now: Double) {
        guard !units.isEmpty else { return }
        for (_, u) in units { u.prune(now) }
        units = units.filter { !$0.value.spans.isEmpty }
    }

    mutating func removeAll() {
        units.removeAll()
        lastArrival = -1
    }
}
