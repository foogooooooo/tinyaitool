import Foundation
import Testing
@testable import TinyAITool

@Suite struct MainWindowProfileTests {
    private func profile(_ preset: String, _ id: String, key: String = "k", name: String? = nil) -> APIProfile {
        var p = ProfileOps.make(ProviderPreset.find(preset)!, existing: [], id: id)
        p.apiKey = key
        if let name { p.name = name }
        return p
    }

    private func config(_ profiles: [APIProfile], active: String) -> AppConfig {
        var c = AppConfig.makeDefault()
        c.profiles = profiles
        c.activeProfileId = active
        return c
    }

    // MARK: 换服务商

    @Test func switchingProviderNeverLosesKey() {
        for from in ProviderPreset.all {
            for to in ProviderPreset.all {
                let p = profile(from.id, "p", key: "my-key")
                #expect(ProfileOps.apply(to, to: p).apiKey == "my-key", "\(from.id) → \(to.id)")
            }
        }
    }

    @Test func switchingProviderFillsAddressAndModel() {
        let next = ProfileOps.apply(ProviderPreset.find("deepseek")!, to: profile("gemini", "p"))
        #expect(next.provider == .openai)
        #expect(next.presetId == "deepseek")
        #expect(next.baseURL == ProviderPreset.find("deepseek")!.baseURL)
        #expect(next.model == ProviderPreset.find("deepseek")!.defaultModel)
    }

    @Test func switchingBackRestoresOwnAddressAndModel() {
        let back = ProfileOps.apply(ProviderPreset.find("openai")!, to: profile("deepseek", "p"),
                                    remembered: .init(baseURL: "https://proxy.example.com/v1", model: "my-model"))
        #expect(back.baseURL == "https://proxy.example.com/v1")
        #expect(back.model == "my-model")
    }

    @Test func switchingProviderKeepsOwnNameButReplacesAutomaticOne() {
        let deepseek = ProviderPreset.find("deepseek")!
        #expect(ProfileOps.apply(deepseek, to: profile("gemini", "p", name: "公司用")).name == "公司用")
        #expect(ProfileOps.apply(deepseek, to: profile("gemini", "p")).name == "DeepSeek")
    }

    @Test func switchingThroughVertexKeepsProject() {
        var p = profile("vertex", "p", key: "")
        p.vertexProject = "my-project"
        let away = ProfileOps.apply(ProviderPreset.find("openai")!, to: p)
        let back = ProfileOps.apply(ProviderPreset.find("vertex")!, to: away, detectedProject: "other-project")
        #expect(back.vertexProject == "my-project")
        #expect(back.vertexRegion == "global")
    }

    // MARK: 删除

    @Test func lastProfileCannotBeRemoved() {
        var c = config([profile("gemini", "a")], active: "a")
        #expect(ProfileOps.remove("a", from: &c, isReady: { _ in true }) == .refusedLast)
        #expect(c.profiles.count == 1)
    }

    @Test func removingActiveSwitchesToOneThatWorks() {
        var c = config([profile("gemini", "a"), profile("deepseek", "b", key: ""), profile("openai", "c")], active: "a")
        let r = ProfileOps.remove("a", from: &c) { !$0.apiKey.isEmpty }
        #expect(r == .removed(next: "c", switchedTo: "c"))
        #expect(c.activeProfileId == "c")
        #expect(c.activeProfile?.id == "c")
    }

    @Test func removingActiveWithNoneReadyFallsBackToNeighbor() {
        var c = config([profile("gemini", "a"), profile("deepseek", "b"), profile("openai", "c")], active: "c")
        #expect(ProfileOps.remove("c", from: &c, isReady: { _ in false }) == .removed(next: "b", switchedTo: "b"))
        #expect(c.activeProfileId == "b")
    }

    @Test func removingOtherKeepsActive() {
        var c = config([profile("gemini", "a"), profile("deepseek", "b")], active: "a")
        #expect(ProfileOps.remove("b", from: &c, isReady: { _ in true }) == .removed(next: "a", switchedTo: nil))
        #expect(c.activeProfileId == "a")
        #expect(ProfileOps.remove("nope", from: &c, isReady: { _ in true }) == .notFound)
    }

    // MARK: 复制、起名、排序

    @Test func duplicateSitsRightAfterWithNewName() {
        var c = config([profile("gemini", "a"), profile("deepseek", "b")], active: "a")
        #expect(ProfileOps.duplicate("a", in: &c, newID: "a2") == "a2")
        #expect(c.profiles.map(\.id) == ["a", "a2", "b"])
        #expect(c.profiles[1].name == "Gemini 2")
        #expect(c.profiles[1].apiKey == "k")
        #expect(c.activeProfileId == "a")
        #expect(ProfileOps.duplicate("a", in: &c, newID: "a3") == "a3")
        #expect(c.profiles[1].name == "Gemini 3")
    }

    @Test func reposition() {
        var a = ["a", "b", "c", "d"]
        a.reposition(from: 0, to: 2)
        #expect(a == ["b", "c", "a", "d"])
        a.reposition(from: 3, to: 0)
        #expect(a == ["d", "b", "c", "a"])
        a.reposition(from: 9, to: 0)
        a.reposition(from: 0, to: 9)
        #expect(a == ["d", "b", "c", "a"])
    }

    // MARK: 还差什么

    @Test func missingField() {
        #expect(ProfileOps.missingField(profile("gemini", "p"), hasLocalLogin: false) == nil)
        #expect(ProfileOps.missingField(profile("gemini", "p", key: "  "), hasLocalLogin: false) == "还没填 API Key")
        // 本机跑的不需要 Key
        #expect(ProfileOps.missingField(profile("ollama", "p", key: ""), hasLocalLogin: false) == nil)
        #expect(ProfileOps.missingField(profile("deepseek", "p", key: ""), hasLocalLogin: false) == "还没填 API Key")
        var vertex = profile("vertex", "p", key: "")
        #expect(ProfileOps.missingField(vertex, hasLocalLogin: false) == "这台 Mac 还没有登录 Google Cloud")
        #expect(ProfileOps.missingField(vertex, hasLocalLogin: true) == "还没填 Google Cloud 项目")
        vertex.vertexProject = "x"
        #expect(ProfileOps.missingField(vertex, hasLocalLogin: true) == nil)
        vertex.vertexAuthMode = "apikey"
        #expect(ProfileOps.missingField(vertex, hasLocalLogin: true) == "还没填 API Key")
        var custom = profile("custom", "p")
        custom.baseURL = ""
        #expect(ProfileOps.missingField(custom, hasLocalLogin: false) == "还没填接口地址")
        custom.baseURL = "https://ai.example.com/v1"
        custom.model = " "
        #expect(ProfileOps.missingField(custom, hasLocalLogin: false) == "还没选模型")
    }

    @Test func oldProfilesWithoutPresetAreRecognized() {
        var p = profile("deepseek", "p")
        p.presetId = nil
        #expect(ProviderPreset.infer(p).id == "deepseek")
        p.baseURL = "https://ai.example.com/v1"
        #expect(ProviderPreset.infer(p).id == "custom")
    }
}
