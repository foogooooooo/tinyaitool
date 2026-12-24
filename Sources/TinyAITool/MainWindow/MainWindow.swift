import AppKit
import SwiftUI

/// 主界面窗口。接口固定，实现见任务说明。
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    init(actions: AppActions) {}
    func show(page: MainPage? = nil) {}
}
