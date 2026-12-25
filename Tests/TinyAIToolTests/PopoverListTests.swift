import CoreGraphics
import Testing
@testable import TinyAITool

@Suite struct PopoverListTests {
    private let long = PopoverListLayout(count: 12, step: 43, fullRows: 7)

    @Test func showsHalfRowOnlyWhenThereIsMore() {
        #expect(PopoverListLayout(count: 7, step: 43, fullRows: 7).height == CGFloat(300))
        #expect(long.height == CGFloat(322.5))
        #expect(PopoverListLayout(count: 0, step: 43, fullRows: 7).height == 0)
    }

    @Test func shortListNeverScrolls() {
        let short = PopoverListLayout(count: 5, step: 43, fullRows: 7)
        #expect((0..<5).allSatisfy { short.scrollTarget(for: $0, offset: 0) == nil })
        #expect(long.scrollTarget(for: 99, offset: 0) == nil)
    }

    /// 从任意一行跳到任意一行：选中行完整可见，且不压在渐隐区里；看得见就不动
    @Test func selectedRowIsAlwaysClearOfTheFade() {
        let range = 12 * 43 - 1 - long.height
        for from in 0..<12 {
            let start = long.scrollTarget(for: from, offset: 0) ?? 0
            for to in 0..<12 {
                let y = long.scrollTarget(for: to, offset: start) ?? start
                let top = CGFloat(to) * 43 - y, bottom = top + 42
                #expect(y >= 0 && y <= range + 0.01)
                #expect(top >= (y > 0 ? EdgeFade.height - 1 : 0) && bottom <= long.height - (y < range - 1 ? EdgeFade.height - 1 : 0) + 0.01)
                #expect(long.scrollTarget(for: to, offset: y) == nil)
            }
        }
    }

    @Test func thumbCoversTheVisiblePart() throws {
        #expect(SlimScrollerMetrics(offset: 0, content: 200, container: 200).thumb == nil)
        let top = try #require(SlimScrollerMetrics(offset: 0, content: 400, container: 200).thumb)
        let end = try #require(SlimScrollerMetrics(offset: 200, content: 400, container: 200).thumb)
        #expect(top.y == 4 && abs(end.y + end.height - 196) < 0.01 && top.height == 96)
        let pulled = try #require(SlimScrollerMetrics(offset: 230, content: 400, container: 200).thumb)
        #expect(pulled.height < end.height && abs(pulled.y + pulled.height - 196) < 0.01)
    }
}
