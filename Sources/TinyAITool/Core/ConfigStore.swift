import Foundation
import Observation

/// 配置的唯一来源。视图直接读 `config`（自动刷新），改用 `mutate`。
@MainActor
@Observable
final class ConfigStore {
    static let shared = ConfigStore(directory: AppEnvironment.dataDirectory)

    private(set) var config: AppConfig

    /// 改动落盘后通知（热键重新注册、主题切换用）。参数：旧值、新值
    @ObservationIgnored private var observers: [(AppConfig, AppConfig) -> Void] = []
    @ObservationIgnored private let fileURL: URL
    /// 原来的配置没读出来，也没备份好：这时保存会把它盖掉
    @ObservationIgnored private var isLocked = false

    init(directory: URL) {
        fileURL = directory.appendingPathComponent("config.json")
        config = .makeDefault()
        load()
    }

    /// 读配置。只有文件确实不存在时才写默认值；读不出来、或读不懂又没备份成功，就锁住不许保存，绝不覆盖用户的配置
    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            isLocked = false
            _ = save(config)
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            if let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) {
                config = decoded
            } else {
                let name = "config.damaged-\(Int(Date().timeIntervalSince1970 * 1000)).json"
                try FileManager.default.copyItem(at: fileURL, to: fileURL.deletingLastPathComponent().appendingPathComponent(name))
            }
            isLocked = false
        } catch {
            NSLog("TinyAITool: 读取配置失败，暂不保存 \(error)")
            isLocked = true
        }
    }

    func observe(_ handler: @escaping (AppConfig, AppConfig) -> Void) {
        observers.append(handler)
    }

    /// 改配置并立刻落盘。没存上返回 false，并且内存里也退回原样。
    @discardableResult
    func mutate(_ change: (inout AppConfig) -> Void) -> Bool {
        if isLocked {
            // 可能只是当时读不了，再试一次；还不行就算没存上
            let before = config
            load()
            guard !isLocked else { return false }
            if config != before { observers.forEach { $0(before, config) } }
        }
        let old = config
        var new = old
        change(&new)
        guard new != old else { return true }
        guard save(new) else { return false }
        config = new
        observers.forEach { $0(old, new) }
        return true
    }

    private func save(_ cfg: AppConfig) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(cfg)
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return true
        } catch {
            NSLog("TinyAITool: 保存配置失败 \(error)")
            return false
        }
    }
}
