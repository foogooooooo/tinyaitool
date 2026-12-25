import Foundation
import Observation

/// 对话历史。
///
/// 内存里只有每段对话的摘要和最近几段的完整内容，其余在磁盘：
/// `conversations/<id>.json` 是对话，`images/` 是图片，`index.json` 是摘要缓存。
///
/// 标题和钉住状态以这里为准：改名用 `rename`，钉住用 `setPinned`。
/// `save` 一段已有的对话时会忽略传进来的 `isPinned`，用户改过名的也不会被旧标题盖掉，
/// 所以正在生成的一方拿着旧副本反复保存是安全的。
@MainActor
@Observable
final class ConversationStore {
    static let shared = ConversationStore(directory: AppEnvironment.dataDirectory)

    /// 没钉住的最多留这么多段
    static let limit = 1000

    /// 钉住的在前，其余按更新时间倒序
    private(set) var summaries: [ConversationSummary] = []

    @ObservationIgnored private var entries: [String: IndexEntry] = [:]
    /// 完整内容：没写完盘的都在，另外留最近用过的几段
    @ObservationIgnored private var memory: [String: Conversation] = [:]
    @ObservationIgnored private var recent: [String] = []
    private static let recentLimit = 4

    /// 改了还没交给磁盘的
    @ObservationIgnored private var dirty: Set<String> = []
    /// 交给磁盘还没写完的（同一段可能排了几次）
    @ObservationIgnored private var writing: [String: Int] = [:]
    /// 每次改动加一，让搜索知道该重新读了
    @ObservationIgnored private var revisions: [String: Int] = [:]
    @ObservationIgnored private var revisionCounter = 0

    /// 这次运行期间删掉的。撤销删除就是把对话再 `save` 一次，标题和钉住状态从这里恢复。
    @ObservationIgnored private var deleted: [String: (title: String, hasCustomTitle: Bool, isPinned: Bool)] = [:]

    @ObservationIgnored private let disk: ConversationDisk
    @ObservationIgnored private let searcher: ConversationSearch
    @ObservationIgnored private var contentTimer: (task: Task<Void, Never>, isRetry: Bool)?
    @ObservationIgnored private var indexTimer: Task<Void, Never>?
    @ObservationIgnored private var searchCacheTimer: Task<Void, Never>?

    private enum Delay {
        /// 频繁保存时，最多每隔这么久写一次盘
        static let content = Duration.milliseconds(500)
        /// 索引只是缓存，等内容消停了再写
        static let index = Duration.seconds(3)
        static let retry = Duration.seconds(20)
        static let cleanup = Duration.seconds(15)
        static let searchCache = Duration.seconds(180)
    }

    init(directory: URL) {
        disk = ConversationDisk(root: directory)
        searcher = ConversationSearch(disk: disk)
        for entry in disk.loadEntries() { entries[entry.summary.id] = entry }
        summaries = entries.values.map(\.summary).sorted(by: Self.isBefore)
        importLegacyHistory()
        after(Delay.cleanup) { $0.removeOrphanImages() }
    }

    // MARK: - 读

    func load(id: String) -> Conversation? {
        guard let entry = entries[id] else { return nil }
        if let conversation = memory[id] {
            remember(id)
            return conversation
        }
        do {
            var conversation = try disk.load(id: id)
            // 改名可能还在排队写，以内存里的为准
            conversation.title = entry.summary.title
            conversation.isPinned = entry.summary.isPinned
            memory[id] = conversation
            remember(id)
            return conversation
        } catch {
            historyLog("读不出对话 \(id)：\(error)")
            let isGone = (error as? CocoaError)?.code == .fileReadNoSuchFile
            if error is DecodingError { disk.setAside(id: id) }
            // 文件坏了或没了就不再列出来；一时读不了的留着，下次还能试
            if error is DecodingError || isGone { forget(id) }
            return nil
        }
    }

    /// 标题、问题、回答全文搜索；空字符串返回全部。
    /// 多个词用空格隔开，都要出现；忽略大小写和全半角。取消所在的 Task 会提前返回空。
    func search(_ query: String) async -> [ConversationSummary] {
        let terms = ConversationSearch.terms(query)
        guard !terms.isEmpty else { return summaries }
        let jobs = summaries.map { summary in
            let id = summary.id
            let isUnsaved = dirty.contains(id) || writing[id] != nil
            return ConversationSearch.Job(id: id, title: summary.title, revision: revisions[id] ?? 0,
                                          unsaved: isUnsaved ? memory[id] : nil)
        }
        let hits = await searcher.matches(terms, in: jobs)
        guard !Task.isCancelled else { return [] }
        searchCacheTimer?.cancel()
        searchCacheTimer = after(Delay.searchCache) { $0.searcher.forgetAll() }
        // 搜的过程中可能有删改，以现在的列表为准
        return summaries.filter { hits.contains($0.id) }
    }

