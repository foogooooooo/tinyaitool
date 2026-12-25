import AppKit
import Observation
import SwiftUI

extension MainPage {
    var title: String {
        switch self {
        case .start: "开始"
        case .models: "模型"
        case .shortcuts: "快捷键"
        case .commands: "快捷指令"
        case .history: "历史"
        case .appearance: "外观"
        }
    }

    var symbol: String {
        switch self {
        case .start: "house"
        case .models: "cpu"
        case .shortcuts: "command"
        case .commands: "text.badge.star"
        case .history: "clock"
        case .appearance: "paintpalette"
        }
    }

    var index: Int { Self.allCases.firstIndex(of: self)! }
}

/// 顶部滑进来的一句提示
struct ToastItem: Identifiable {
    enum Tone { case good, plain, bad }
    let id = UUID()
    var text: String
    var symbol: String
    var tone: Tone = .good
    var actionTitle: String?
    var action: (() -> Void)?
}

/// 从某个按钮里长出来的确认框
struct ConfirmRequest: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var confirmTitle: String
    /// 触发它的按钮，在整窗坐标里的位置
    var anchor: CGRect
    var action: () -> Void
}

/// 主界面的全部状态。视图只读它、调它的方法。
@MainActor
@Observable
final class MainWindowModel {
    let actions: AppActions
    let permissions: PermissionModel
    let loginItem = LoginItemModel()
    let probes = ProfileProbeModel()
    let history = HistoryModel()

    private(set) var page: MainPage = .start
    private(set) var isVisible = false
    private(set) var toast: ToastItem?
    var confirm: ConfirmRequest?
    /// 按住 ⌘ 时侧栏显示 ⌘1–⌘6
    var commandHeld = false

    // 模型页
    var editingProfileID: String?
    var isAddingProfile = false
    var isSwitchingProvider = false
    /// 刚新增的那个，直接把光标放进 Key 输入框
    @ObservationIgnored var focusKeyOf: String?
    /// 每个配置在各个服务商下填过的地址和模型，切回来时还给用户
    @ObservationIgnored private var remembered: [String: [String: ProfileOps.Remembered]] = [:]
    private(set) var localLogin = VertexADCStatus(adcExists: false, adcType: nil, detectedProject: nil, adcPath: "")

    // 快捷键页
    /// 变一次就把键盘焦点收回侧栏：打开窗口、换页后输入框不自己抢光标
    private(set) var sidebarFocusRequest = 0
    func focusSidebar() { DispatchQueue.main.async { self.sidebarFocusRequest += 1 } }

    var hotkeyProblem: (action: HotkeyAction, text: String)?
    /// 刚录好的那个，键帽落下来一次
    var hotkeyLanded: (action: HotkeyAction, token: Int)?
    var servicesState: ServicesState = .idle

    // 快捷指令页
    var expandedCommandID: String?
    var focusCommandID: String?

    enum ServicesState { case idle, running, done }

    @ObservationIgnored private var toastTimer: Task<Void, Never>?
    @ObservationIgnored private var toastHovered = false

    init(actions: AppActions, permissions: PermissionModel) {
        self.actions = actions
        self.permissions = permissions
    }

    var config: AppConfig { ConfigStore.shared.config }

    // MARK: 换页

    func go(_ to: MainPage) {
        guard to != page else { return }
        PendingSaves.shared.flush()
        HotkeyRecorder.shared.cancel()
        confirm = nil
        hotkeyProblem = nil
        history.listHasKeys = false
        page = to
        syncWatching()
        if to == .models { refreshLocalLogin() }
        if to == .history { history.refresh() }
        if !history.wantsSearchFocus { focusSidebar() }
    }

    func step(_ delta: Int) {
        let all = MainPage.allCases
        let i = page.index + delta
        guard all.indices.contains(i) else { return }
        go(all[i])
    }

    func windowShown() {
        isVisible = true
        refreshLocalLogin()
        loginItem.refresh()
        history.refresh()
        syncWatching()
    }

    func windowHidden() {
        PendingSaves.shared.flush()
        ImagePreviewFiles.clear()
        HotkeyRecorder.shared.cancel()
        confirm = nil
        commandHeld = false
        isVisible = false
        syncWatching()
    }

    /// 只有正在看用得到权限状态的页面时才盯着，其余时候不留计时器
    private func syncWatching() {
        permissions.setWatching(isVisible && (page == .start || page == .shortcuts), by: "main")
    }

    // MARK: 保存

