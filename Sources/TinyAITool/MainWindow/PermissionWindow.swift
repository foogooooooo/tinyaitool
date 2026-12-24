import AppKit

/// 权限小窗。接口固定，实现见任务说明。
@MainActor
final class PermissionWindowController: NSObject {
    static let shared = PermissionWindowController()

    /// 启动时：缺权限且用户没关掉提醒就显示
    func showOnLaunchIfNeeded() {}
    /// `reason`：因为哪个操作缺权限而弹出，显示在标题下；nil = 用户主动检查
    func show(reason: String? = nil, highlight: PermissionKind? = nil) {}
}
