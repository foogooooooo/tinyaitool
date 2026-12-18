import AppKit
import ApplicationServices
import Foundation

/// 检查辅助功能 / 屏幕录制权限，缺了就弹窗，一键跳到对应的系统设置页。
final class PermissionGuide {
    static let shared = PermissionGuide()

    enum Kind {
        case accessibility
        case screenCapture

        var title: String {
            switch self {
            case .accessibility: return "辅助功能"
            case .screenCapture: return "屏幕录制"
            }
        }

        var usage: String {
            switch self {
            case .accessibility: return "读取选中文字、⌃+右键菜单"
            case .screenCapture: return "框选截图提问"
            }
        }

        var settingsKey: String {
            switch self {
            case .accessibility: return "accessibility"
            case .screenCapture: return "screen"
            }
        }
    }

    private let suppressKey = "PermissionGuide.suppressLaunchCheck"
    private var isPresenting = false

    private init() {}

    func isGranted(_ kind: Kind) -> Bool {
        switch kind {
        case .accessibility: return AXIsProcessTrusted()
        case .screenCapture: return CGPreflightScreenCaptureAccess()
        }
    }

    var missing: [Kind] {
        [Kind.accessibility, .screenCapture].filter { !isGranted($0) }
    }

    /// 启动时：有缺失且用户没勾「启动时不再提醒」就弹
    func checkOnLaunch() {
        guard !missing.isEmpty,
              !UserDefaults.standard.bool(forKey: suppressKey)
        else { return }
        // 等状态栏图标就位再弹，避免启动瞬间抢焦点
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            self.present(reason: nil, allowSuppress: true)
        }
    }

    /// 状态栏「检查权限…」：无论是否缺失都给出结果
    func presentStatus() {
        present(reason: nil, allowSuppress: false)
    }

    /// 某个功能用到权限时调用。已授权返回 true；未授权弹窗，返回用户是否选择「仍然继续」。
    func ensure(_ kind: Kind, reason: String, continueTitle: String? = nil) -> Bool {
        if isGranted(kind) { return true }
        return present(reason: reason, allowSuppress: false, continueTitle: continueTitle)
    }

    @discardableResult
    private func present(reason: String?, allowSuppress: Bool, continueTitle: String? = nil) -> Bool {
        guard !isPresenting else { return false }
        isPresenting = true
        defer { isPresenting = false }

        let missingNow = missing
        let alert = NSAlert()
        alert.alertStyle = missingNow.isEmpty ? .informational : .warning
        alert.messageText = missingNow.isEmpty ? "权限都已就绪" : (reason ?? "TinyAITool 还缺少系统权限")

        var lines = [Kind.accessibility, .screenCapture].map { kind in
            "\(isGranted(kind) ? "✓ 已授权" : "✗ 未授权")  \(kind.title)：\(kind.usage)"
        }
        if !missingNow.isEmpty {
            lines.append("")
            lines.append("点下面的按钮会打开对应的系统设置页，把 TinyAITool 的开关打开即可。")
            lines.append("如果开关看着已经是打开的却不生效（重新签名后旧授权会失效），先选中 TinyAITool 点「−」删掉，再重新添加。")
            if missingNow.contains(.screenCapture) {
                lines.append("屏幕录制授权后需要重启 TinyAITool 才生效。")
            }
        }
        alert.informativeText = lines.joined(separator: "\n")

        for kind in missingNow {
            alert.addButton(withTitle: "打开\(kind.title)设置")
        }
        if let continueTitle {
            alert.addButton(withTitle: continueTitle)
        }
        alert.addButton(withTitle: missingNow.isEmpty ? "好" : "稍后")

        if allowSuppress && !missingNow.isEmpty {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "启动时不再提醒（状态栏菜单里仍可「检查权限…」）"
        }

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()

        if allowSuppress, alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(true, forKey: suppressKey)
        }

        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        if index >= 0 && index < missingNow.count {
            requestAndOpen(missingNow[index])
            return false
        }
        if continueTitle != nil && index == missingNow.count {
            return true
        }
        return false
    }

    /// 先让系统把 TinyAITool 加进列表（并弹系统自己的提示），再打开设置页
    func requestAndOpen(_ kind: Kind) {
        switch kind {
        case .accessibility:
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        case .screenCapture:
            _ = CGRequestScreenCaptureAccess()
        }
        SelectionCapture.shared.openSystemSettings(for: kind.settingsKey)
    }
}
