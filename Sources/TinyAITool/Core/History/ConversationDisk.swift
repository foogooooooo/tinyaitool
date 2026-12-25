import Foundation

/// 文字当参数传，不当格式串：错误说明和文件名里可能有 `%`
func historyLog(_ text: String) {
    NSLog("%@", "TinyAITool: " + text)
}

/// 一段对话在索引里的样子。索引只是缓存：丢了、坏了、旧了都能从对话文件重建。
struct IndexEntry: Codable, Sendable, Equatable {
    var summary: ConversationSummary
    var hasCustomTitle = false
    var imageFiles: Set<String> = []
}

/// 历史的磁盘读写。
///
/// 写操作都在自己的串行队列里，先后顺序就是调用顺序。读对话文件可以在任何线程：
/// 写入是「先写临时文件再改名」，读到的不是旧的就是新的，不会是半个。
final class ConversationDisk: @unchecked Sendable {
    enum Operation: Sendable {
        case write(Conversation, hasCustomTitle: Bool)
        /// 不在内存里的对话改名 / 钉住，不用把图片读进来
        case patch(id: String, title: String, hasCustomTitle: Bool, isPinned: Bool)
        case delete(id: String, images: Set<String>)
        /// 旧版的 history.json 也一起删：里面还是那些对话的原文
        case deleteAll
        case writeIndex([IndexEntry])
        case markLegacyImported
        case removeOrphans(knownIDs: Set<String>, images: Set<String>)
    }

    private struct FileStamp: Codable, Equatable {
        var size: Int64
        var modified: Int64
    }

    private struct IndexFile: Codable {
        struct Item: Codable {
            var entry: IndexEntry
            var stamp: FileStamp
        }
        var version: Int
        var items: [Item]
    }

    private let root: URL
    private let conversations: URL
    private let images: URL
    private let queue = DispatchQueue(label: "com.jeremy.tinyaitool.conversations", qos: .utility)
    /// 每个对话文件写完时的大小和时间，用来判断索引是不是旧了。只在 `queue` 里用（初始化除外）。
    private var stamps: [String: FileStamp] = [:]

    init(root: URL) {
        self.root = root
        conversations = root.appendingPathComponent("conversations", isDirectory: true)
        images = root.appendingPathComponent("images", isDirectory: true)
        ensureDirectories()
    }

    private var indexFile: URL { root.appendingPathComponent("index.json") }
    private var legacyFile: URL { root.appendingPathComponent("history.json") }
    private var legacyMarker: URL { root.appendingPathComponent(".history-imported") }

    private func file(_ id: String) -> URL {
        conversations.appendingPathComponent(SafeFileName.make(id) + ".json")
    }

    // MARK: - 写

    /// 排队执行，做完在主线程告诉哪些对话没写成
    func perform(_ operations: [Operation], completion: (@MainActor @Sendable (_ failed: Set<String>) -> Void)? = nil) {
        queue.async { [self] in
            let failed = run(operations)
            if let completion { Task { @MainActor in completion(failed) } }
        }
    }

    /// 等前面排队的和这次的都写完才返回
    func performAndWait(_ operations: [Operation]) -> Set<String> {
        queue.sync { run(operations) }
    }

    private func run(_ operations: [Operation]) -> Set<String> {
        ensureDirectories()
        var failed = Set<String>()
        for operation in operations {
            // 有对话没导成功就先不记，下次启动重来
            if case .markLegacyImported = operation, !failed.isEmpty { continue }
            do {
                try run(operation)
            } catch {
                switch operation {
                case .write(let conversation, _):
                    failed.insert(conversation.id)
                    historyLog("保存对话 \(conversation.id) 失败，稍后再试：\(error)")
                case .patch(let id, _, _, _): historyLog("更新对话 \(id) 失败：\(error)")
                case .delete(let id, _): historyLog("删除对话 \(id) 失败：\(error)")
                case .deleteAll: historyLog("清空历史失败：\(error)")
                case .writeIndex: historyLog("保存历史索引失败：\(error)")
                case .markLegacyImported: historyLog("记录旧历史已导入失败：\(error)")
                case .removeOrphans: historyLog("清理多余图片失败：\(error)")
                }
            }
        }
        return failed
    }

