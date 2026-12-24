import AppKit

struct ScreenshotResult {
    var image: CGImage
    var pngData: Data
    /// 选区在屏幕上的位置（Cocoa 全局坐标，左下为原点），飞入动画用
    var screenRect: CGRect
    /// 截到的窗口所属 App；自由框选时是选区中心所在窗口的 App
    var sourceApp: String?
}

enum ScreenshotOutcome {
    case captured(ScreenshotResult)
    case cancelled
    /// 没权限或系统截图失败，附给用户看的说明
    case failed(String)
}

/// 自己的选区界面。接口固定，实现见任务说明。
@MainActor
final class ScreenshotController {
    static let shared = ScreenshotController()
    var isActive = false

    func capture() async -> ScreenshotOutcome { .cancelled }
}
