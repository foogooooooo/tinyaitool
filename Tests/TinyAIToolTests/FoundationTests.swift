import Foundation
import SwiftUI
import Testing
@testable import TinyAITool

@MainActor
@Suite struct ConfigStoreTests {
    private func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func oldConfigWithoutNewFieldsKeepsUserValues() throws {
        let dir = tempDir()
        let old = """
        {"profiles":[{"id":"p1","name":"我的","provider":"vertex","model":"gemini-3.5-flash-lite","baseURL":"","apiKey":"","enableWebSearchByDefault":true}],
         "activeProfileId":"p1","commands":[],"theme":"dark","canvasArt":"mist","systemPrompt":"x",
         "askHotkey":{"keyCode":0,"modifiers":0,"display":""},
         "screenshotHotkey":{"keyCode":1,"modifiers":4352,"display":"⌃⌘S"},
         "quickAskHotkey":{"keyCode":0,"modifiers":0,"display":""}}
        """
        try Data(old.utf8).write(to: dir.appendingPathComponent("config.json"))
        let store = ConfigStore(directory: dir)
        #expect(store.config.profiles.first?.name == "我的")
        #expect(store.config.theme == "dark")
        #expect(store.config.screenshotHotkey.display == "⌃⌘S")
        #expect(store.config.hotkeyPlacement == .cursor)
    }

    @Test func damagedConfigIsBackedUpNotOverwritten() throws {
        let dir = tempDir()
        try Data("{ not json".utf8).write(to: dir.appendingPathComponent("config.json"))
        _ = ConfigStore(directory: dir)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(files.contains { $0.hasPrefix("config.damaged-") })
    }

    /// 文件在、但这次读不出来：不能用默认值盖掉；能读了就接着用原来的
    @Test func unreadableConfigIsNeverOverwritten() throws {
        let dir = tempDir(), file = dir.appendingPathComponent("config.json")
        #expect(ConfigStore(directory: dir).mutate { $0.systemPrompt = "我的提示" })
        let original = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        let store = ConfigStore(directory: dir)
        #expect(!store.mutate { $0.theme = "dark" })
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try Data(contentsOf: file) == original)
        #expect(store.mutate { $0.theme = "dark" })
        #expect(store.config.systemPrompt == "我的提示" && store.config.theme == "dark")
    }

    @Test func mutatePersistsAndNotifies() {
        let dir = tempDir()
        let store = ConfigStore(directory: dir)
        var seen: [String] = []
        store.observe { old, new in seen.append("\(old.theme)->\(new.theme)") }
        #expect(store.mutate { $0.theme = "dark" })
        #expect(store.mutate { $0.theme = "dark" })
        #expect(seen == ["system->dark"])
        #expect(ConfigStore(directory: dir).config.theme == "dark")
    }
}

@Suite struct SpringValueTests {
    @Test func settlesAtTargetAndKeepsVelocityOnRetarget() {
        var s = SpringValue(0, spring: Spring(duration: 0.4, bounce: 0.2))
        s.target = 100
        for _ in 0..<12 { s.step(1 / 120) }
        let v = s.velocity
        #expect(v > 0)
        s.target = 0
        #expect(s.velocity == v)
        for _ in 0..<600 { s.step(1 / 120) }
        #expect(s.isSettled && s.value == 0)
    }
}
