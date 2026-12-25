import AppKit
import CryptoKit
import Observation
import ServiceManagement

// 主界面要用到的几样系统状态，各包一层：演示模式下全部是假的，绝不碰真的权限、登录项和网络。

// MARK: - 权限

/// 平时照搬 `PermissionCenter`；演示时用自己的一份假状态。
@MainActor
@Observable
final class PermissionModel {
    static let shared = PermissionModel()

    private var fakeGranted: Set<PermissionKind> = []
    private var fakeRequested: Set<PermissionKind> = []
    @ObservationIgnored private var watchingBy: Set<String> = []

    var granted: Set<PermissionKind> { AppEnvironment.isDemo ? fakeGranted : PermissionCenter.shared.granted }
    var requested: Set<PermissionKind> { AppEnvironment.isDemo ? fakeRequested : PermissionCenter.shared.requested }

    func has(_ kind: PermissionKind) -> Bool { granted.contains(kind) }
    var allGranted: Bool { PermissionKind.allCases.allSatisfy(granted.contains) }
    /// 屏幕录制的开关打开后，要重启这个 App 才算数
    func needsRelaunch(_ kind: PermissionKind) -> Bool { kind == .screenCapture && requested.contains(kind) && !has(kind) }

    func request(_ kind: PermissionKind) {
        guard !AppEnvironment.isDemo else { fakeRequested.insert(kind); return }
        PermissionCenter.shared.request(kind)
    }

    /// 从「开始」页点的重启，回来还接着那一页做；从小窗点的不用
    static let resumeKey = "MainWindow.resumeStartPage"

    func relaunch(resumingStartPage: Bool = false) {
        guard !AppEnvironment.isDemo else { return }
        PendingSaves.shared.flush()
        if resumingStartPage { UserDefaults.standard.set(true, forKey: Self.resumeKey) }
        AppRelauncher.relaunch()
    }

    func setWatching(_ on: Bool, by who: String) {
        guard !AppEnvironment.isDemo, on != watchingBy.contains(who) else { return }
        if on {
            watchingBy.insert(who)
            PermissionCenter.shared.beginWatching()
        } else {
            watchingBy.remove(who)
            PermissionCenter.shared.endWatching()
        }
    }

    // 只给演示用
    func fake(granted: Set<PermissionKind>, requested: Set<PermissionKind> = []) {
        fakeGranted = granted
        fakeRequested = requested
    }
}

// MARK: - 开机启动

@MainActor
@Observable
final class LoginItemModel {
    enum State: Equatable { case off, on, needsApproval }

    private(set) var state: State = .off
    private(set) var problem: String?

    func refresh() {
        guard !AppEnvironment.isDemo, !AppEnvironment.isRunningTests else { return }
        switch SMAppService.mainApp.status {
        case .enabled: state = .on
        case .requiresApproval: state = .needsApproval
        default: state = .off
        }
    }

    func set(_ on: Bool) {
        problem = nil
        guard !AppEnvironment.isDemo, !AppEnvironment.isRunningTests else { state = on ? .on : .off; return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("TinyAITool: 登录项设置失败 \(error)")
            problem = Bundle.main.bundlePath.hasPrefix("/Applications/")
                ? "系统没让设置成功，可以到 系统设置 → 通用 → 登录项 里手动添加"
                : "要先把 TinyAITool 放进「应用程序」文件夹"
        }
        refresh()
        if state != .off { problem = nil }
    }

    func openSettings() {
        guard !AppEnvironment.isDemo else { return }
        SMAppService.openSystemSettingsLoginItems()
    }

    func fake(_ s: State, problem: String? = nil) { state = s; self.problem = problem }
}

// MARK: - 测试连接、拉取模型

@MainActor
@Observable
final class ProfileProbeModel {
    enum Test: Equatable { case running, ok(ms: Int), failed(String) }
    enum Fetch: Equatable { case running, done([String]), failed(String, fallback: [String]) }

    private(set) var tests: [String: Test] = [:]
    private var fetches: [String: Fetch] = [:]
    /// 列表是从哪个接口、用哪个 Key 拿的；换了就不算数
    private var fetchedWith: [String: String] = [:]
    @ObservationIgnored private var fetchTasks: [String: Task<Void, Never>] = [:]
    /// 结果是在什么设置下测出来的；设置一改，旧结果就不算数
    private var testedWith: [String: String] = [:]
    /// 连通过的设置（只存摘要，不含 Key），下次打开还记得
    private var passed: Set<String>
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let remembers = !AppEnvironment.isDemo && !AppEnvironment.isRunningTests
    @ObservationIgnored private let key = "MainWindow.passedConnections"

