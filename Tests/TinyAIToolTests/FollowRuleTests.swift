import AppKit
import Testing
@testable import TinyAITool

@Suite struct FollowRuleTests {
    /// 真实录到过：没人碰鼠标，布局自己往上回跳。以前会从此不再跟随
    @Test func layoutJitterKeepsFollowing() {
        let old = Hidden(above: 60, below: 0), new = Hidden(above: 20, below: 40)
        #expect(FollowRule.next(isFollowing: true, from: old, to: new, source: .layout))
        #expect(!FollowRule.next(isFollowing: false, from: old, to: new, source: .layout))
    }

    @Test(arguments: [FollowRule.Source.user, .idle]) func movingUpStopsFollowing(_ source: FollowRule.Source) {
        // 只往上翻一点点也算，不和用户抢
        #expect(!FollowRule.next(isFollowing: true, from: Hidden(above: 100, below: 0), to: Hidden(above: 95, below: 5), source: source))
    }

    @Test func shorterContentIsNotMovingUp() {
        #expect(FollowRule.next(isFollowing: true, from: Hidden(above: 100, below: 0), to: Hidden(above: 40, below: 0), source: .user))
    }

    @Test func returningToBottomResumes() {
        let from = Hidden(above: 50, below: 50)
        #expect(FollowRule.next(isFollowing: false, from: from, to: Hidden(above: 80, below: 20), source: .user))
        #expect(!FollowRule.next(isFollowing: false, from: from, to: Hidden(above: 60, below: 40), source: .user))
    }

    /// 用户的手还在滚轮上时，新内容长出来不算用户离开了底部
    @Test func growthWhileTouchingKeepsFollowing() {
        #expect(FollowRule.next(isFollowing: true, from: Hidden(above: 100, below: 0), to: Hidden(above: 100, below: 60), source: .user))
    }

    @Test func doesNotScrollWhilePanelCanStillGrow() {
        // 内容 300、上限 500，面板现在才长到 260
        #expect(FollowRule.target(Hidden(above: 0, below: 40, content: 300), maxHeight: 500) == 0)
    }

    @Test func scrollsOnlyWhatWillNotFit() {
        // 内容 520、上限 500，面板还在从 480 往 500 长：最后只差 20
        #expect(FollowRule.target(Hidden(above: 0, below: 40, content: 520), maxHeight: 500) == 20)
        // 不要求超出现在能滚到的位置，系统会截断并当成没变化
        #expect(FollowRule.target(Hidden(above: 10, below: 5, content: 700), maxHeight: 500) == 15)
    }
}

@MainActor @Suite struct ComposerMeasureTests {
    /// 刚创建时宽度是 0，量不了高度；有了宽度、或面板被拖宽拖窄，都要重新量
    @Test func widthChangeAsksForMeasure() {
        _ = NSApplication.shared
        let view = DraftTextView(usingTextLayoutManager: true)
        var calls = 0
        view.onWidthChange = { calls += 1 }
        view.setFrameSize(NSSize(width: 300, height: 20))
        #expect(calls == 1)
        view.setFrameSize(NSSize(width: 300, height: 60))
        #expect(calls == 1)
        view.setFrameSize(NSSize(width: 240, height: 60))
        #expect(calls == 2)
    }
}
