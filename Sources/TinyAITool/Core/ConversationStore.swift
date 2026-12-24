import Foundation
import Observation

/// 对话历史。接口固定，实现见任务说明。
@MainActor
@Observable
final class ConversationStore {
    static let shared = ConversationStore(directory: AppEnvironment.dataDirectory)

    /// 钉住的在前，其余按更新时间倒序
    private(set) var summaries: [ConversationSummary] = []

    @ObservationIgnored private var memory: [String: Conversation] = [:]

    init(directory: URL) {}

    func load(id: String) -> Conversation? { memory[id] }

    func save(_ conversation: Conversation) {
        memory[conversation.id] = conversation
        let last = conversation.messages.last(where: { $0.role == .assistant })
        let summary = ConversationSummary(
            id: conversation.id, title: conversation.title, preview: String((last?.text ?? "").prefix(120)),
            modelName: last?.modelName, hasImage: conversation.messages.contains { !$0.images.isEmpty },
            isPinned: conversation.isPinned, messageCount: conversation.messages.count,
            createdAt: conversation.createdAt, updatedAt: conversation.updatedAt
        )
        summaries.removeAll { $0.id == conversation.id }
        summaries.insert(summary, at: 0)
    }

    func delete(id: String) { memory[id] = nil; summaries.removeAll { $0.id == id } }
    func deleteAll() { memory = [:]; summaries = [] }
    func setPinned(_ pinned: Bool, id: String) {}
    func rename(_ title: String, id: String) {}
    /// 标题、问题、回答全文搜索；空字符串返回全部
    func search(_ query: String) async -> [ConversationSummary] { summaries }
}
