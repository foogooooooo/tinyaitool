import Carbon
import Foundation

// 主界面里不依赖画面的规则都放这里，方便测试。

// MARK: - 模型配置

enum ProfileOps {
    /// 切走再切回来时，把当时自己改过的地址和模型还给用户
    struct Remembered: Equatable {
        var baseURL: String
        var model: String
    }

    /// 换服务商：地址和模型换成新服务商的，已经填好的 Key、Vertex 项目一律留着
    static func apply(_ preset: ProviderPreset, to profile: APIProfile, remembered: Remembered? = nil, detectedProject: String? = nil) -> APIProfile {
        var p = profile
        let old = ProviderPreset.infer(profile)
        let name = p.name.trimmingCharacters(in: .whitespaces)
        // 名字是自动起的才跟着换，用户自己改过的不动
        if name.isEmpty || name == old.label || name == "自定义接口" || name == "OpenAI 兼容" { p.name = preset.label }
        p.presetId = preset.id
        p.provider = preset.provider
        p.baseURL = remembered?.baseURL ?? preset.baseURL
        if let model = remembered?.model, !model.isEmpty {
            p.model = model
        } else if !preset.defaultModel.isEmpty {
            p.model = preset.defaultModel
        } else {
            p.model = ""
        }
        if preset.provider == .vertex {
            p.vertexAuthMode = p.vertexAuthMode ?? "adc"
            if p.vertexRegion?.isEmpty ?? true { p.vertexRegion = "global" }
            if p.vertexProject?.isEmpty ?? true { p.vertexProject = detectedProject ?? "" }
        }
        if !preset.supportsWebSearch { p.enableWebSearchByDefault = false }
        return p
    }

    static func make(_ preset: ProviderPreset, existing: [APIProfile], id: String = UUID().uuidString, detectedProject: String? = nil) -> APIProfile {
        let blank = APIProfile(id: id, name: "", provider: preset.provider, baseURL: "", apiKey: "", model: "", enableWebSearchByDefault: false)
        var p = apply(preset, to: blank, detectedProject: detectedProject)
        p.name = uniqueName(preset.label, in: existing)
        return p
    }

    static func uniqueName(_ base: String, in profiles: [APIProfile]) -> String {
        let taken = Set(profiles.map(\.name))
        guard taken.contains(base) else { return base }
        return (2...).lazy.map { "\(base) \($0)" }.first { !taken.contains($0) }!
    }

    /// 复制一份放在原来那个后面，返回新的 id
    static func duplicate(_ id: String, in config: inout AppConfig, newID: String = UUID().uuidString) -> String? {
        guard let i = config.profiles.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = config.profiles[i]
        copy.id = newID
        copy.name = uniqueName(copy.name, in: config.profiles)
        config.profiles.insert(copy, at: i + 1)
        return newID
    }

    enum RemoveResult: Equatable {
        case refusedLast
        case notFound
        /// `next`：接下来该看哪一个；`switchedTo`：正在用的被删掉时，自动改用的那个
        case removed(next: String, switchedTo: String?)
    }

    /// 删除一个配置。最后一个不能删；删掉正在用的，自动改用另一个（优先挑已经填好、能用的）。
    static func remove(_ id: String, from config: inout AppConfig, isReady: (APIProfile) -> Bool) -> RemoveResult {
        guard let i = config.profiles.firstIndex(where: { $0.id == id }) else { return .notFound }
        guard config.profiles.count > 1 else { return .refusedLast }
        let wasActive = config.activeProfile?.id == id
        config.profiles.remove(at: i)
        let neighbor = config.profiles[min(i, config.profiles.count - 1)]
        guard wasActive else { return .removed(next: neighbor.id, switchedTo: nil) }
        let next = config.profiles.first(where: isReady) ?? neighbor
        config.activeProfileId = next.id
        return .removed(next: next.id, switchedTo: next.id)
    }

    static func isLocal(_ baseURL: String) -> Bool {
        guard let host = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local")
    }

    /// 还差什么没填；nil = 该填的都填了
    static func missingField(_ p: APIProfile, hasLocalLogin: Bool) -> String? {
        func blank(_ s: String?) -> Bool { s?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true }
        switch p.provider {
        case .vertex:
            if p.vertexAuthMode == "apikey" {
                if blank(p.apiKey) { return "还没填 API Key" }
            } else {
                if !hasLocalLogin { return "这台 Mac 还没有登录 Google Cloud" }
                if blank(p.vertexProject) { return "还没填 Google Cloud 项目" }
            }
        case .gemini:
            if blank(p.apiKey) { return "还没填 API Key" }
        case .openai:
            if blank(p.baseURL) { return "还没填接口地址" }
            if blank(p.apiKey), !isLocal(p.baseURL) { return "还没填 API Key" }
        }
        return blank(p.model) ? "还没选模型" : nil
    }
}

