import AppKit
import ApplicationServices
import Observation

enum PermissionKind: String, CaseIterable, Identifiable, Sendable {
    case accessibility
    case screenCapture
    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: "辅助功能"
        case .screenCapture: "屏幕录制"
        }
    }

    var usage: String {
        switch self {
        case .accessibility: "读取你选中的文字，以及 ⌃ + 右键菜单"
        case .screenCapture: "框选屏幕提问"
        }
    }

    var symbol: String {
        switch self {
        case .accessibility: "text.cursor"
        case .screenCapture: "camera.viewfinder"
        }
    }

    fileprivate var settingsURL: URL {
        let pane = self == .accessibility ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }
}

/// 权限的实时状态。界面显示期间调 `beginWatching`，用户在系统设置里一打开开关，这里就跟着变。
@MainActor
@Observable
final class PermissionCenter {
    static let shared = PermissionCenter()

    private(set) var granted: Set<PermissionKind> = []
    /// 本次运行中点过「去打开」的权限。屏幕录制授权后要重启才生效，界面据此给出「重启」按钮
    private(set) var requested: Set<PermissionKind> = []

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored var onChange: (() -> Void)?

    private init() { refresh() }

    var missing: [PermissionKind] { PermissionKind.allCases.filter { !granted.contains($0) } }
    func has(_ kind: PermissionKind) -> Bool { granted.contains(kind) }

    func refresh() {
        var now: Set<PermissionKind> = []
        if AXIsProcessTrusted() { now.insert(.accessibility) }
        if CGPreflightScreenCaptureAccess() { now.insert(.screenCapture) }
        guard now != granted else { return }
        granted = now
        onChange?()
    }

    /// 先让系统把本 App 加进列表，再打开对应的设置页
    func request(_ kind: PermissionKind) {
        requested.insert(kind)
        switch kind {
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screenCapture:
            _ = CGRequestScreenCaptureAccess()
        }
        NSWorkspace.shared.open(kind.settingsURL)
    }

    func beginWatching() {
        watchers += 1
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { PermissionCenter.shared.refresh() }
        }
    }

    func endWatching() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        timer?.invalidate()
        timer = nil
    }
}

enum AppRelauncher {
    @MainActor static func relaunch() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", "sleep 0.6; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? proc.run()
        NSApp.terminate(nil)
    }
}
