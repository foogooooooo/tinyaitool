import CoreGraphics
import Testing
@testable import TinyAITool

@Suite struct SelectionAnchorTests {
    @Test func flipsToCocoaCoordinates() {
        let r = SelectionCapture.usableAnchor(axRect: CGRect(x: 100, y: 200, width: 80, height: 20), primaryHeight: 1117, mouse: CGPoint(x: 150, y: 900))
        #expect(r == CGRect(x: 100, y: 897, width: 80, height: 20))
    }

    @Test(arguments: [CGRect.zero, CGRect(x: 0, y: 1117, width: 0, height: 0), CGRect(x: 0, y: 0, width: 900, height: 5000)])
    func rejectsNonsense(rect: CGRect) {
        #expect(SelectionCapture.usableAnchor(axRect: rect, primaryHeight: 1117, mouse: .zero) == nil)
    }

    /// 有些 App 会返回窗口左上角之类的假位置
    @Test func rejectsRectFarFromMouse() {
        #expect(SelectionCapture.usableAnchor(axRect: CGRect(x: 0, y: 0, width: 80, height: 20), primaryHeight: 1117, mouse: CGPoint(x: 900, y: 300)) == nil)
    }
}
