import Foundation

/// 运行环境。开发 / 测试时用环境变量隔离，绝不碰用户真实的配置、历史和 API 额度。
///
/// - `TINYAI_DATA_DIR`：数据目录（默认 ~/Library/Application Support/TinyAITool）
/// - `TINYAI_DEMO=1`：演示模式：AI 回复用本地假数据；不注册全局热键和鼠标监听；不弹权限窗；窗口不抢焦点
enum AppEnvironment {
    static let isDemo = ProcessInfo.processInfo.environment["TINYAI_DEMO"] == "1"

    static let dataDirectory: URL = {
        let dir: URL
        if let custom = ProcessInfo.processInfo.environment["TINYAI_DATA_DIR"], !custom.isEmpty {
            dir = URL(fileURLWithPath: custom, isDirectory: true)
        } else if isDemo || isRunningTests {
            dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("TinyAITool-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        } else {
            dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("TinyAITool", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let isRunningTests: Bool =
        NSClassFromString("XCTestCase") != nil
        || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || ProcessInfo.processInfo.processName.contains("xctest")
        || ProcessInfo.processInfo.processName.contains("swiftpm-testing-helper")
}
