import Carbon
import Foundation

final class HotkeyManager {
    enum Action: UInt32 {
        case askSelection = 1
        case screenshot = 2
        case quickAsk = 3
    }

    var onTrigger: ((Action) -> Void)?

    private var eventHandler: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private let signature: OSType = 0x54414954 // 'TAIT'

    init() {
        installHandler()
    }

    deinit {
        unregisterAll()
        if let handler = eventHandler {
            RemoveEventHandler(handler)
        }
    }

    /// 注册失败的快捷键字段名（例如被其他 App 占用），供设置页提示
    private(set) var failedFields: [String] = []
    private var isSuspended = false
    private var lastConfig: AppConfig?

    @discardableResult
    func reload(config: AppConfig) -> [String] {
        lastConfig = config
        unregisterAll()
        failedFields = []
        guard !isSuspended else { return [] }
        if !register(action: .askSelection, hotkey: config.askHotkey) { failedFields.append("askHotkey") }
        if !register(action: .screenshot, hotkey: config.screenshotHotkey) { failedFields.append("screenshotHotkey") }
        if !register(action: .quickAsk, hotkey: config.quickAskHotkey) { failedFields.append("quickAskHotkey") }
        return failedFields
    }

    /// 录制快捷键期间暂停全局热键，否则按下已绑定的组合会被 Carbon 吃掉、录不进去
    func suspend() {
        isSuspended = true
        unregisterAll()
    }

    func resume() {
        isSuspended = false
        if let lastConfig { reload(config: lastConfig) }
    }

    private func installHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                if status == noErr, let action = Action(rawValue: hotKeyID.id) {
                    DispatchQueue.main.async {
                        manager.onTrigger?(action)
                    }
                    return noErr
                }
                return OSStatus(eventNotHandledErr)
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandler
        )
    }

    /// 返回 false 表示已分配但注册失败
    private func register(action: Action, hotkey: HotkeyConfig) -> Bool {
        guard hotkey.isAssigned else { return true }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: signature, id: action.rawValue)
        let status = RegisterEventHotKey(
            hotkey.keyCode,
            hotkey.modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRefs.append(ref)
            return true
        }
        NSLog("TinyAITool: RegisterEventHotKey failed for \(hotkey.display) status=\(status)")
        return false
    }

    private func unregisterAll() {
        for ref in hotKeyRefs {
            if let ref {
                UnregisterEventHotKey(ref)
            }
        }
        hotKeyRefs.removeAll()
    }
}
