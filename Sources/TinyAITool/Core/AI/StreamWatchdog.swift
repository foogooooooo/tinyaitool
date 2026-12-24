import Foundation
import Synchronization

/// 盯着一条流：太久没有新数据就报超时。
/// 用 `SuspendingClock`，电脑睡眠的时间不算在内。
final class StreamWatchdog: Sendable {
    struct Limits: Sendable {
        /// 出字之前，多久没有任何数据算超时。会先思考的模型想的时候一个字节都不发，要留够
        var firstByte: Duration = .seconds(120)
        /// 出字之后，多久没有新数据算超时
        var idle: Duration = .seconds(30)
        /// 服务端已经说写完了，却一直不断开连接，等这么久就自己收尾
        var afterFinish: Duration = .seconds(3)

        fileprivate var shortest: Duration { min(firstByte, idle, afterFinish) }
    }

    private struct State {
        var lastActivity = SuspendingClock.now
        var hasText = false
        var finished = false
        var hangsUpSoon = false
    }

    private let limits: Limits
    private let state = Mutex(State())

    init(limits: Limits) {
        self.limits = limits
    }

    /// 收到了数据
    func touch() {
        state.withLock { $0.lastActivity = .now }
    }

    func noteText() {
        state.withLock { $0.hasText = true }
    }

    /// 服务端说写完了。`hangsUpSoon`：后面不会再有内容，等一小会儿就可以收尾；
    /// 否则按平常的时间等，等到了也算正常结束，不算超时。
    func noteFinished(hangsUpSoon: Bool) {
        state.withLock {
            $0.finished = true
            $0.hangsUpSoon = hangsUpSoon
        }
    }

    /// 一直等到超时。正常返回 = 回答其实已经写完；抛 `AIError` = 真的超时；抛取消 = 不用再盯了。
    func run() async throws {
        while true {
            let snapshot = state.withLock(\.self)
            let limit = snapshot.hangsUpSoon ? limits.afterFinish : snapshot.hasText ? limits.idle : limits.firstByte
            let deadline = snapshot.lastActivity.advanced(by: limit)
            let now = SuspendingClock.now
            if now >= deadline {
                if snapshot.finished { return }
                let seconds = max(1, Int(limit.components.seconds))
                throw AIError(snapshot.hasText ? .idleTimeout(seconds: seconds) : .firstByteTimeout(seconds: seconds))
            }
            // 等的过程中期限可能变短（出字、写完），所以每次最多睡最短的那个期限
            try await Task.sleep(until: min(deadline, now.advanced(by: limits.shortest)), clock: .suspending)
        }
    }
}
