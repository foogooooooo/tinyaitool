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

    init(directory: URL) {
        fileURL = directory.appendingPathComponent("config.json")
        if let data = try? Data(contentsOf: fileURL) {
            if let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) {
                config = decoded
            } else {
                // 读不懂就先备份再用默认值，绝不直接覆盖用户的配置
                let backup = directory.appendingPathComponent("config.damaged-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.copyItem(at: fileURL, to: backup)
                config = .makeDefault()
            }
        } else {
            config = .makeDefault()
            _ = save(config)
        }
    }

    func observe(_ handler: @escaping (AppConfig, AppConfig) -> Void) {
        observers.append(handler)
    }

    /// 改配置并立刻落盘。没存上返回 false，并且内存里也退回原样。
    @discardableResult
    func mutate(_ change: (inout AppConfig) -> Void) -> Bool {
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