    func exportMarkdown(id: String) -> String? {
        load(id: id).map { ConversationText.markdown($0) }
    }

    // MARK: - 改

    /// 内存立即更新，写盘合并到后台。可以在流式期间频繁调用。
    /// 保存一段刚删掉的对话 = 撤销删除，内容、图片、标题、钉住状态都会回来。
    /// 列表顺序看 `updatedAt`，由调用方更新。
    func save(_ conversation: Conversation) {
        let id = conversation.id
        let known = entries[id].map { ($0.summary.title, $0.hasCustomTitle, $0.summary.isPinned) } ?? deleted.removeValue(forKey: id)
        // 一个字都没有的新对话不进历史
        guard known != nil || !conversation.messages.isEmpty else { return }

        var conversation = conversation
        var hasCustomTitle = false
        if let (title, isCustom, isPinned) = known {
            conversation.isPinned = isPinned
            hasCustomTitle = isCustom
            if isCustom { conversation.title = title }
        }
        if conversation.title.allSatisfy(\.isWhitespace) { conversation.title = ConversationText.title(for: conversation) }

        store(conversation, hasCustomTitle: hasCustomTitle)
        trimToLimit(keeping: id)
    }

    func setPinned(_ pinned: Bool, id: String) {
        guard let entry = entries[id], entry.summary.isPinned != pinned else { return }
        update(id) { $0.summary.isPinned = pinned }
        if !pinned { trimToLimit(keeping: id) }
    }

    /// 改名后不再自动起标题。改成空的就恢复自动。
    func rename(_ title: String, id: String) {
        guard let entry = entries[id] else { return }
        let cleaned = ConversationText.cleanTitle(title)
        if cleaned.isEmpty {
            guard let conversation = load(id: id) else { return }
            let automatic = ConversationText.title(for: conversation)
            update(id) {
                $0.summary.title = automatic
                $0.hasCustomTitle = false
            }
        } else if cleaned != entry.summary.title || !entry.hasCustomTitle {
            update(id) {
                $0.summary.title = cleaned
                $0.hasCustomTitle = true
            }
        }
    }

    func delete(id: String) {
        guard let entry = entries[id] else { return }
        forget(id)
        let stillUsed = entries.values.reduce(into: Set<String>()) { $0.formUnion($1.imageFiles) }
        disk.perform([.delete(id: id, images: entry.imageFiles.subtracting(stillUsed))])
        writeIndexLater()
    }

    /// 旧版的历史文件还在。清空时会一起删，删之前要告诉用户
    var hasLegacyFile: Bool { disk.hasLegacyFile }

    func deleteAll() {
        for id in Array(entries.keys) { noteDeleted(id) }
        entries = [:]
        memory = [:]
        recent = []
        dirty = []
        revisions = [:]
        searcher.forgetAll()
        if !summaries.isEmpty { summaries = [] }
        contentTimer?.task.cancel()
        contentTimer = nil
        disk.perform([.deleteAll])
        writeIndexLater()
    }

    /// 把还没写的都写完再返回。退出前调用。
    func flush() {
        contentTimer?.task.cancel()
        contentTimer = nil
        indexTimer?.cancel()
        indexTimer = nil
        let ids = dirty
        let failed = disk.performAndWait(takeDirty() + [.writeIndex(Array(entries.values))])
        didWrite(ids, failed: failed)
    }

    // MARK: - 内存

    /// 钉住的在前，然后新的在前；时间一样时按创建时间和 id，保证顺序稳定
    private static func isBefore(_ a: ConversationSummary, _ b: ConversationSummary) -> Bool {
        if a.isPinned != b.isPinned { return a.isPinned }
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
        return a.id < b.id
    }

    private func store(_ conversation: Conversation, hasCustomTitle: Bool) {
        let id = conversation.id
        let images = conversation.messages.flatMap(\.images).map { StoredImage($0).file }
        entries[id] = IndexEntry(summary: ConversationText.summary(of: conversation), hasCustomTitle: hasCustomTitle, imageFiles: Set(images))
        memory[id] = conversation
        dirty.insert(id)
        bumpRevision(id)
        remember(id)
        place(id)
        writeContentLater()
    }

    /// 只改标题 / 钉住，不需要把整段对话读进来
    private func update(_ id: String, _ change: (inout IndexEntry) -> Void) {
        guard var entry = entries[id] else { return }
        change(&entry)
        entries[id] = entry
        memory[id]?.title = entry.summary.title
        memory[id]?.isPinned = entry.summary.isPinned
        bumpRevision(id)
        place(id)
        if dirty.contains(id) || writing[id] != nil {
            dirty.insert(id)
            writeContentLater()
        } else {
            disk.perform([.patch(id: id, title: entry.summary.title, hasCustomTitle: entry.hasCustomTitle, isPinned: entry.summary.isPinned)])
        }
        writeIndexLater()
    }

