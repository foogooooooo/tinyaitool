import AppKit

/// 主界面能触发的全局动作，由 AppDelegate 填好。
@MainActor
struct AppActions {
    /// 打开浮窗（从图标落下）
    var openPanel: () -> Void = {}
    /// 在浮窗里继续某段历史对话
    var openConversation: (String) -> Void = { _ in }
    var startScreenshot: () -> Void = {}
}

enum MainPage: String, CaseIterable, Identifiable {
    case start, models, shortcuts, commands, history, appearance
    var id: String { rawValue }
}
