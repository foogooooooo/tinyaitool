import Foundation

/// 剥掉正文开头的 `<think>…</think>`。标签可能被切在任意两个分片之间。
///
/// 只认开头：正文中间出现的同名标签多半是在讨论它本身，原样保留。
struct ThinkTagFilter {
    private enum State {
        /// 还不能确定开头是不是标签，先攒着
        case undecided
        case thinking(close: String)
        case body
    }

    private static let tags = ["think", "thinking", "thought"].map { (open: "<\($0)>", close: "</\($0)>") }

    private var state = State.undecided
    private var buffer = ""
    /// 见过思考段（用来区分「只想没答」和「什么都没返回」）
    private(set) var sawThinking = false

    /// 返回这次可以显示的文字，可能为空
    mutating func feed(_ text: String) -> String {
        if case .body = state { return text }
        buffer += text
        while true {
            switch state {
            case .body:
                return take()
            case .thinking(let close):
                guard let end = buffer.range(of: close, options: .caseInsensitive) else {
                    // 只需要留下可能是半个结束标签的尾巴
                    buffer = String(buffer.suffix(close.count - 1))
                    return ""
                }
                buffer.removeSubrange(..<end.upperBound)
                state = .undecided
            case .undecided:
                let head = buffer.drop(while: \.isWhitespace)
                if head.isEmpty { return "" }
                let probe = head.prefix(12).lowercased()
                if let tag = Self.tags.first(where: { probe.hasPrefix($0.open) }) {
                    buffer = String(head.dropFirst(tag.open.count))
                    state = .thinking(close: tag.close)
                    sawThinking = true
                } else if Self.tags.contains(where: { $0.open.hasPrefix(probe) }) {
                    return ""
                } else {
                    state = .body
                }
            }
        }
    }

    /// 流结束时调用，交出还攒着的文字
    mutating func finish() -> String {
        if case .undecided = state { return take() }
        buffer = ""
        return ""
    }

    private mutating func take() -> String {
        defer { buffer = "" }
        // 思考段后面的空行没有意义；没有思考段时原样保留
        return sawThinking ? String(buffer.drop(while: \.isWhitespace)) : buffer
    }
}