    private func bumpRevision(_ id: String) {
        revisionCounter += 1
        revisions[id] = revisionCounter
    }

    /// 把摘要放到列表里正确的位置；没有变化就不惊动界面
    private func place(_ id: String) {
        guard let summary = entries[id]?.summary else { return }
        var list = summaries
        if let old = list.firstIndex(where: { $0.id == id }) {
            if list[old] == summary { return }
            list.remove(at: old)
        }
        var low = 0, high = list.count
        while low < high {
            let middle = (low + high) / 2
            if Self.isBefore(list[middle], summary) { low = middle + 1 } else { high = middle }
        }
        list.insert(summary, at: low)
        summaries = list
    }

    private func noteDeleted(_ id: String) {
        guard let entry = entries[id] else { return }
        deleted[id] = (entry.summary.title, entry.hasCustomTitle, entry.summary.isPinned)
    }

    private func forget(_ id: String) {
        noteDeleted(id)
        entries[id] = nil
        memory[id] = nil
        recent.removeAll { $0 == id }
        dirty.remove(id)
        revisions[id] = nil
        searcher.forget(id)
        summaries.removeAll { $0.id == id }
    }

    private func trimToLimit(keeping id: String) {
        let unpinned = summaries.lazy.filter { !$0.isPinned }
        let extra = unpinned.count - Self.limit
        guard extra > 0 else { return }
        for old in Array(unpinned.reversed().filter { $0.id != id }.prefix(extra)) { delete(id: old.id) }
    }

    /// 记成最近用过，并把多出来的请出内存（没写完盘的除外）
    private func remember(_ id: String) {
        recent.removeAll { $0 == id }
        recent.append(id)
        releaseMemory()
    }

    private func releaseMemory() {
        guard memory.count > Self.recentLimit else { return }
        recent = recent.suffix(Self.recentLimit)
        for id in memory.keys where !recent.contains(id) && !dirty.contains(id) && writing[id] == nil { memory[id] = nil }
    }

    // MARK: - 写盘

    @discardableResult
    private func after(_ delay: Duration, _ work: @escaping @MainActor (ConversationStore) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil, let self else { return }
            work(self)
        }
    }

    /// 已经在等了就不重新计时：连续保存时也能保证最多丢半秒。
    /// 写失败后的重试等得久一些，这时有新的保存就不用陪着等。
    private func writeContentLater(isRetry: Bool = false) {
        if let timer = contentTimer {
            guard timer.isRetry, !isRetry else { return }
            timer.task.cancel()
        }
        contentTimer = (after(isRetry ? Delay.retry : Delay.content) { $0.writeContent() }, isRetry)
    }

    private func writeIndexLater() {
        guard indexTimer == nil else { return }
        indexTimer = after(Delay.index) { store in
            store.indexTimer = nil
            store.disk.perform([.writeIndex(Array(store.entries.values))])
        }
    }

    private func writeContent() {
        contentTimer = nil
        let ids = dirty
        guard !ids.isEmpty else { return }
        disk.perform(takeDirty()) { [weak self] in self?.didWrite(ids, failed: $0) }
        writeIndexLater()
    }

    private func takeDirty() -> [ConversationDisk.Operation] {
        defer { dirty = [] }
        return dirty.compactMap { id in
            writing[id, default: 0] += 1
            guard let conversation = memory[id], let entry = entries[id] else { return nil }
            return .write(conversation, hasCustomTitle: entry.hasCustomTitle)
        }
    }

    private func didWrite(_ ids: Set<String>, failed: Set<String>) {
        for id in ids {
            writing[id] = writing[id].flatMap { $0 > 1 ? $0 - 1 : nil }
            // 没写成的留在内存里，过一会儿再试
            if failed.contains(id), entries[id] != nil, memory[id] != nil { dirty.insert(id) }
        }
        if !failed.isEmpty { writeContentLater(isRetry: true) }
        releaseMemory()
    }

    /// 删掉没有任何对话在用的图片（比如保存到一半崩溃留下的）
    func removeOrphanImages() {
        let used = entries.values.reduce(into: Set<String>()) { $0.formUnion($1.imageFiles) }
        disk.perform([.removeOrphans(knownIDs: Set(entries.keys), images: used)])
    }

    private func importLegacyHistory() {
        let old = disk.loadLegacy()
        guard !old.isEmpty else { return }
        for conversation in old where entries[conversation.id] == nil { store(conversation, hasCustomTitle: false) }
        // 先写完对话再记「已导入」，中途退出下次会重来
        let ids = dirty
        disk.perform(takeDirty() + [.markLegacyImported]) { [weak self] in self?.didWrite(ids, failed: $0) }
        writeIndexLater()
    }
}
