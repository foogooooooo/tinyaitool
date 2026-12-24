import SwiftUI

/// 渲染一条回答。接口固定，实现见任务说明。
struct MarkdownView: View {
    var text: String
    /// true 时新到的文字淡入；变成 false 后内容可整段选中
    var isStreaming: Bool = false
    var textSize: Double = 13.5

    var body: some View {
        Text(text).font(.system(size: textSize)).textSelection(.enabled)
    }
}
