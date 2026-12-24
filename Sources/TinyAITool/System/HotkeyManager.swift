import AppKit
import Carbon
import Observation

enum HotkeyAction: UInt32, CaseIterable, Identifiable {
    case askSelection = 1
    case screenshot = 2
    case togglePanel = 3

    var id: UInt32 { rawValue }

    var keyPath: WritableKeyPath<AppConfig, HotkeyConfig> {
        switch self {
        case .askSelection: \.askHotkey
        case .screenshot: \.screenshotHotkey
        case .togglePanel: \.quickAskHotkey
        }
    }
}

/// 全局热键注册。`failed` 是已设置但注册失败（被别的 App 占用）的动作。
@MainActor
@Observable
final class HotkeyManager {
    static let shared = HotkeyManager()

    private(set) var failed: Set<HotkeyAction> = []
    @ObservationIgnored var onTrigger: ((HotkeyAction) -> Void)?

    @ObservationIgnored private var eventHandler: EventHandlerRef?
    @ObservationIgnored private var refs: [EventHotKeyRef] = []
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private let signature: OSType = 0x54414954 // 'TAIT'

    private init() {}

    func reload() {
        unregisterAll()
        failed = []
        guard !suspended, !AppEnvironment.isDemo, !AppEnvironment.isRunningTests else { return }
        installHandlerIfNeeded()
        let config = ConfigStore.shared.config
        failed = Set(HotkeyAction.allCases.filter { !register($0, config[keyPath: $0.keyPath]) })
    }

    /// 录制期间暂停，否则按下已绑定的组合会被系统吃掉、录不进去
    func suspend() {
        suspended = true
        unregisterAll()
    }

    func resume() {
        suspended = false
        reload()
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, let action = HotkeyAction(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { HotkeyManager.shared.onTrigger?(action) }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }

    private func register(_ action: HotkeyAction, _ hotkey: HotkeyConfig) -> Bool {
        guard hotkey.isAssigned else { return true }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers, EventHotKeyID(signature: signature, id: action.rawValue),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            NSLog("TinyAITool: 注册热键失败 \(hotkey.display) status=\(status)")
            return false
        }
        refs.append(ref)
        return true
    }

    private func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
    }
}

/// 录制一个组合键。同一时间只有一个在录。
@MainActor
@Observable
final class HotkeyRecorder {
    static let shared = HotkeyRecorder()

    /// 正在录哪一个；nil = 没在录
    private(set) var recording: HotkeyAction?
    /// 录制中已按住的修饰键，实时显示，如「⌃⌘」
    private(set) var liveModifiers = ""

    @ObservationIgnored private var monitor: Any?

    private init() {}

    func start(_ action: HotkeyAction, onRecorded: @escaping (HotkeyConfig) -> Void) {
        cancel()
        recording = action
        HotkeyManager.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.recording != nil else { return event }
            let (mods, symbols) = Self.modifiers(event.modifierFlags)
            if event.type == .flagsChanged {
                self.liveModifiers = symbols
                return nil
            }
            if event.keyCode == 53, mods == 0 { // Esc
                self.cancel()
                return nil
            }
            // 只有 ⇧ 不行：会吞掉正常打字
            guard mods & ~UInt32(shiftKey) != 0 else { return nil }
            let hotkey = HotkeyConfig(keyCode: UInt32(event.keyCode), modifiers: mods, display: symbols + Self.label(event.keyCode))
            self.cancel()
            onRecorded(hotkey)
            return nil
        }
    }

    func cancel() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        liveModifiers = ""
        guard recording != nil else { return }
        recording = nil
        HotkeyManager.shared.resume()
    }

    static func modifiers(_ flags: NSEvent.ModifierFlags) -> (UInt32, String) {
        var mods: UInt32 = 0
        var s = ""
        if flags.contains(.control) { mods |= UInt32(controlKey); s += "⌃" }
        if flags.contains(.option) { mods |= UInt32(optionKey); s += "⌥" }
        if flags.contains(.shift) { mods |= UInt32(shiftKey); s += "⇧" }
        if flags.contains(.command) { mods |= UInt32(cmdKey); s += "⌘" }
        return (mods, s)
    }

    static func label(_ code: UInt16) -> String { labels[code] ?? "键\(code)" }

    private static let labels: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N",
        46: "M", 47: ".", 50: "`",
        36: "↩", 48: "⇥", 49: "空格", 51: "⌫", 53: "Esc", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "PgUp", 121: "PgDn",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]
}
