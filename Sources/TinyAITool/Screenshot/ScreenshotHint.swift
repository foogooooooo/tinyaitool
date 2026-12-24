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

    var body: some View {
        HStack(spacing: 8) {
            Text("拖动框选")
            dot
            Text("单击截窗口")
            dot
            HStack(spacing: 5) {
                KeyCap(text: "Esc")
                Text("取消")
            }
        }
        .font(Theme.label)
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 16)
        .frame(height: 34)
        .floatingGlass(in: .capsule)
        .padding(24)
        .opacity(model.isVisible ? 1 : 0)
        .offset(y: model.isVisible || model.reducesMotion ? 0 : -Motion.contentOffset)
        .scaleEffect(model.isVisible || model.reducesMotion ? 1 : 0.94, anchor: .top)
        .accessibilityElement(children: .combine)
    }

    private var dot: some View {
        Circle().fill(Theme.textMuted.opacity(0.6)).frame(width: 2.5, height: 2.5)
    }
}
