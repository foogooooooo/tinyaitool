import Foundation

struct ChatRequest: Sendable {
    var profile: APIProfile
    var systemPrompt: String
    var messages: [ChatMessage]
    var webSearch: Bool
}

enum StreamEvent: Sendable, Equatable {
    case delta(String)
    /// 每次给出目前为止的完整来源列表
    case sources([CitationSource])
}

/// 流式对话引擎。结束 = 正常 finish；出错 = 抛 `ChatFailure`；取消 = 取消消费它的 Task。
protocol ChatStreaming: Sendable {
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error>
}
