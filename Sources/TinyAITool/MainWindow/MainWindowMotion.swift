import SwiftUI

/// 主界面专用的动效参数，都从 `Motion` 的那几条派生
extension Motion {
    /// 选中块滑动：前沿先到、后沿跟上，中间自然拉长；两条合起来就是 `slide`
    static let slideLead = Animation.spring(duration: 0.27, bounce: 0.20)
    static let slideTail = Animation.spring(duration: 0.43, bounce: 0.16)
    /// 开关里的滑块
    static let toggle = Animation.spring(duration: 0.30, bounce: 0.24)
    /// 换底图
    static let canvasFade = Animation.easeInOut(duration: 0.45)
    /// 换明暗：中途对比最弱，要比换底图快
    static let themeFade = Animation.easeInOut(duration: 0.28)
    /// 一笔画出来的勾
    static let drawCheck = Animation.easeOut(duration: 0.26).delay(0.08)
    /// 键帽落下
    static let capDrop = Animation.spring(duration: 0.34, bounce: 0.34)
    /// 旧页面让位
    static let pageOut = Animation.easeOut(duration: 0.09)
}

/// 一块块错开淡入：原地 + 很短的一段上移，不整页滑动。每次切到这一页都重来一遍
private struct StaggerIn: ViewModifier {
    let index: Int
    @Environment(\.isPageActive) private var isActive
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || Motion.isReduced ? 0 : Motion.contentOffset)
            .onChange(of: isActive, initial: true) { _, on in
                guard on else { return }
                withAnimation(Motion.resolve(Motion.content).delay(Motion.isReduced ? 0 : Double(index) * Motion.contentStagger)) { shown = true }
            }
            .task(id: isActive) {
                // 等整页淡完再退回起点，下次进来接着用
                guard !isActive else { return }
                try? await Task.sleep(for: .milliseconds(160))
                if !Task.isCancelled { shown = false }
            }
    }
}

extension View {
    func staggerIn(_ index: Int) -> some View { modifier(StaggerIn(index: index)) }

    /// 某一块会变高变矮时，挂在整页上，下面的内容才会跟着一起挪。只挂在那一块里面，下面的会直接跳到终点
    func settles<V: Equatable>(on value: V) -> some View { animation(Motion.resolve(Motion.layout), value: value) }
}

/// 列表行、展开区的出现与消失：只淡入淡出
extension AnyTransition {
    static var quietFade: AnyTransition {
        .asymmetric(insertion: .opacity.animation(Motion.resolve(Motion.content).delay(0.05)),
                    removal: .opacity.animation(Motion.pageOut))
    }
}
