import Foundation
import Synchronization

/// 全文搜索。第一次会把各段对话的文字读出来、统一大小写和全半角后放在内存里，之后只比对字节。
final class ConversationSearch: Sendable {
    struct Job: Sendable {
        var id: String
        var title: String
        /// 每次保存都会变，用来判断内存里的文字是不是旧了
        var revision: Int
        /// 还没写进磁盘的最新内容
        var unsaved: Conversation?
    }

    private struct Document {
        var revision: Int
        var bytes: [UInt8]
    }

    private let disk: ConversationDisk
    private let documents = Mutex<[String: Document]>([:])

    init(disk: ConversationDisk) {
        self.disk = disk
    }

    /// 拆成多个词，每个词都要出现
    static func terms(_ query: String) -> [[UInt8]] {
        fold(query).split(whereSeparator: \.isWhitespace).map { Array($0.utf8) }
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }

    /// 返回匹配的 id。取消时尽快返回空。
    func matches(_ terms: [[UInt8]], in jobs: [Job]) async -> Set<String> {
        let workers = max(1, min(ProcessInfo.processInfo.activeProcessorCount, 8, jobs.count))
        return await withTaskGroup(of: [String].self) { group in
            for worker in 0..<workers {
                group.addTask {
                    // 隔着取，长短对话分得均匀一些
                    self.scan(stride(from: worker, to: jobs.count, by: workers).lazy.map { jobs[$0] }, terms)
                }
            }
            return await group.reduce(into: Set<String>()) { $0.formUnion($1) }
        }
    }

    private func scan(_ jobs: some Sequence<Job>, _ terms: [[UInt8]]) -> [String] {
        var hits: [String] = []
        for job in jobs {
            if Task.isCancelled { return [] }
            let bytes = document(for: job)
            if terms.allSatisfy({ Self.contains(bytes, $0) }) { hits.append(job.id) }
        }
        return hits
    }

    private func document(for job: Job) -> [UInt8] {
        if let known = documents.withLock({ $0[job.id] }), known.revision == job.revision { return known.bytes }
        var parts = [job.title]
        if let conversation = job.unsaved {
            parts += conversation.messages.flatMap { [$0.commandLabel ?? "", $0.displayText ?? $0.text] }
        } else if let stored = disk.loadTextOnly(id: job.id) {
            parts += stored.messages.flatMap { [$0.commandLabel ?? "", $0.displayText ?? $0.text] }
        }
        let bytes = Array(Self.fold(parts.joined(separator: "\n")).utf8)
        documents.withLock { $0[job.id] = Document(revision: job.revision, bytes: bytes) }
        return bytes
    }

    private static func contains(_ text: [UInt8], _ word: [UInt8]) -> Bool {
        text.withUnsafeBytes { hay in
            word.withUnsafeBytes { needle in
                guard let h = hay.baseAddress, let n = needle.baseAddress else { return needle.isEmpty }
                return memmem(h, hay.count, n, needle.count) != nil
            }
        }
    }

    func forget(_ id: String) {
        documents.withLock { $0[id] = nil }
    }

    /// 释放内存；下次搜索会重新读
    func forgetAll() {
        documents.withLock { $0.removeAll() }
    }
}
