import Foundation

final class HistoryStore {
    static let shared = HistoryStore()

    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.jeremy.tinyaitool.history")
    private let maxItems = 50
    private(set) var items: [HistoryItem]

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("TinyAITool", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("history.json")
        self.items = HistoryStore.loadFromDisk(url: self.fileURL) ?? []
    }

    private static func loadFromDisk(url: URL) -> [HistoryItem]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([HistoryItem].self, from: data)
    }

    func append(_ item: HistoryItem) {
        queue.sync {
            items.insert(item, at: 0)
            if items.count > maxItems {
                items = Array(items.prefix(maxItems))
            }
            saveToDisk()
        }
    }

    func delete(id: String) {
        queue.sync {
            items.removeAll { $0.id == id }
            saveToDisk()
        }
    }

    func clear() {
        queue.sync {
            items.removeAll()
            saveToDisk()
        }
    }

    private func saveToDisk() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