extension Array {
    /// 把第 `from` 个挪到第 `to` 个位置（`to` 是挪完以后的下标）
    mutating func reposition(from: Int, to: Int) {
        guard indices.contains(from), indices.contains(to), from != to else { return }
        insert(remove(at: from), at: to)
    }
}

// MARK: - 快捷键

extension HotkeyAction {
    var title: String {
        switch self {
        case .askSelection: "划词提问"
        case .screenshot: "截图提问"
        case .togglePanel: "开关浮窗"
        }
    }

    var usage: String {
        switch self {
        case .askSelection: "选中文字后按下，文字直接带进浮窗"
        case .screenshot: "框一块屏幕，问图里的内容"
        case .togglePanel: "随时叫出浮窗，再按一次收起"
        }
    }

    var symbol: String {
        switch self {
        case .askSelection: "text.cursor"
        case .screenshot: "camera.viewfinder"
        case .togglePanel: "macwindow.on.rectangle"
        }
    }
}

enum HotkeyCheck {
    /// 新录的组合是否已经被自己别的动作用了
    static func duplicate(of hotkey: HotkeyConfig, for action: HotkeyAction, in config: AppConfig) -> HotkeyAction? {
        guard hotkey.isAssigned else { return nil }
        return HotkeyAction.allCases.first { other in
            guard other != action else { return false }
            let used = config[keyPath: other.keyPath]
            return used.isAssigned && used.keyCode == hotkey.keyCode && used.modifiers == hotkey.modifiers
        }
    }

    /// 所有 App 都在用的组合：设成全局快捷键后，别的 App 里就再也按不出来了
    static func everydayUse(of hotkey: HotkeyConfig) -> String? {
        guard hotkey.modifiers == UInt32(cmdKey) else { return nil }
        return [0: "全选", 6: "撤销", 7: "剪切", 8: "拷贝", 9: "粘贴", 12: "退出", 13: "关闭窗口", 1: "存储", 3: "查找"][hotkey.keyCode]
    }

    /// 「⌃⌘S」→ ["⌃", "⌘", "S"]；「⌥空格」→ ["⌥", "空格"]
    static func caps(_ display: String) -> [String] {
        let mods = display.prefix { "⌃⌥⇧⌘".contains($0) }
        let key = display.dropFirst(mods.count)
        return mods.map(String.init) + (key.isEmpty ? [] : [String(key)])
    }
}

// MARK: - 历史

struct HistoryGroup: Identifiable, Equatable {
    enum Kind: String, CaseIterable {
        case pinned = "钉住"
        case today = "今天"
        case yesterday = "昨天"
        case week = "近 7 天"
        case earlier = "更早"
    }

    var kind: Kind
    var items: [ConversationSummary]
    var id: String { kind.rawValue }

    /// 钉住的单独一组，其余按最近更新的时间分；空的组不出现
    static func make(_ items: [ConversationSummary], now: Date = Date(), calendar: Calendar = .current) -> [HistoryGroup] {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let week = calendar.date(byAdding: .day, value: -7, to: today)!
        func kind(_ s: ConversationSummary) -> Kind {
            if s.isPinned { return .pinned }
            if s.updatedAt >= today { return .today }
            if s.updatedAt >= yesterday { return .yesterday }
            return s.updatedAt >= week ? .week : .earlier
        }
        let grouped = Dictionary(grouping: items, by: kind)
        return Kind.allCases.compactMap { k in
            grouped[k].map { HistoryGroup(kind: k, items: $0.sorted { $0.updatedAt > $1.updatedAt }) }
        }
    }

    /// 列表里的时间：今天、昨天给钟点，更早给日期
    static func timeLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let today = calendar.startOfDay(for: now)
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        if date >= calendar.date(byAdding: .day, value: -1, to: today)! {
            f.dateFormat = "HH:mm"
        } else if date >= calendar.date(byAdding: .day, value: -7, to: today)! {
            f.dateFormat = "EEE HH:mm"
        } else if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            f.dateFormat = "M月d日"
        } else {
            f.dateFormat = "yyyy年M月d日"
        }
        return f.string(from: date)
    }
}

extension Conversation {
    var displayTitle: String { title.isEmpty ? "没有标题的对话" : title }

    /// 「复制全部」得到的文字
    var transcript: String {
        messages.map { m in
            var part = (m.role == .user ? "问：" : "答：") + (m.role == .user ? m.displayText ?? m.text : m.text)
            if !m.images.isEmpty { part += "\n（附图 \(m.images.count) 张）" }
            if !m.sources.isEmpty { part += "\n\n来源：\n" + m.sources.map { "- \($0.title) \($0.url)" }.joined(separator: "\n") }
            return part
        }
        .joined(separator: "\n\n")
    }
}
