import Foundation
import Observation

/// 正在生成的那条回答。单独放一个对象，流式期间只有这一行重绘。
///
/// 网络来的分片忽大忽小，直接显示会一顿一顿。这里先进缓冲，再按「积压多就快、积压少就慢」匀速放出。
@MainActor
@Observable
final class LiveAnswer {
    private(set) var messageID: String?
    private(set) var text = ""

    @ObservationIgnored private var pending = ""
    @ObservationIgnored private var pump: Task<Void, Never>?
    @ObservationIgnored private var drained: [CheckedContinuation<Void, Never>] = []
    /// 界面不可见时不做匀速，直接到位
    @ObservationIgnored var isImmediate = false

    /// 目前收到的全部文字（含还没放出来的），存盘用
    var fullText: String { text + pending }

    func begin(messageID: String) {
        reset()
        self.messageID = messageID
    }

    func append(_ delta: String) {
        pending += delta
        if isImmediate { flush() } else { startPump() }
    }

    /// 等缓冲放完（最多约 0.4 秒），让结尾也是平滑的
    func finish() async {
        guard !pending.isEmpty, !isImmediate else { flush(); return }
        await withCheckedContinuation { drained.append($0) }
    }

    func flush() {
        if !pending.isEmpty {
            text += pending
            pending = ""
        }
        stopPump()
    }

    func reset() {
        pending = ""
        stopPump()
        text = ""
        messageID = nil
    }

    private func startPump() {
        guard pump == nil else { return }
        pump = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.release() else { return }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    /// 放出一小段；放完返回 false
    private func release() -> Bool {
        guard !pending.isEmpty else {
            stopPump()
            return false
        }
        let closing = !drained.isEmpty
        let n = max(closing ? 6 : 2, Int((Double(pending.count) / (closing ? 4 : 7)).rounded(.up)))
        text += pending.prefix(n)
        pending.removeFirst(min(n, pending.count))
        return true
    }

    private func stopPump() {
        pump?.cancel()
        pump = nil
        let waiting = drained
        drained = []
        waiting.forEach { $0.resume() }
    }
}
