import Foundation

/// 演示 / 测试用的假引擎：不联网，不花钱。按问题里的关键词给不同形态的回答。
struct DemoChatEngine: ChatStreaming {
    var chunkDelay: Duration = .milliseconds(28)
    var firstTokenDelay: Duration = .milliseconds(900)

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        let question = request.messages.last?.text ?? ""
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: firstTokenDelay)
                    if question.contains("出错") {
                        for piece in Self.chunks("好的，我先说明一下背景。") {
                            continuation.yield(.delta(piece))
                            try await Task.sleep(for: chunkDelay)
                        }
                        throw ChatFailure(message: "网络断开了，回答没有收完。", detail: "The network connection was lost. (-1005)", recovery: .retry)
                    }
                    if question.contains("没有密钥") {
                        throw ChatFailure(message: "还没填 API Key。", detail: nil, recovery: .openModelSettings)
                    }
                    for piece in Self.chunks(Self.answer(for: question)) {
                        continuation.yield(.delta(piece))
                        try await Task.sleep(for: chunkDelay)
                    }
                    if request.webSearch {
                        continuation.yield(.sources([
                            CitationSource(title: "Apple Developer Documentation", url: "https://developer.apple.com/documentation"),
                            CitationSource(title: "Swift.org", url: "https://www.swift.org")
                        ]))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 按 2–7 个字一段切开，模拟真实流式节奏（固定种子，结果可复现）
    static func chunks(_ text: String) -> [String] {
        var out: [String] = []
        var rest = Substring(text)
        var seed: UInt64 = 7
        while !rest.isEmpty {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let n = Int(seed >> 33) % 6 + 2
            out.append(String(rest.prefix(n)))
            rest = rest.dropFirst(n)
        }
        return out
    }

    static func answer(for question: String) -> String {
        if question.contains("短") { return "可以，直接用 `⌘K` 就行。" }
        if question.contains("长") { return (1...6).map { "### 第 \($0) 部分\n\n" + sample }.joined(separator: "\n\n") }
        return sample
    }

    static let sample = """
    **Liquid Glass** 是 macOS 26 引入的系统材质：控件像一层会折射的玻璃，浮在内容上面。

    用的时候记住三点：

    1. 玻璃只给*浮在内容之上*的控件，正文保持实心
    2. 两块玻璃靠近时，放进同一个 `GlassEffectContainer` 才会融合
    3. 不要玻璃叠玻璃

    ```swift
    GlassEffectContainer(spacing: 24) {
        Button("提问") { ask() }   // 发送
            .glassEffect(.regular.interactive(), in: .capsule)
    }
    ```

    | 变体 | 适合 | 模糊 |
    |---|---|---|
    | regular | 工具栏、菜单 | 强 |
    | clear | 照片、视频上方 | 弱 |

    > 打开「降低透明度」后，系统会自动换成不透明的底色。

    更多细节看 [Apple 官方文档](https://developer.apple.com/documentation)。
    """
}