    private func run(_ operation: Operation) throws {
        switch operation {
        case .write(let conversation, let hasCustomTitle):
            // 先图片后对话：中途崩溃最多多出一张没人用的图，不会有缺图的对话
            for image in conversation.messages.flatMap(\.images) {
                let url = images.appendingPathComponent(StoredImage(image).file)
                if !FileManager.default.fileExists(atPath: url.path) { try atomicWrite(image.data, to: url) }
            }
            try write(StoredConversation(conversation, hasCustomTitle: hasCustomTitle))

        case .patch(let id, let title, let hasCustomTitle, let isPinned):
            var stored = try decode(file(id))
            stored.title = title
            stored.hasCustomTitle = hasCustomTitle ? true : nil
            stored.isPinned = isPinned ? true : nil
            try write(stored)

        case .delete(let id, let files):
            stamps[id] = nil
            try remove(file(id))
            for name in files { try remove(images.appendingPathComponent(name)) }

        case .deleteAll:
            stamps = [:]
            try remove(indexFile)
            for directory in [conversations, images] {
                for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) { try remove(url) }
            }
            try remove(legacyFile)

        case .writeIndex(let entries):
            let items = entries.compactMap { entry in
                // 没有印记 = 对话文件还没写成，不进索引
                stamps[entry.summary.id].map { IndexFile.Item(entry: entry, stamp: $0) }
            }
            try atomicWrite(JSONEncoder().encode(IndexFile(version: 1, items: items)), to: indexFile)

        case .markLegacyImported:
            try atomicWrite(Data(), to: legacyMarker)

        case .removeOrphans(let knownIDs, let used):
            try removeOrphans(knownIDs: knownIDs, used: used)
        }
    }

    private func write(_ stored: StoredConversation) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let url = file(stored.id)
        try atomicWrite(encoder.encode(stored), to: url)
        stamps[stored.id] = Self.stamp(url)
    }

    private func removeOrphans(knownIDs: Set<String>, used: Set<String>) throws {
        let manager = FileManager.default
        let knownFiles = Set(knownIDs.map { file($0).lastPathComponent })
        let present = try manager.contentsOfDirectory(atPath: conversations.path)
        for name in present where name.hasPrefix(Self.temporaryPrefix) { try remove(conversations.appendingPathComponent(name)) }
        // 有不认识或读不懂的对话文件（比如另一个版本正在用同一个目录）时，不敢断定图片没人用
        guard present.allSatisfy({ $0.hasPrefix(".") || knownFiles.contains($0) }) else { return }
        for name in try manager.contentsOfDirectory(atPath: images.path) where !used.contains(name) {
            try remove(images.appendingPathComponent(name))
        }
    }

    // MARK: - 读

    enum LoadError: Error {
        case missing, unreadable
    }

    /// 读一段完整的对话，包括图片
    func load(id: String) throws -> Conversation {
        try decode(file(id)).conversation { image in
            do {
                // 映射而不是读进来，翻历史时少占内存
                return try Data(contentsOf: self.images.appendingPathComponent(image.file), options: .mappedIfSafe)
            } catch {
                historyLog("读不出图片 \(image.file)，略过：\(error)")
                return nil
            }
        }
    }

    /// 只要文字，搜索用。读不出来就当没有这段：搜索期间文件可能正好被删，坏文件由 `load` 处理
    func loadTextOnly(id: String) -> StoredConversation? {
        try? decode(file(id))
    }

    private func decode(_ url: URL) throws -> StoredConversation {
        try JSONDecoder().decode(StoredConversation.self, from: Data(contentsOf: url))
    }

    /// 启动时读出所有对话的摘要。索引和文件对得上的直接用，对不上的重新读那个文件。
    func loadEntries() -> [IndexEntry] {
        var names: [String] = []
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: conversations.path)
        } catch {
            historyLog("读不了历史目录：\(error)")
        }
        let files = names.filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
        if files.isEmpty { return [] }

        var indexed: [String: IndexFile.Item] = [:]
        do {
            let index = try JSONDecoder().decode(IndexFile.self, from: Data(contentsOf: indexFile))
            for item in index.items { indexed[file(item.entry.summary.id).lastPathComponent] = item }
        } catch {
            historyLog("历史索引缺失或损坏，从 \(files.count) 个对话文件重建")
        }

        var entries: [IndexEntry] = []
        var stale: [URL] = []
        for name in files {
            let url = conversations.appendingPathComponent(name)
            if let item = indexed[name], item.stamp == Self.stamp(url) {
                entries.append(item.entry)
                stamps[item.entry.summary.id] = item.stamp
            } else {
                stale.append(url)
            }
        }
        entries += rebuild(stale)
        return entries
    }

    private func rebuild(_ urls: [URL]) -> [IndexEntry] {
        let results = UnsafeResults<(IndexEntry, FileStamp?)?>(count: urls.count, initial: nil)
        DispatchQueue.concurrentPerform(iterations: urls.count) { i in
            let stamp = Self.stamp(urls[i])
            do {
                let stored = try self.decode(urls[i])
                guard self.file(stored.id).lastPathComponent == urls[i].lastPathComponent else {
                    historyLog("\(urls[i].lastPathComponent) 的名字和内容对不上，略过")
                    return
                }
                let conversation = stored.conversation { _ in Data() }
                results[i] = (IndexEntry(summary: ConversationText.summary(of: conversation),
                                         hasCustomTitle: stored.hasCustomTitle ?? false, imageFiles: stored.imageFiles), stamp)
            } catch is DecodingError {
                self.setAside(urls[i])
            } catch {
                historyLog("读不了 \(urls[i].lastPathComponent)：\(error)")
            }
        }
        return results.values.compactMap { result in
            guard let (entry, stamp) = result else { return nil }
            stamps[entry.summary.id] = stamp
            return entry
        }
    }

    /// 内容坏掉的文件改个名字留着，以后启动不再反复读
    func setAside(_ url: URL) {
        historyLog("对话文件 \(url.lastPathComponent) 坏了，改名保留")
        let target = url.appendingPathExtension("damaged")
        do {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: url, to: target)
        } catch {
            historyLog("改名失败：\(error)")
        }
    }

    func setAside(id: String) { setAside(file(id)) }

    // MARK: - 旧版历史

    var hasLegacyFile: Bool { FileManager.default.fileExists(atPath: legacyFile.path) }

    /// 旧版的一问一答。已经导入过、没有旧文件、旧文件读不懂时返回空。
    func loadLegacy() -> [Conversation] {
        guard !FileManager.default.fileExists(atPath: legacyMarker.path),
              FileManager.default.fileExists(atPath: legacyFile.path) else { return [] }
        do {
            let items = try JSONDecoder().decode([Lossy<HistoryItem>].self, from: Data(contentsOf: legacyFile))
            return items.compactMap(\.value).map(LegacyHistory.conversation)
        } catch {
            historyLog("旧历史读不懂，跳过导入：\(error)")
            return []
        }
    }

    /// 数组里坏一条不影响其他的
    private struct Lossy<T: Decodable>: Decodable {
        var value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    // MARK: - 文件操作

    private static let temporaryPrefix = ".tmp-"

    private func ensureDirectories() {
        for url in [conversations, images] {
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                if chmod(url.path, 0o700) != 0 { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            } catch {
                historyLog("准备历史目录失败：\(error)")
            }
        }
    }

    private func remove(_ url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            // 本来就没有，目的已经达到
        }
    }

    /// 先写临时文件（权限一开始就是 0600）、落盘，再改名盖过去。任何一步断掉，旧文件都还是完整的。
    private func atomicWrite(_ data: Data, to url: URL) throws {
        func failure() -> POSIXError { POSIXError(.init(rawValue: errno) ?? .EIO) }
        let temporary = url.deletingLastPathComponent().appendingPathComponent(Self.temporaryPrefix + UUID().uuidString)
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw failure() }
        do {
            defer { close(fd) }
            try data.withUnsafeBytes { buffer in
                var rest = buffer[...]
                while !rest.isEmpty {
                    let n = Darwin.write(fd, UnsafeRawBufferPointer(rebasing: rest).baseAddress, rest.count)
                    if n < 0, errno == EINTR { continue }
                    guard n > 0 else { throw failure() }
                    rest = rest.dropFirst(n)
                }
            }
            // 保证内容先于改名落盘；不支持的文件系统退回 fsync
            if fcntl(fd, F_BARRIERFSYNC) != 0, fsync(fd) != 0 { throw failure() }
            guard rename(temporary.path, url.path) == 0 else { throw failure() }
        } catch {
            unlink(temporary.path)
            throw error
        }
    }

    private static func stamp(_ url: URL) -> FileStamp? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return FileStamp(size: info.st_size, modified: Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec))
    }
}

