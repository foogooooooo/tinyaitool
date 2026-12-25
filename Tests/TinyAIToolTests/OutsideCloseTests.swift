import CoreGraphics
import Testing
@testable import TinyAITool

@Suite struct OutsideCloseTests {
    private let icon = CGPoint(x: 1200, y: 1105)

    /// 监听先收起，图标的动作几毫秒后到：不能又打开
    @Test func sameClickDoesNotReopen() {
        var c = OutsideClose()
        c.note(at: icon, time: 10)
        let same = c.consume(at: icon, time: 10.01)
        #expect(same)
    }

    @Test func nextClickOpensAgain() {
        var c = OutsideClose()
        c.note(at: icon, time: 10)
        _ = c.consume(at: icon, time: 10.01)
        let same = c.consume(at: icon, time: 10.2)
        #expect(!same)
    }

    @Test func clickElsewhereThenIconOpens() {
        var c = OutsideClose()
        c.note(at: CGPoint(x: 400, y: 300), time: 10)
        let same = c.consume(at: icon, time: 10.2)
        #expect(!same)
    }

    @Test func oldCloseIsForgotten() {
        var c = OutsideClose()
        c.note(at: icon, time: 10)
        let same = c.consume(at: icon, time: 11)
        #expect(!same)
    }
}
