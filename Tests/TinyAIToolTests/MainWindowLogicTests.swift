import AppKit
import Foundation
import SwiftUI
import Testing
@testable import TinyAITool

@Suite struct MainWindowHotkeyTests {
    private let ctrlCmdS = HotkeyConfig(keyCode: 1, modifiers: 4096 | 256, display: "⌃⌘S")

    @Test func duplicateIsFoundOnOtherActionsOnly() {
        var c = AppConfig.makeDefault()
        c.askHotkey = .unassigned
        c.quickAskHotkey = .unassigned
        c.screenshotHotkey = ctrlCmdS
        #expect(HotkeyCheck.duplicate(of: ctrlCmdS, for: .askSelection, in: c) == .screenshot)
        #expect(HotkeyCheck.duplicate(of: ctrlCmdS, for: .togglePanel, in: c) == .screenshot)
        // 给自己重录一遍同样的不算重复
        #expect(HotkeyCheck.duplicate(of: ctrlCmdS, for: .screenshot, in: c) == nil)
    }

    @Test func differentModifiersOrUnassignedAreNotDuplicates() {
        var c = AppConfig.makeDefault()
        c.askHotkey = .unassigned
        c.quickAskHotkey = .unassigned
        c.screenshotHotkey = ctrlCmdS
        #expect(HotkeyCheck.duplicate(of: HotkeyConfig(keyCode: 1, modifiers: 256 | 2048, display: "⌥⌘S"), for: .askSelection, in: c) == nil)
        #expect(HotkeyCheck.duplicate(of: .unassigned, for: .askSelection, in: c) == nil)
    }

    @Test func everydayCombosAreRefused() {
        #expect(HotkeyCheck.everydayUse(of: HotkeyConfig(keyCode: 8, modifiers: 256, display: "⌘C")) == "拷贝")
        #expect(HotkeyCheck.everydayUse(of: HotkeyConfig(keyCode: 8, modifiers: 256 | 4096, display: "⌃⌘C")) == nil)
        #expect(HotkeyCheck.everydayUse(of: HotkeyConfig(keyCode: 49, modifiers: 2048, display: "⌥空格")) == nil)
    }

    @Test func capsSplit() {
        #expect(HotkeyCheck.caps("⌃⌘S") == ["⌃", "⌘", "S"])
        #expect(HotkeyCheck.caps("⌥空格") == ["⌥", "空格"])
        #expect(HotkeyCheck.caps("F5") == ["F5"])
        #expect(HotkeyCheck.caps("⌃⌥") == ["⌃", "⌥"])
        #expect(HotkeyCheck.caps("") == [])
    }
}

@Suite struct MainWindowHistoryTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }

    private func date(_ s: String) -> Date {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    private func item(_ id: String, _ when: String, pinned: Bool = false) -> ConversationSummary {
        ConversationSummary(id: id, title: id, preview: "", modelName: nil, hasImage: false, isPinned: pinned, messageCount: 2, createdAt: date(when), updatedAt: date(when))
    }

    @Test func groupsByDayBoundariesNotByHours() {
        let now = date("2026-03-10 00:30")
        let groups = HistoryGroup.make([
            item("刚过零点", "2026-03-10 00:05"),
            item("昨晚", "2026-03-09 23:55"),
            item("昨天零点", "2026-03-09 00:00"),
            item("前天", "2026-03-08 23:59"),
            item("第七天", "2026-03-03 00:00"),
            item("第八天", "2026-03-02 23:59"),
            item("钉住的旧对话", "2025-01-01 12:00", pinned: true)
        ], now: now, calendar: calendar)
        #expect(groups.map(\.kind) == [.pinned, .today, .yesterday, .week, .earlier])
        #expect(groups.map { $0.items.map(\.id) } == [["钉住的旧对话"], ["刚过零点"], ["昨晚", "昨天零点"], ["前天", "第七天"], ["第八天"]])
    }

    @Test func newestFirstAndNoEmptyGroups() {
        let groups = HistoryGroup.make([item("早", "2026-03-10 08:00"), item("晚", "2026-03-10 20:00")], now: date("2026-03-10 21:00"), calendar: calendar)
        #expect(groups.count == 1)
        #expect(groups[0].items.map(\.id) == ["晚", "早"])
        #expect(HistoryGroup.make([], now: date("2026-03-10 21:00"), calendar: calendar).isEmpty)
    }

    @Test func timeLabels() {
        let now = date("2026-03-10 21:00")
        func label(_ s: String) -> String { HistoryGroup.timeLabel(date(s), now: now, calendar: calendar) }
        #expect(label("2026-03-10 08:05") == "08:05")
        #expect(label("2026-03-09 23:10") == "23:10")
        #expect(label("2026-03-06 09:00") == "周五 09:00")
        #expect(label("2026-02-01 09:00") == "2月1日")
        #expect(label("2025-12-31 09:00") == "2025年12月31日")
    }

    @Test func transcriptReadsLikeAConversation() {
        let c = Conversation(id: "c", title: "", createdAt: .now, updatedAt: .now, isPinned: false, messages: [
            ChatMessage(role: .user, text: "问题"),
            ChatMessage(role: .assistant, text: "回答", sources: [CitationSource(title: "来源一", url: "https://example.com")])
        ])
        #expect(c.displayTitle == "没有标题的对话")
        #expect(c.transcript == "问：问题\n\n答：回答\n\n来源：\n- 来源一 https://example.com")
    }
}