    /// 改设置。没存上会自动退回，并在顶部说一声。
    @discardableResult
    func mutate(_ change: (inout AppConfig) -> Void) -> Bool {
        let ok = ConfigStore.shared.mutate(change)
        if !ok { show(ToastItem(text: "没存上，已退回原来的设置", symbol: "exclamationmark.triangle", tone: .bad)) }
        return ok
    }

    // MARK: 提示

    func show(_ item: ToastItem) {
        toastTimer?.cancel()
        withAnimation(Motion.resolve(toast == nil ? Motion.popIn : Motion.layout)) { toast = item }
        toastHovered = false
        armToastTimer(item)
    }

    func toast(_ text: String, symbol: String = "checkmark.circle") {
        show(ToastItem(text: text, symbol: symbol))
    }

    func toastWithUndo(_ text: String, symbol: String = "trash", undo: @escaping () -> Void) {
        show(ToastItem(text: text, symbol: symbol, tone: .plain, actionTitle: "撤销", action: undo))
    }

    /// 鼠标停在提示上时先不收
    func holdToast(_ hold: Bool) {
        toastHovered = hold
        toastTimer?.cancel()
        if !hold, let toast { armToastTimer(toast) }
    }

    func dismissToast() {
        toastTimer?.cancel()
        withAnimation(Motion.resolve(Motion.popOut)) { toast = nil }
    }

