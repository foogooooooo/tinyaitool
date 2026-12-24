import SwiftUI

/// 渲染一条回答。
struct MarkdownView: View {
    var text: String
    /// true 时新到的文字淡入；变成 false 后把还没闭合的符号按原文定稿
    var isStreaming: Bool = false
    var textSize: Double = 13.5

    var body: some View {
        MarkdownRepresentable(text: text, isStreaming: isStreaming, textSize: textSize)
    }
}

private struct MarkdownRepresentable: NSViewRepresentable {
    var text: String
    var isStreaming: Bool
    var textSize: Double

    func makeNSView(context: Context) -> MarkdownDocumentView { MarkdownDocumentView(frame: .zero) }

    func updateNSView(_ view: MarkdownDocumentView, context: Context) {
        view.apply(text: text, isStreaming: isStreaming, textSize: textSize)
    }

    /// 高度由排版结果直接给出：同一次更新里就是最终值，不会先给一个再改
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MarkdownDocumentView, context: Context) -> CGSize? {
        nsView.apply(text: text, isStreaming: isStreaming, textSize: textSize)
        let width: CGFloat = if let w = proposal.width, w.isFinite { w } else { nsView.document.width > 0 ? nsView.document.width : 560 }
        return CGSize(width: width, height: nsView.fit(width: width))
    }
}