@MainActor
@Suite(.serialized) struct MainWindowSaveTests {
    @Test func debouncedSaveWaitsForPause() async throws {
        let saver = DebouncedSaver()
        var saved: [String] = []
        saver.schedule(after: .milliseconds(60)) { saved.append("a") }
        saver.schedule(after: .milliseconds(60)) { saved.append("ab") }
        #expect(saved.isEmpty)
        #expect(saver.isPending)
        for _ in 0..<100 where saved.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(saved == ["ab"])
        #expect(!saver.isPending)
    }

    @Test func leavingThePageSavesRightAway() {
        let one = DebouncedSaver(), two = DebouncedSaver(), dropped = DebouncedSaver()
        var saved: Set<String> = []
        one.schedule(after: .seconds(30)) { saved.insert("one") }
        two.schedule(after: .seconds(30)) { saved.insert("two") }
        dropped.schedule(after: .seconds(30)) { saved.insert("dropped") }
        dropped.cancel()
        PendingSaves.shared.flush()
        #expect(saved == ["one", "two"])
        // 存过就不再存第二遍
        saved = []
        PendingSaves.shared.flush()
        #expect(saved.isEmpty)
    }
}

@MainActor
@Suite struct MainWindowReorderTests {
    private let order = ["a", "b", "c"]
    /// 三块高 40、间隔 10
    private var frames: [String: CGRect] {
        Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, CGRect(x: 0, y: CGFloat($0) * 50, width: 100, height: 40)) })
    }

    @Test func neighborsMakeRoomAfterCrossingTheirMiddle() {
        let r = ReorderState<String>()
        r.begin("a", order: order, frames: frames, axis: .vertical, spacing: 10)
        r.update(45)
        #expect(r.target == 0)
        #expect(r.shift("b") == 0)
        r.update(55)
        #expect(r.target == 1)
        #expect(r.shift("a") == 55)
        #expect(r.shift("b") == -50)
        #expect(r.shift("c") == 0)
        r.update(500)
        #expect(r.target == 2)
        #expect(r.shift("c") == -50)
    }

    @Test func draggingUpMovesOthersDown() {
        let r = ReorderState<String>()
        r.begin("c", order: order, frames: frames, axis: .vertical, spacing: 10)
        r.update(-120)
        #expect(r.target == 0)
        #expect(r.shift("a") == 50)
        #expect(r.shift("b") == 50)
    }
}

@MainActor
@Suite struct MainWindowColorTests {
    /// 小字用的蓝和绿，压在浅色、深色的卡片底上都要看得清
    @Test func smallInkIsReadable() {
        for (name, dark) in [(NSAppearance.Name.aqua, false), (.darkAqua, true)] {
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                let paper = NSColor(hex: dark ? 0x3F4854 : 0xE6E9E6)
                for ink in [Theme.accentInk, Theme.goodInk] {
                    #expect(contrast(NSColor(ink), paper) >= 4.5, "\(name.rawValue)")
                }
            }
        }
    }

    private func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        func lum(_ c: NSColor) -> Double {
            let s = c.usingColorSpace(.sRGB)!
            func f(_ v: CGFloat) -> Double { v <= 0.03928 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
            return 0.2126 * f(s.redComponent) + 0.7152 * f(s.greenComponent) + 0.0722 * f(s.blueComponent)
        }
        let l = [lum(a), lum(b)].sorted()
        return (l[1] + 0.05) / (l[0] + 0.05)
    }
}

@MainActor @Suite struct HistoryModelTests {
    private let store: ConversationStore
    private let model: HistoryModel

    init() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tinyai-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = ConversationStore(directory: dir)
        for id in ["a", "b"] {
            store.save(Conversation(id: id, title: id, messages: [ChatMessage(role: .user, text: "问" + id), ChatMessage(role: .assistant, text: "答" + id)]))
        }
        model = HistoryModel(store: store)
    }

    @Test func detailFollowsChangesMadeElsewhere() {
        model.select("a")
        let before = model.selectedSummary
        var c = store.load(id: "a")!
        c.messages.append(ChatMessage(role: .user, text: "再问"))
        c.updatedAt = Date().addingTimeInterval(5)
        store.save(c)
        #expect(model.selectedSummary != before)
        model.followStore()
        #expect(model.conversation?.messages.last?.text == "再问")
        store.delete(id: "a")
        #expect(model.selectedSummary == nil)
        model.followStore()
        #expect(model.selectedID == "b" && model.conversation?.id == "b")
    }

    @Test func switchingWhileRenamingSavesTitle() {
        model.select("a")
        model.isRenaming = true
        model.newTitle = "新名字"
        model.select("b")
        #expect(!model.isRenaming && model.selectedID == "b" && model.conversation?.id == "b")
        #expect(store.load(id: "a")?.title == "新名字" && store.load(id: "b")?.title == "b")
    }
}

@MainActor @Suite struct ModelFetchTests {
    /// 列表只对拿它时的接口和 Key 有效；换模型不影响
    @Test func listBelongsToItsProvider() {
        let probes = ProfileProbeModel()
        var p = ProfileOps.make(ProviderPreset.find("openai")!, existing: [])
        p.apiKey = "k"
        probes.fakeFetched(p)
        #expect(probes.fetch(for: p) != nil)
        p.model = "别的模型"
        #expect(probes.fetch(for: p) != nil)
        #expect(probes.fetch(for: ProfileOps.apply(ProviderPreset.find("deepseek")!, to: p)) == nil)
    }
}

@Suite struct CitationSourceTests {
    @Test(arguments: [("https://a.com", true), ("HTTP://a.com", true), ("file:///etc/hosts", false), ("myapp://x", false), ("", false)])
    func onlyWebPagesOpen(url: String, ok: Bool) {
        #expect((CitationSource(title: "", url: url).webURL != nil) == ok)
    }
}