    private func armToastTimer(_ item: ToastItem) {
        let seconds = item.action == nil ? (item.tone == .bad ? 4.0 : 2.2) : 6.0
        toastTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.toast?.id == item.id, !self.toastHovered else { return }
            self.dismissToast()
        }
    }

    // MARK: 模型

    func refreshLocalLogin() {
        localLogin = AppEnvironment.isDemo
            ? VertexADCStatus(adcExists: true, adcType: "authorized_user", detectedProject: "my-first-project", adcPath: "")
            : VertexAuth.shared.detectLocalADC()
    }

    func isReady(_ p: APIProfile) -> Bool { ProfileOps.missingField(p, hasLocalLogin: localLogin.adcExists) == nil }

    var editingProfile: APIProfile? {
        config.profiles.first { $0.id == editingProfileID } ?? config.activeProfile
    }

    func edit(_ id: String) {
        PendingSaves.shared.flush()
        isAddingProfile = false
        isSwitchingProvider = false
        focusKeyOf = nil
        editingProfileID = id
    }

    @discardableResult
    func updateProfile(_ id: String, _ change: (inout APIProfile) -> Void) -> Bool {
        mutate { c in
            guard let i = c.profiles.firstIndex(where: { $0.id == id }) else { return }
            change(&c.profiles[i])
        }
    }

    func activate(_ id: String) {
        guard config.activeProfileId != id, let p = config.profiles.first(where: { $0.id == id }) else { return }
        PendingSaves.shared.flush()
        if mutate({ $0.activeProfileId = id }) { toast("现在用「\(p.name)」回答") }
    }

    func addProfile(_ preset: ProviderPreset) {
        PendingSaves.shared.flush()
        let p = ProfileOps.make(preset, existing: config.profiles, detectedProject: localLogin.detectedProject)
        guard mutate({ $0.profiles.append(p) }) else { return }
        isAddingProfile = false
        focusKeyOf = p.id
        editingProfileID = p.id
    }

    func switchProvider(_ id: String, to preset: ProviderPreset) {
        PendingSaves.shared.flush()
        guard let p = config.profiles.first(where: { $0.id == id }) else { return }
        let old = ProviderPreset.infer(p)
        guard old.id != preset.id else { isSwitchingProvider = false; return }
        remembered[id, default: [:]][old.id] = .init(baseURL: p.baseURL, model: p.model)
        let next = ProfileOps.apply(preset, to: p, remembered: remembered[id]?[preset.id], detectedProject: localLogin.detectedProject)
        if updateProfile(id, { $0 = next }) { isSwitchingProvider = false }
        probes.forget(id)
    }

    func duplicateProfile(_ id: String) {
        PendingSaves.shared.flush()
        var newID: String?
        if mutate({ newID = ProfileOps.duplicate(id, in: &$0) }), let newID {
            edit(newID)
            toast("已复制一份", symbol: "plus.square.on.square")
        }
    }

    func askRemoveProfile(_ id: String, anchor: CGRect) {
        guard let p = config.profiles.first(where: { $0.id == id }) else { return }
        guard config.profiles.count > 1 else {
            show(ToastItem(text: "至少要留一个配置", symbol: "info.circle", tone: .plain))
            return
        }
        let inUse = config.activeProfile?.id == id
        confirm = ConfirmRequest(
            title: "删除「\(p.name)」？",
            message: inUse ? "正在用它回答。删掉后会自动换成另一个配置，Key 也会一起删掉。" : "填好的 Key 也会一起删掉，不能恢复。",
            confirmTitle: "删除", anchor: anchor
        ) { [weak self] in self?.removeProfile(id) }
    }

    func removeProfile(_ id: String) {
        var result = ProfileOps.RemoveResult.notFound
        guard mutate({ result = ProfileOps.remove(id, from: &$0, isReady: self.isReady) }) else { return }
        guard case .removed(let next, let switchedTo) = result else { return }
        if editingProfileID == id || editingProfileID == nil { edit(next) }
        probes.forget(id)
        if let switchedTo, let p = config.profiles.first(where: { $0.id == switchedTo }) {
            toast("已删除，改用「\(p.name)」", symbol: "trash")
        } else {
            toast("已删除", symbol: "trash")
        }
    }

    // MARK: 快捷键

    // 只给演示用：假装正在录、假装被占用
    var fakeRecording: (action: HotkeyAction, live: String)?
    var fakeFailed: Set<HotkeyAction> = []

    var recordingHotkey: HotkeyAction? { fakeRecording?.action ?? HotkeyRecorder.shared.recording }
    var liveModifiers: String { fakeRecording?.live ?? HotkeyRecorder.shared.liveModifiers }
    var failedHotkeys: Set<HotkeyAction> { HotkeyManager.shared.failed.union(fakeFailed) }

    func record(_ action: HotkeyAction) {
        if HotkeyRecorder.shared.recording == action { HotkeyRecorder.shared.cancel(); return }
        hotkeyProblem = nil
        HotkeyRecorder.shared.start(action) { [weak self] hotkey in self?.assign(hotkey, to: action) }
    }

    func assign(_ hotkey: HotkeyConfig, to action: HotkeyAction) {
        if let other = HotkeyCheck.duplicate(of: hotkey, for: action, in: config) {
            hotkeyProblem = (action, "\(hotkey.display) 已经给「\(other.title)」用了，换一个组合")
            return
        }
        if let use = HotkeyCheck.everydayUse(of: hotkey) {
            hotkeyProblem = (action, "\(hotkey.display) 在别的 App 里是「\(use)」，设了以后那边就按不出来了，换一个组合")
            return
        }
        guard mutate({ $0[keyPath: action.keyPath] = hotkey }) else { return }
        HotkeyManager.shared.reload()
        hotkeyProblem = nil
        hotkeyLanded = (action, (hotkeyLanded?.token ?? 0) + 1)
    }

    func clearHotkey(_ action: HotkeyAction) {
        HotkeyRecorder.shared.cancel()
        hotkeyProblem = nil
        let old = config[keyPath: action.keyPath]
        guard mutate({ $0[keyPath: action.keyPath] = .unassigned }) else { return }
        HotkeyManager.shared.reload()
        toastWithUndo("已清除「\(action.title)」的快捷键", symbol: "keyboard") { [weak self] in
            guard let self, self.mutate({ $0[keyPath: action.keyPath] = old }) else { return }
            HotkeyManager.shared.reload()
            self.hotkeyLanded = (action, (self.hotkeyLanded?.token ?? 0) + 1)
        }
    }

    /// 让系统重新登记右键菜单里的「问 AI」
    func refreshServices() {
        guard servicesState != .running else { return }
        servicesState = .running
        Task {
            var ok = true
            if AppEnvironment.isDemo {
                try? await Task.sleep(for: .seconds(0.8))
            } else {
                NSUpdateDynamicServices()
                ok = await Task.detached(priority: .utility) {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/System/Library/CoreServices/pbs")
                    proc.arguments = ["-update"]
                    // 没启动成功就不能等它结束，否则会直接崩
                    do { try proc.run() } catch { return false }
                    proc.waitUntilExit()
                    return true
                }.value
            }
            guard ok else {
                servicesState = .idle
                show(ToastItem(text: "没刷新成功，注销再登录一次就会更新", symbol: "exclamationmark.triangle", tone: .bad))
                return
            }
            servicesState = .done
            try? await Task.sleep(for: .seconds(2.5))
            if servicesState == .done { servicesState = .idle }
        }
    }

    // MARK: 快捷指令

    func addCommand() {
        PendingSaves.shared.flush()
        let cmd = QuickCommand(id: "cmd-\(UUID().uuidString)", label: "新指令", prompt: "请分析以下内容：", autoWebSearch: false)
        guard mutate({ $0.commands.append(cmd) }) else { return }
        focusCommandID = cmd.id
        withAnimation(Motion.resolve(Motion.layout)) { expandedCommandID = cmd.id }
    }

    func duplicateCommand(_ id: String) {
        PendingSaves.shared.flush()
        guard let i = config.commands.firstIndex(where: { $0.id == id }) else { return }
        var copy = config.commands[i]
        copy.id = "cmd-\(UUID().uuidString)"
        copy.label += " 2"
        guard mutate({ $0.commands.insert(copy, at: i + 1) }) else { return }
        focusCommandID = copy.id
        withAnimation(Motion.resolve(Motion.layout)) { expandedCommandID = copy.id }
    }

    func removeCommand(_ id: String) {
        PendingSaves.shared.flush()
        guard let i = config.commands.firstIndex(where: { $0.id == id }) else { return }
        let gone = config.commands[i]
        var ok = false
        withAnimation(Motion.resolve(Motion.layout)) {
            ok = mutate { $0.commands.remove(at: i) }
            if expandedCommandID == id { expandedCommandID = nil }
        }
        guard ok else { return }
        toastWithUndo("已删除「\(gone.label)」") { [weak self] in
            withAnimation(Motion.resolve(Motion.layout)) {
                _ = self?.mutate { $0.commands.insert(gone, at: Swift.min(i, $0.commands.count)) }
            }
        }
    }

    func resetCommands() {
        PendingSaves.shared.flush()
        let old = config.commands
        let fresh = AppConfig.makeDefault().commands
        guard old != fresh else {
            show(ToastItem(text: "现在就是默认的指令", symbol: "info.circle", tone: .plain))
            return
        }
        var ok = false
        withAnimation(Motion.resolve(Motion.layout)) {
            expandedCommandID = nil
            ok = mutate { $0.commands = fresh }
        }
        guard ok else { return }
        toastWithUndo("已恢复默认指令", symbol: "arrow.counterclockwise") { [weak self] in
            withAnimation(Motion.resolve(Motion.layout)) { _ = self?.mutate { $0.commands = old } }
        }
    }

    func updateCommand(_ id: String, _ change: (inout QuickCommand) -> Void) -> Bool {
        mutate { c in
            guard let i = c.commands.firstIndex(where: { $0.id == id }) else { return }
            change(&c.commands[i])
        }
    }

    // MARK: 历史

    func continueInPanel(_ id: String) { actions.openConversation(id) }

    func copy(_ text: String, note: String) {
        if !AppEnvironment.isDemo {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        toast(note, symbol: "doc.on.doc")
    }

    func removeConversation(_ id: String) {
        guard let gone = history.remove(id) else { return }
        toastWithUndo("已删除「\(gone.displayTitle)」") { [weak self] in self?.history.restore(gone) }
    }

    func askRemoveAllConversations(anchor: CGRect) {
        let n = history.total
        guard n > 0 else { return }
        confirm = ConfirmRequest(
            title: "清空全部 \(n) 段对话？",
            message: history.hasLegacyFile ? "钉住的和旧版留下的历史文件也会一起删掉，不能恢复。" : "钉住的也会一起删掉，不能恢复。",
            confirmTitle: "清空", anchor: anchor
        ) { [weak self] in
            self?.history.removeAll()
            self?.toast("已清空", symbol: "trash")
        }
    }

    // MARK: 按键

    /// 窗口里没人要的上下键 / Esc
    func handleKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard mods.isEmpty else { return false }
        switch event.keyCode {
        case 125, 126:
            let delta = event.keyCode == 125 ? 1 : -1
            if page == .history, history.listHasKeys { history.move(delta) } else { step(delta) }
            return true
        case 53:
            if confirm != nil { confirm = nil; return true }
            if isAddingProfile { isAddingProfile = false; return true }
            if isSwitchingProvider { isSwitchingProvider = false; return true }
            return false
        case 51, 117:
            guard page == .history, history.listHasKeys, let id = history.selectedID else { return false }
            removeConversation(id)
            return true
        case 36:
            guard page == .history, history.listHasKeys, let id = history.selectedID else { return false }
            continueInPanel(id)
            return true
        default:
            return false
        }
    }
}
