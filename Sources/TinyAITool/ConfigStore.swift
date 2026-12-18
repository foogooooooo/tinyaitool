import Foundation

final class ConfigStore {
    static let shared = ConfigStore()

    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.jeremy.tinyaitool.config")
    private(set) var config: AppConfig

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("TinyAITool", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("config.json")
        self.config = ConfigStore.loadFromDisk(url: self.fileURL) ?? AppConfig.makeDefault()
        if !FileManager.default.fileExists(atPath: self.fileURL.path) {
            saveToDisk(self.config)
        }
    }

    private static func loadFromDisk(url: URL) -> AppConfig? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AppConfig.self, from: data)
    }

    func update(_ newConfig: AppConfig) {
        queue.sync {
            self.config = newConfig
            saveToDisk(newConfig)
        }
    }

    private func saveToDisk(_ cfg: AppConfig) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(cfg) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