/// 并行填一个数组：每个下标只由一个线程写
final class UnsafeResults<T>: @unchecked Sendable {
    private let buffer: UnsafeMutableBufferPointer<T>

    init(count: Int, initial: T) {
        buffer = .allocate(capacity: count)
        buffer.initialize(repeating: initial)
    }

    deinit {
        buffer.deinitialize()
        buffer.deallocate()
    }

    subscript(i: Int) -> T {
        get { buffer[i] }
        set { buffer[i] = newValue }
    }

    var values: [T] { Array(buffer) }
}

enum LegacyHistory {
    static func conversation(_ item: HistoryItem) -> Conversation {
        let date = Date(timeIntervalSince1970: item.createdAt)
        let question = item.question.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = item.contextPreview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let note = item.hasImage ? "（当时带了一张图片，旧版没有保存）" : ""
        // 旧版没记是不是快捷指令：有上下文、问题又很短的，基本就是
        let isCommand = !context.isEmpty && question.count <= 12
        // 指令名另外显示成标签，气泡里只放原文
        let shown = [isCommand ? "" : question, context, note].filter { !$0.isEmpty }.joined(separator: "\n\n")

        var conversation = Conversation(
            // 固定的 id：万一导入到一半退出，下次再导也不会重复
            id: "legacy-" + item.id, createdAt: date, updatedAt: date,
            messages: [
                ChatMessage(id: "legacy-\(item.id)-q", role: .user, text: PromptBuilder.compose(
                    command: QuickCommand(id: "", label: "", prompt: question, autoWebSearch: false), body: context),
                    displayText: shown, commandLabel: isCommand ? question : nil, createdAt: date),
                ChatMessage(id: "legacy-\(item.id)-a", role: .assistant, text: item.answer, modelName: item.modelName, createdAt: date)
            ]
        )
        conversation.title = ConversationText.title(for: conversation)
        return conversation
    }
}
