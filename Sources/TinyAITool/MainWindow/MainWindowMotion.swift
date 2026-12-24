import SwiftUI

/// 主界面专用的动效参数，都从 `Motion` 的那几条派生
extension Motion {
    /// 选中块滑动：前沿先到、后沿跟上，中间自然拉长；两条合起来就是 `slide`
    static let slideLead = Animation.spring(duration: 0.27, bounce: 0.20)
    static let slideTail = Animation.spring(duration: 0.43, bounce: 0.16)
    /// 开关里的滑块
    static let toggle = Animation.spring(duration: 0.30, bounce: 0.24)
    /// 换底图、换明暗
    static let canvasFade = Animation.easeInOut(duration: 0.45)
    /// 一笔画出来的勾
    static let drawCheck = Animation.easeOut(duration: 0.26).delay(0.08)
    /// 键帽落下
    static let capDrop = Animation.spring(duration: 0.34, bounce: 0.34)
    /// 旧页面让位
    static let pageOut = Animation.easeOut(duration: 0.09)
}

/// 一块块错开淡入：原地 + 很短的一段上移，不整页滑动
private struct StaggerIn: ViewModifier {
    let index: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || Motion.isReduced ? 0 : Motion.contentOffset)
            .onAppear {
                withAnimation(Motion.resolve(Motion.content).delay(Motion.isReduced ? 0 : Double(index) * Motion.contentStagger)) { shown = true }
            }
    }
}

extension View {
    func staggerIn(_ index: Int) -> some View { modifier(StaggerIn(index: index)) }
}

/// 列表行、展开区的出现与消失：只淡入淡出
extension AnyTransition {
    static var quietFade: AnyTransition {
        .asymmetric(insertion: .opacity.animation(Motion.resolve(Motion.content).delay(0.05)),
                    removal: .opacity.animation(Motion.pageOut))
    }
}