    init() {
        passed = remembers ? Set(UserDefaults.standard.stringArray(forKey: key) ?? []) : []
    }

    static func fingerprint(_ p: APIProfile) -> String {
        let parts = [p.provider.rawValue, p.baseURL, p.model, p.apiKey, p.vertexProject ?? "", p.vertexRegion ?? "", p.vertexAuthMode ?? ""]
        return SHA256.hash(data: Data(parts.joined(separator: "\u{1}").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func test(for p: APIProfile) -> Test? {
        guard let t = tests[p.id], testedWith[p.id] == Self.fingerprint(p) else { return nil }
        return t
    }

    func hasPassed(_ p: APIProfile) -> Bool { passed.contains(Self.fingerprint(p)) }

    func runTest(_ p: APIProfile) {
        let print = Self.fingerprint(p)
        tasks[p.id]?.cancel()
        tests[p.id] = .running
        testedWith[p.id] = print
        tasks[p.id] = Task {
            let r: (ok: Bool, latencyMs: Int, message: String)
            if AppEnvironment.isDemo {
                try? await Task.sleep(for: .seconds(1.1))
                r = p.apiKey.contains("bad") ? (false, 212, "API Key 不对或者已经失效，请重新填写。") : (true, 486, "")
            } else {
                r = await AIClient.shared.testConnection(profile: p)
            }
            guard !Task.isCancelled, testedWith[p.id] == print else { return }
            tests[p.id] = r.ok ? .ok(ms: r.latencyMs) : .failed(r.message)
            if r.ok { passed.insert(print) } else { passed.remove(print) }
            if remembers { UserDefaults.standard.set(Array(passed.prefix(24)), forKey: key) }
        }
    }

    private static func fetchPrint(_ p: APIProfile) -> String {
        var p = p
        p.model = "" // 选别的模型不影响列表
        return fingerprint(p)
    }

    func fetch(for p: APIProfile) -> Fetch? {
        guard let f = fetches[p.id], fetchedWith[p.id] == Self.fetchPrint(p) else { return nil }
        return f
    }

    func runFetch(_ p: APIProfile) {
        fetchTasks[p.id]?.cancel()
        fetches[p.id] = .running
        fetchedWith[p.id] = Self.fetchPrint(p)
        fetchTasks[p.id] = Task {
            let r: (ok: Bool, models: [String], message: String)
            if AppEnvironment.isDemo {
                try? await Task.sleep(for: .seconds(0.9))
                r = (true, Self.demoModels, "")
            } else {
                r = await AIClient.shared.fetchModels(profile: p)
            }
            guard !Task.isCancelled else { return }
            fetches[p.id] = r.ok ? .done(r.models) : .failed(r.message, fallback: r.models)
        }
    }

    func forget(_ id: String) {
        tasks[id]?.cancel()
        fetchTasks[id]?.cancel()
        tests[id] = nil
        fetches[id] = nil
        fetchedWith[id] = nil
        testedWith[id] = nil
    }

    // 只给演示用
    func fakePassed(_ p: APIProfile, ms: Int? = nil) {
        passed.insert(Self.fingerprint(p))
        if let ms { tests[p.id] = .ok(ms: ms); testedWith[p.id] = Self.fingerprint(p) }
    }

    func fakeFailed(_ p: APIProfile, _ why: String) {
        tests[p.id] = .failed(why)
        testedWith[p.id] = Self.fingerprint(p)
    }

    func fakeFetched(_ p: APIProfile) {
        fetches[p.id] = .done(Self.demoModels)
        fetchedWith[p.id] = Self.fetchPrint(p)
    }

    private static let demoModels = [
        "gemini-2.0-flash", "gemini-2.0-flash-lite", "gemini-2.5-flash", "gemini-2.5-flash-image", "gemini-2.5-flash-lite",
        "gemini-2.5-pro", "gemini-3-flash-preview", "gemini-3-pro-image-preview", "gemini-3-pro-preview", "gemini-3.5-flash-lite",
        "gemini-3.8-flash", "gemini-flash-latest", "gemini-pro-latest", "gemma-3-12b-it", "gemma-3-27b-it"
    ]
}

// MARK: - 历史

@MainActor
@Observable
final class HistoryModel {
    var query = "" { didSet { if query != oldValue { scheduleSearch() } } }
    /// nil = 没在搜
    private(set) var results: [ConversationSummary]?
    private(set) var selectedID: String?
    private(set) var conversation: Conversation?
    var isRenaming = false { didSet { if isRenaming, !oldValue { newTitle = conversation?.displayTitle ?? "" } } }
    /// 正在改的标题
    var newTitle = ""
    /// 点过左边的列表后，上下键归列表用；点侧栏就还回去
    var listHasKeys = false
    /// ⌘F：把光标放进搜索框
    var wantsSearchFocus = false

    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private let store: ConversationStore

    init(store: ConversationStore? = nil) { self.store = store ?? .shared }

    /// 选中那段对话在列表里的样子；浮窗里接着问、改名、删除都会让它变
    var selectedSummary: ConversationSummary? { store.summaries.first { $0.id == selectedID } }

    var total: Int { store.summaries.count }
    var groups: [HistoryGroup] { HistoryGroup.make(results ?? store.summaries) }
    private var ordered: [ConversationSummary] { groups.flatMap(\.items) }

    /// 别处改了选中的这段：右边跟着换；删掉了就选下一段
    func followStore() {
        guard let id = selectedID else { return }
        if selectedSummary != nil {
            refreshAfterChange(id)
        } else {
            results?.removeAll { $0.id == id }
            select(ordered.first?.id)
        }
    }

    /// 存下正在改的标题。失焦、回车、换到别的对话都走这里
    func commitRename() {
        guard isRenaming else { return }
        isRenaming = false
        if let c = conversation, newTitle != c.displayTitle { rename(newTitle, c.id) }
    }

    func refresh() {
        if !query.isEmpty { scheduleSearch() }
        if let id = selectedID, store.summaries.contains(where: { $0.id == id }) {
            conversation = store.load(id: id)
        } else {
            select(ordered.first?.id)
        }
    }

    func select(_ id: String?) {
        guard id != selectedID || conversation == nil else { return }
        PendingSaves.shared.flush()
        commitRename()
        selectedID = id
        conversation = id.flatMap { store.load(id: $0) }
    }

    func move(_ delta: Int) {
        let list = ordered
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.id == selectedID } ?? (delta > 0 ? -1 : list.count)
        let j = min(max(i + delta, 0), list.count - 1)
        select(list[j].id)
    }

    /// 停手 150ms 再搜，中间打的字不触发
    private func scheduleSearch() {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            results = nil
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let found = await store.search(q)
            guard !Task.isCancelled else { return }
            results = found
            if !found.contains(where: { $0.id == selectedID }) { select(groups.first?.items.first?.id) }
        }
    }

    func setPinned(_ pinned: Bool, _ id: String) {
        store.setPinned(pinned, id: id)
        refreshAfterChange(id)
    }

    func rename(_ title: String, _ id: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        store.rename(t, id: id)
        refreshAfterChange(id)
    }

    func remove(_ id: String) -> Conversation? {
        guard let gone = store.load(id: id) else { return nil }
        let list = ordered
        let i = list.firstIndex { $0.id == id }
        store.delete(id: id)
        ImagePreviewFiles.clear()
        results?.removeAll { $0.id == id }
        if selectedID == id {
            let rest = ordered
            select(i.flatMap { rest.isEmpty ? nil : rest[min($0, rest.count - 1)].id })
        }
        return gone
    }

    func restore(_ c: Conversation) {
        store.save(c)
        if !query.isEmpty { scheduleSearch() }
        select(c.id)
    }

    var hasLegacyFile: Bool { store.hasLegacyFile }

    func removeAll() {
        store.deleteAll()
        ImagePreviewFiles.clear()
        query = ""
        results = nil
        select(nil)
    }

    // 只给演示用
    func fakeNoResults(_ q: String) {
        query = q
        searchTask?.cancel()
        results = []
        select(nil)
    }

    private func refreshAfterChange(_ id: String) {
        if var list = results, let i = list.firstIndex(where: { $0.id == id }), let fresh = store.summaries.first(where: { $0.id == id }) {
            list[i] = fresh
            results = list
        }
        if selectedID == id { conversation = store.load(id: id) }
    }
}
