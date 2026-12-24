import AppKit
import SwiftUI

@MainActor
@Observable
final class ScreenshotHintModel {
    var isVisible = false
    var reducesMotion = false
}

/// 顶部的提示胶囊：浮在画面上的一片玻璃
struct ScreenshotHint: View {
    var model: ScreenshotHintModel
    /// 四周的透明边，留给玻璃的投影
    static let margin: CGFloat = 24

    var body: some View {
        label
            .floatingGlass(in: .capsule)
            .padding(Self.margin)
            .opacity(model.isVisible ? 1 : 0)
            .offset(y: model.isVisible || model.reducesMotion ? 0 : -Motion.contentOffset)
            .scaleEffect(model.isVisible || model.reducesMotion ? 1 : 0.94, anchor: .top)
            .accessibilityElement(children: .combine)
    }

    /// 玻璃上的文字。单独拿出来，离屏检查排版时用（系统玻璃离屏画不出来）
    var label: some View {
        HStack(spacing: 8) {
            Text("拖动框选")
            dot
            Text("单击截窗口")
            dot
            HStack(spacing: 5) {
                KeyCap(text: "Esc").fixedSize()
                Text("取消")
            }
        }
        .font(Theme.label)
        .foregroundStyle(Theme.text)
        .fixedSize()
        .padding(.horizontal, 16)
        .frame(height: 34)
    }

    private var dot: some View {
        Circle().fill(Theme.textMuted.opacity(0.6)).frame(width: 2.5, height: 2.5)
    }
}
