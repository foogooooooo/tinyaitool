import Foundation
import Observation
import Testing
@testable import TinyAITool

@MainActor
@Suite(.timeLimit(.minutes(1))) final class ConversationStoreTests {
    private let directory = Sample.tempDirectory()

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func path(_ name: String) -> String { directory.appendingPathComponent(name).path }
    private func files(_ name: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path(name))) ?? []).sorted()
    }
    private func permissions(_ name: String) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: path(name))[.posixPermissions] as? Int)
    }

    /// `age`：多少秒之前更新的
    private func conversation(_ id: String, _ question: String = "问题", _ answer: String = "回答", age: Double = 0,
                              images: [ImageAttachment] = []) -> Conversation {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000 - age)
        return Conversation(id: id, createdAt: date, updatedAt: date, messages: [
            ChatMessage(id: id + "-q", role: .user, text: question, images: images, createdAt: date),
            ChatMessage(id: id + "-a", role: .assistant, text: answer, modelName: "模型", createdAt: date)
        ])
    }

    // MARK: 存取

    @Test func everythingSurvivesARestart() throws {
        let store = ConversationStore(directory: directory)
        var c = conversation("c1", images: [Sample.image("i1", bytes: 99)])
        c.title = "名字"
        c.createdAt = Date(timeIntervalSinceReferenceDate: 812_345_678.123_456_7)
        c.messages[0].displayText = "显示的"
        c.messages[0].commandLabel = "翻译"
        c.messages[1].sources = [CitationSource(title: "t", url: "https://a.com")]
        c.messages.append(ChatMessage(id: "stop", role: .assistant, text: "半", status: .stopped))
        c.messages.append(ChatMessage(id: "fail", role: .assistant, text: "", status:
            .failed(ChatFailure(message: "坏了", detail: "原文", recovery: .openModelSettings))))
        store.save(c)
        #expect(store.load(id: "c1") == c)
        store.flush()

        let again = ConversationStore(directory: directory)
        #expect(again.load(id: "c1") == c)
        #expect(again.summaries == store.summaries)
        #expect(again.load(id: "没有") == nil)

        #expect(files("conversations") == ["c1.json"])
        #expect(files("images") == ["i1.png"])
        let json = try String(contentsOfFile: path("conversations/c1.json"), encoding: .utf8)
        #expect(!json.contains(Sample.image("i1", bytes: 99).data.base64EncodedString()))
        #expect(try permissions("conversations") == 0o700 && permissions("images") == 0o700)
        for file in ["conversations/c1.json", "images/i1.png", "index.json"] { #expect(try permissions(file) == 0o600) }
    }

    @Test func unfinishedAnswersDoNotLookLikeTheyAreStillRunning() {
        let store = ConversationStore(directory: directory)
        var c = conversation("c1")
        c.messages[1].status = .streaming
        c.messages.append(ChatMessage(id: "w", role: .assistant, text: "", status: .waiting))
        store.save(c)
        #expect(store.load(id: "c1")?.messages[1].status == .streaming)
        store.flush()
        let loaded = ConversationStore(directory: directory).load(id: "c1")
        #expect(loaded?.messages[1].status == .stopped)
        guard case .failed(let failure)? = loaded?.messages[2].status else { Issue.record("应该是失败"); return }
        #expect(failure.recovery == .retry)
    }

    @Test func strangeIDsStayInsideTheDirectory() {
        let store = ConversationStore(directory: directory)
        for id in ["../../escape", "a/b", "", "中文 id", String(repeating: "x", count: 300)] {
            store.save(conversation(id, images: [Sample.image("../" + id)]))
        }
        store.flush()
        #expect(files("conversations").count == 5 && files("images").count == 5)
        #expect(ConversationStore(directory: directory).load(id: "../../escape")?.messages.first?.images.count == 1)
    }

    // MARK: 写盘

    @Test func burstOfSavesIsWrittenOnceByFlush() throws {
        let store = ConversationStore(directory: directory)
        for i in 0..<300 {
            var c = conversation("c\(i % 3)", "问", String(repeating: "字", count: i))
            c.messages[1].status = .streaming
            store.save(c)
        }
        // 还没到半秒，什么都没写
        #expect(files("conversations").isEmpty)
        store.flush()
        let again = ConversationStore(directory: directory)
        #expect(again.load(id: "c2")?.messages[1].text.count == 299)
        #expect(again.summaries.count == 3)
    }

    @Test func savesReachDiskOnTheirOwn() async throws {
        let store = ConversationStore(directory: directory)
        store.save(conversation("c1"))
        try await waitUntil { files("conversations") == ["c1.json"] }
    }

    @Test func flushAlsoWaitsForWritesAlreadyQueued() async throws {
        let store = ConversationStore(directory: directory)
        let big = Sample.image("big", bytes: 20_000_000)
        store.save(conversation("c1", images: [big]))
        try await Task.sleep(for: .milliseconds(520))
        store.save(conversation("c1", "问题", "最新", images: [big]))
        store.flush()
        #expect(ConversationStore(directory: directory).load(id: "c1")?.messages[1].text == "最新")
    }

    @Test func failedWriteKeepsDataAndIsRetried() throws {
        let store = ConversationStore(directory: directory)
        store.save(conversation("c1", "问", "旧"))
        store.flush()
        // 图片目录变成一个文件，图片肯定写不进去
        try FileManager.default.removeItem(atPath: path("images"))
        try Data("x".utf8).write(to: directory.appendingPathComponent("images"))
        store.save(conversation("c1", "问", "新", images: [Sample.image("i")]))
        for i in 0..<10 { store.save(conversation("other\(i)")) }
        store.flush()
        #expect(ConversationStore(directory: directory).load(id: "c1")?.messages[1].text == "旧")
        #expect(store.load(id: "c1")?.messages[1].text == "新")

        try FileManager.default.removeItem(atPath: path("images"))
        store.flush()
        #expect(ConversationStore(directory: directory).load(id: "c1")?.messages.first?.images.count == 1)
    }

    @Test func crashInTheMiddleOfAWriteLeavesOldDataAlone() throws {
        ConversationStore(directory: directory).with {
            $0.save(conversation("c1"))
            $0.flush()
        }
        // 写到一半崩溃 = 留下一个残缺的临时文件
        try Data("{\"id\":\"c1\",\"mess".utf8).write(to: directory.appendingPathComponent("conversations/.tmp-1"))
        let again = ConversationStore(directory: directory)
        #expect(again.summaries.map(\.id) == ["c1"])
        #expect(again.load(id: "c1")?.messages.count == 2)
        again.removeOrphanImages()
        again.flush()
        #expect(files("conversations") == ["c1.json"])
    }

    // MARK: 索引

    @Test(arguments: ["missing", "broken", "outdated"]) func indexIsRebuilt(how: String) throws {
        let store = ConversationStore(directory: directory)
        store.save(conversation("a", age: 10))
        store.save(conversation("b", age: 5))
        store.rename("自己起的", id: "a")
        store.setPinned(true, id: "a")
        store.flush()
        let index = directory.appendingPathComponent("index.json")
        switch how {
        case "missing": try FileManager.default.removeItem(at: index)
        case "broken": try Data("[[[".utf8).write(to: index)
        default:
            // 索引写完之后，对话又变了、多了、少了
            let old = try Data(contentsOf: index)
            store.save(conversation("b", "改过的问题", "改过的回答，更长一些", age: 1))
            store.save(conversation("c", age: 20))
            store.flush()
            try old.write(to: index)
        }
        let again = ConversationStore(directory: directory)
        #expect(again.summaries == store.summaries)
        again.save(conversation("a", age: 10))
        #expect(again.summaries.first?.title == "自己起的")
    }

    @Test func indexEntriesWithoutFilesDisappear() throws {
        let store = ConversationStore(directory: directory)
        store.save(conversation("a"))
        store.save(conversation("b"))
        store.flush()
        try FileManager.default.removeItem(atPath: path("conversations/a.json"))
        #expect(ConversationStore(directory: directory).summaries.map(\.id) == ["b"])
        // 运行途中文件没了
        for i in 0..<6 { store.save(conversation("x\(i)")) }
        store.flush()
        #expect(store.load(id: "a") == nil)
        #expect(!store.summaries.contains { $0.id == "a" })
    }

    @Test func damagedConversationIsSetAsideNotDeleted() throws {
        let store = ConversationStore(directory: directory)
        store.save(conversation("good"))
        store.save(conversation("bad", images: [Sample.image("precious")]))
        store.flush()
        try Data("{ 坏".utf8).write(to: directory.appendingPathComponent("conversations/bad.json"))
        let again = ConversationStore(directory: directory)
        #expect(again.summaries.map(\.id) == ["good"])
        #expect(files("conversations") == ["bad.json.damaged", "good.json"])
        // 坏文件引用的图片说不准还有用，不清理
        again.removeOrphanImages()
        again.flush()
        #expect(files("images") == ["precious.png"])
    }

    // MARK: 摘要、标题、排序

    @Test func pinnedFirstThenNewest() {
        let store = ConversationStore(directory: directory)
        for (id, age) in [("old", 30.0), ("new", 1), ("mid", 15)] { store.save(conversation(id, age: age)) }
        #expect(store.summaries.map(\.id) == ["new", "mid", "old"])
        store.setPinned(true, id: "old")
        #expect(store.summaries.map(\.id) == ["old", "new", "mid"])
        // 拿着旧副本的人再保存，不会把钉住弄丢
        store.save(conversation("old", age: 30))
        #expect(store.summaries.first?.isPinned == true && store.load(id: "old")?.isPinned == true)
        store.setPinned(false, id: "old")
        store.save(conversation("mid", age: 0))
        #expect(store.summaries.map(\.id) == ["mid", "new", "old"])
    }

    @Test func pinAndRenameOfUnloadedConversationsPersist() {
        ConversationStore(directory: directory).with {
            $0.save(conversation("c1", images: [Sample.image("i")]))
            $0.flush()
        }
        ConversationStore(directory: directory).with {
            $0.setPinned(true, id: "c1")
            $0.rename("  新\n名字 ", id: "c1")
            #expect($0.load(id: "c1")?.title == "新 名字")
            $0.flush()
        }
        let again = ConversationStore(directory: directory)
        #expect(again.summaries.first?.title == "新 名字" && again.summaries.first?.isPinned == true)
        #expect(again.load(id: "c1")?.messages.first?.images.first?.data == Sample.image("i").data)
        // 对话文件自己也记着，不只是索引
        try? FileManager.default.removeItem(atPath: path("index.json"))
        #expect(ConversationStore(directory: directory).summaries.first?.title == "新 名字")
    }

    @Test func titleIsAutomaticUntilRenamed() {
        let store = ConversationStore(directory: directory)
        func title(_ c: Conversation) -> String { store.save(c); return store.summaries.first { $0.id == c.id }?.title ?? "" }
        #expect(title(conversation("a", "\n  怎么   安装\nSwift？")) == "怎么 安装")
        #expect(title(conversation("b", String(repeating: "长", count: 60))) == String(repeating: "长", count: 23) + "…")
        #expect(title(conversation("c", "", images: [Sample.image("x")])) == "图片提问")
        #expect(title(conversation("d", "```swift\nlet a = 1\n```")) == "let a = 1")
        var command = conversation("e", "请翻译……")
        command.messages[0].displayText = "翻译一下\nhello world"
        command.messages[0].commandLabel = "翻译一下"
        #expect(title(command) == "翻译一下：hello world")

        store.rename("我的", id: "a")
        #expect(title(conversation("a", "换了问题")) == "我的")
        var stale = conversation("a")
        stale.title = "怎么 安装"
        #expect(title(stale) == "我的")
        store.rename(" ", id: "a")
        #expect(store.summaries.first { $0.id == "a" }?.title == "问题")
    }

    @Test func previewIsPlainText() {
        let markdown = """
        ## 标题

        **重点** 是 `code`，看 [文档](https://a.com "x") 和 ![图](b.png)。
        > 引用 *斜体* 2 * 3 * 4 snake_case_name
        - [x] 做完
        1. 第一
        | 列 | 值 |
        |---|---|
        ---
        ```swift
        let a = 1
        ```
        """
        #expect(ConversationText.preview(markdown)
            == "标题 重点 是 code，看 文档 和 图。 引用 斜体 2 * 3 * 4 snake_case_name 做完 第一 列 值 let a = 1")
        #expect(ConversationText.preview(String(repeating: "字", count: 5000)).count == 120)

        let store = ConversationStore(directory: directory)
        var c = conversation("a", "问", "第一答")
        c.messages.append(ChatMessage(role: .assistant, text: "", status: .waiting))
        store.save(c)
        #expect(store.summaries.first?.preview == "第一答")
        #expect(store.summaries.first?.modelName == "模型")
        #expect(store.summaries.first?.messageCount == 3)
    }

    @Test func emptyNewConversationIsNotListed() {
        let store = ConversationStore(directory: directory)
        store.save(Conversation(id: "empty"))
        #expect(store.summaries.isEmpty)
    }

    @Test func savingWithoutVisibleChangeDoesNotNotify() {
        let store = ConversationStore(directory: directory)
        var c = conversation("a", "问", String(repeating: "字", count: 2000))
        store.save(c)
        nonisolated(unsafe) var notified = false
        withObservationTracking { _ = store.summaries } onChange: { notified = true }
        c.messages[1].text += "更多"
        store.save(c)
        #expect(!notified)
        c.messages[1].text = "变了"
        store.save(c)
        #expect(notified)
    }

    // MARK: 删除与撤销

    @Test func deleteRemovesFilesButKeepsSharedImages() {
        let store = ConversationStore(directory: directory)
        store.save(conversation("a", images: [Sample.image("shared"), Sample.image("only-a")]))
        store.save(conversation("b", images: [Sample.image("shared")]))
        store.flush()
        store.delete(id: "a")
        #expect(store.load(id: "a") == nil && store.summaries.map(\.id) == ["b"])
        store.flush()
        #expect(files("conversations") == ["b.json"] && files("images") == ["shared.png"])
    }

    @Test(arguments: [true, false]) func savingADeletedConversationRestoresItCompletely(written: Bool) throws {
        let store = ConversationStore(directory: directory)
        // 手里这份是改名、钉住之前拿到的
        let original = conversation("a", images: [Sample.image("i1", bytes: 5000)])
        store.save(original)
        store.rename("我起的名字", id: "a")
        store.setPinned(true, id: "a")
        store.save(conversation("b"))
        let held = try #require(store.load(id: "a"))
        store.flush()

        store.delete(id: "a")
        if written {
            store.flush()
            #expect(files("images").isEmpty && files("conversations") == ["b.json"])
        }
        store.save(written ? held : original)
        #expect(store.summaries.map(\.id) == ["a", "b"])
        store.flush()
        #expect(files("images") == ["i1.png"])

        let again = ConversationStore(directory: directory)
        #expect(again.load(id: "a") == held)
        #expect(again.summaries.first?.isPinned == true)
        // 自己起的名字撤销后仍然算自己起的
        again.save(conversation("a", "别的问题"))
        #expect(again.summaries.first?.title == "我起的名字")
    }

    /// 内容从磁盘读出来（图片是映射的），删掉文件以后仍然能写回去
    @Test func undoWorksForConversationsLoadedFromDisk() throws {
        ConversationStore(directory: directory).with {
            $0.save(conversation("a", images: [Sample.image("i1", bytes: 3_000_000)]))
            $0.flush()
        }
        let store = ConversationStore(directory: directory)
        let held = try #require(store.load(id: "a"))
        store.delete(id: "a")
        store.flush()
        #expect(files("images").isEmpty)
        store.save(held)
        store.flush()
        #expect(ConversationStore(directory: directory).load(id: "a") == held)
        #expect(held.messages[0].images[0].data == Data(repeating: 7, count: 3_000_000))
    }

    @Test func deleteAllLeavesNothing() {
        let store = ConversationStore(directory: directory)
        for i in 0..<5 { store.save(conversation("c\(i)", images: [Sample.image("i\(i)")])) }
        store.setPinned(true, id: "c1")
        store.flush()
        store.save(conversation("pending", images: [Sample.image("p")]))
        store.deleteAll()
        store.flush()
        #expect(store.summaries.isEmpty)
        #expect(files("conversations").isEmpty && files("images").isEmpty)
        #expect(ConversationStore(directory: directory).summaries.isEmpty)
    }

    @Test func oldestUnpinnedAreDroppedOverTheLimit() {
        let store = ConversationStore(directory: directory)
        store.save(conversation("pinned", age: 99_999))
        store.setPinned(true, id: "pinned")
        store.save(conversation("oldest", age: 50_000, images: [Sample.image("gone")]))
        for i in 0..<ConversationStore.limit { store.save(conversation("c\(i)", age: Double(i))) }
        #expect(store.summaries.count == ConversationStore.limit + 1)
        #expect(store.summaries.first?.id == "pinned")
        #expect(!store.summaries.contains { $0.id == "oldest" })
        // 正在保存的这段就算最旧也不删自己
        store.save(conversation("ancient", age: 70_000))
        #expect(store.summaries.last?.id == "ancient" && store.summaries.count == ConversationStore.limit + 1)
        store.flush()
        #expect(files("images").isEmpty)
        #expect(files("conversations").count == ConversationStore.limit + 1)
    }

    @Test func orphanImagesAreCleaned() throws {
        let store = ConversationStore(directory: directory)
        store.save(conversation("a", images: [Sample.image("used")]))
        store.flush()
        try Data([1]).write(to: directory.appendingPathComponent("images/orphan.png"))
        store.save(conversation("b", images: [Sample.image("just-added")]))
        store.removeOrphanImages()
        store.flush()
        #expect(files("images") == ["just-added.png", "used.png"])
    }

    // MARK: 旧版历史

    @Test func legacyHistoryIsImportedOnce() throws {
        let legacy = """
        [{"id":"h-1","createdAt":1760000000,"question":"翻译一下","answer":"**你好**","contextPreview":"hello there","hasImage":false,"modelName":"Gemini · g"},
         {"id":"坏的一条"},
         {"id":"h-2","createdAt":1760000100.5,"question":"这是什么","answer":"一只猫","hasImage":true,"modelName":"m"}]
        """
        let file = directory.appendingPathComponent("history.json")
        try Data(legacy.utf8).write(to: file)
        let store = ConversationStore(directory: directory)
        #expect(store.summaries.map(\.title) == ["这是什么", "hello there"])
        #expect(store.summaries.last?.preview == "你好")
        let first = try #require(store.load(id: "legacy-h-1"))
        #expect(first.messages.map(\.text) == ["翻译一下\n\n---\nhello there", "**你好**"])
        #expect(first.messages[0].displayText == "hello there" && first.messages[0].commandLabel == "翻译一下")
        #expect(first.createdAt == Date(timeIntervalSince1970: 1_760_000_000))
        #expect(store.load(id: "legacy-h-2")?.messages.first?.displayText?.contains("旧版没有保存") == true)
        store.delete(id: "legacy-h-1")
        store.flush()

        #expect(try String(contentsOf: file, encoding: .utf8) == legacy)
        #expect(ConversationStore(directory: directory).summaries.map(\.id) == ["legacy-h-2"])
    }

    /// 旧文件里还是对话原文，清空后不能留在电脑里，也不能下次启动又导回来
    @Test(arguments: [true, false]) func deleteAllRemovesLegacyFile(markerSurvives: Bool) throws {
        let file = directory.appendingPathComponent("history.json")
        try Data(#"[{"id":"h-1","createdAt":1760000000,"question":"问","answer":"答","hasImage":false,"modelName":"m"}]"#.utf8).write(to: file)
        let store = ConversationStore(directory: directory)
        #expect(store.summaries.count == 1 && store.hasLegacyFile)
        store.flush()
        if !markerSurvives { try FileManager.default.removeItem(at: directory.appendingPathComponent(".history-imported")) }
        store.deleteAll()
        store.flush()
        #expect(!store.hasLegacyFile && !FileManager.default.fileExists(atPath: file.path))
        #expect(ConversationStore(directory: directory).summaries.isEmpty)
    }

    @Test(arguments: ["", "{ 坏", "{}", "[]"]) func badLegacyFileDoesNotMatter(content: String) throws {
        try Data(content.utf8).write(to: directory.appendingPathComponent("history.json"))
        let store = ConversationStore(directory: directory)
        #expect(store.summaries.isEmpty)
        store.save(conversation("a"))
        store.flush()
        #expect(ConversationStore(directory: directory).summaries.count == 1)
    }

    // MARK: 搜索

    @Test func searchRules() async {
        let store = ConversationStore(directory: directory)
        store.save(conversation("a", "Liquid Glass 怎么用", "放进容器里", age: 3))
        store.save(conversation("b", "苹果", "ＡＢＣ 全角，ＳＷＩＦＴ 语言", age: 2))
        store.rename("我的收藏", id: "b")
        var command = conversation("c", "隐藏的指令文字\n\n---\nhello", "你好", age: 1)
        command.messages[0].displayText = "hello"
        command.messages[0].commandLabel = "翻译一下"
        store.save(command)
        store.flush()

        func ids(_ q: String, _ s: ConversationStore) async -> [String] { await s.search(q).map(\.id) }
        for s in [store, ConversationStore(directory: directory)] {
            #expect(await ids("", s) == ["c", "b", "a"])
            #expect(await ids("  ", s) == ["c", "b", "a"])
            #expect(await ids("liquid", s) == ["a"])
            #expect(await ids("ＧＬＡＳＳ　容器", s) == ["a"])
            #expect(await ids("glass 没有", s) == [])
            #expect(await ids("swift", s) == ["b"])
            #expect(await ids("收藏 abc", s) == ["b"])
            #expect(await ids("翻译", s) == ["c"])
            // 用户看不到的指令原文不算
            #expect(await ids("隐藏的指令", s) == [])
        }
        // 刚改的、还没写盘的也搜得到，旧内容搜不到
        store.save(conversation("a", "换成别的", "内容", age: 3))
        #expect(await ids("换成别的", store) == ["a"])
        #expect(await ids("liquid", store) == [])
        store.delete(id: "a")
        #expect(await ids("换成别的", store) == [])
    }

    @Test func cancelledSearchReturnsNothing() async {
        let store = ConversationStore(directory: directory)
        for i in 0..<50 { store.save(conversation("c\(i)", "折射")) }
        let task = Task { await store.search("折射") }
        task.cancel()
        #expect(await task.value.isEmpty)
        #expect(await store.search("折射").count == 50)
    }

    // MARK: 导出

    @Test func markdownExport() throws {
        let store = ConversationStore(directory: directory)
        var c = conversation("a", "看这张图", "## 回答\n内容", images: [Sample.image("i")])
        c.messages[1].sources = [CitationSource(title: "官网 [1]", url: "https://a.com")]
        c.messages.append(ChatMessage(role: .user, text: "指令全文\n\n---\nhello", displayText: "hello", commandLabel: "翻译一下"))
        c.messages.append(ChatMessage(role: .assistant, text: "半截", status: .failed(ChatFailure(message: "断网了。", detail: nil, recovery: .retry))))
        store.save(c)
        let text = try #require(store.exportMarkdown(id: "a"))
        #expect(text.hasPrefix("# 看这张图\n\n> 20"))
        #expect(text.contains("\n\n## 提问\n\n（图片：截图，4 × 3）\n\n看这张图\n\n## 回答（模型）\n\n## 回答\n内容\n\n来源：\n\n1. [官网 \\[1\\]](https://a.com)\n\n"))
        #expect(text.hasSuffix("## 提问（翻译一下）\n\nhello\n\n## 回答\n\n半截\n\n> 没有完成：断网了。\n"))
        #expect(store.exportMarkdown(id: "没有") == nil)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }
}

private extension ConversationStore {
    func with(_ body: (ConversationStore) -> Void) { body(self) }
}

/// 不放在主线程上：别的测试同时在占主线程，会把排队时间也算进来
@Suite struct ConversationSearchSpeedTests {
    @Test func thousandConversationsWithin150ms() async {
        let directory = Sample.tempDirectory()
        let body = String(repeating: "液态玻璃 Liquid Glass 会折射背后的光线，控件浮在内容上面。\n", count: 40)
        let disk = ConversationDisk(root: directory)
        let failed = disk.performAndWait((0..<1000).map { i in
            .write(Conversation(id: "c\(i)", title: "第 \(i) 个问题", messages: [
                ChatMessage(role: .user, text: "第 \(i) 个问题"), ChatMessage(role: .assistant, text: body + "结尾\(i)号")
            ]), hasCustomTitle: false)
        })
        #expect(failed.isEmpty)
        let jobs = (0..<1000).map { ConversationSearch.Job(id: "c\($0)", title: "第 \($0) 个问题", revision: 0, unsaved: nil) }

        // 机器忙的时候单次会抖，取三次里最好的；每次都是全新的，没有缓存
        var cold: [Duration] = [], warm: [Duration] = []
        for _ in 0..<3 {
            let search = ConversationSearch(disk: disk)
            var hits = Set<String>()
            cold.append(await ContinuousClock().measure { hits = await search.matches(ConversationSearch.terms("GLASS 结尾777号"), in: jobs) })
            #expect(hits == ["c777"])
            warm.append(await ContinuousClock().measure { hits = await search.matches(ConversationSearch.terms("折射 问题"), in: jobs) })
            #expect(hits.count == 1000)
        }
        print("搜索 1000 段：第一次 \(cold)，之后 \(warm)")
        #expect(cold.min()! < .milliseconds(150))
        #expect(warm.min()! < .milliseconds(150))
        try? FileManager.default.removeItem(at: directory)
    }
}
