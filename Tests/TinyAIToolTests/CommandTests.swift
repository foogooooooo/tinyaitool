import Foundation
import Testing
@testable import TinyAITool

@Suite struct CommandMatcherTests {
    private func commands(_ labels: String...) -> [QuickCommand] {
        labels.map { QuickCommand(id: $0, label: $0, prompt: "", autoWebSearch: false) }
    }
    private let defaults = AppConfig.makeDefault().commands

    private func labels(_ q: String, _ list: [QuickCommand]? = nil) -> [String] {
        CommandMatcher.match(q, in: list ?? defaults).map(\.label)
    }

    @Test func emptyQueryKeepsOrder() {
        #expect(CommandMatcher.match("", in: defaults) == defaults)
        #expect(CommandMatcher.match("  ", in: defaults) == defaults)
    }

    @Test func initialsAndFullPinyin() {
        #expect(labels("fy") == ["翻译一下"])
        #expect(labels("FY") == ["翻译一下"])
        #expect(labels("ｆｙ") == ["翻译一下"])
        #expect(labels("fanyi") == ["翻译一下"])
        #expect(labels("fan yi") == ["翻译一下"])
        #expect(labels("zxdt") == ["查最新动态"])
        #expect(labels("zuixin") == ["查最新动态"])
        #expect(labels("shenme") == ["这是什么"])
        // 不能从拼音中间开始：an 不该匹配「翻」
        #expect(labels("anyi").isEmpty)
        #expect(labels("zzz").isEmpty)
    }

    @Test func rankingOrder() {
        // 查询 f：前缀 → 包含 → 首字母；同档按原顺序
        let list = commands("翻译", "my pdf", "File", "分析", "格式")
        #expect(labels("f", list) == ["File", "my pdf", "翻译", "分析"])
        // 全拼排在首字母后面
        let mixed = commands("法语", "发音", "Fa", "分啊")
        #expect(labels("fa", mixed) == ["Fa", "分啊", "法语", "发音"])
        #expect(labels("一下", commands("翻译一下", "一下子")) == ["一下子", "翻译一下"])
    }

    @Test func umlautAndMixedLabels() {
        let list = commands("绿色说明", "GitHub 说明")
        #expect(labels("lvse", list) == ["绿色说明"])
        #expect(labels("luse", list) == ["绿色说明"])
        #expect(labels("gsm", list) == ["GitHub 说明"])
        #expect(labels("hub说", list) == ["GitHub 说明"])
    }

    @Test func safeFromManyThreads() async {
        let list = defaults
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<50 { group.addTask { CommandMatcher.match("fy", in: list).first?.id == "translate" } }
            for await ok in group { #expect(ok) }
        }
    }
}

@Suite struct PromptBuilderTests {
    private let command = QuickCommand(id: "x", label: "翻译", prompt: "请翻译。", autoWebSearch: false)

    @Test func composesLikeTheOldVersion() {
        #expect(PromptBuilder.compose(command: command, body: "hello\nworld") == "请翻译。\n\n---\nhello\nworld")
        #expect(PromptBuilder.compose(command: command, body: "  hello \n") == "请翻译。\n\n---\nhello")
        #expect(PromptBuilder.compose(command: command, body: "") == "请翻译。")
        #expect(PromptBuilder.compose(command: command, body: " \n ") == "请翻译。")
    }
}
