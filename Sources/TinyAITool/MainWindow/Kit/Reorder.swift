import SwiftUI

/// 拖动排序。拖的那块浮起来跟着手走，其余的让位；松手滑进空位再真正改顺序。
@MainActor
@Observable
final class ReorderState<ID: Hashable> {
    private(set) var dragging: ID?
    private(set) var offset: CGFloat = 0
    private(set) var target = 0
    private(set) var lifted = false
    @ObservationIgnored private var order: [ID] = []
    @ObservationIgnored private var frames: [ID: CGRect] = [:]
    @ObservationIgnored private var source = 0
    @ObservationIgnored private var axis: Axis = .vertical
    @ObservationIgnored private var spacing: CGFloat = 0

    func begin(_ id: ID, order: [ID], frames: [ID: CGRect], axis: Axis, spacing: CGFloat) {
        guard dragging == nil, let i = order.firstIndex(of: id) else { return }
        self.order = order
        self.frames = frames
        self.axis = axis
        self.spacing = spacing
        source = i
        target = i
        offset = 0
        dragging = id
        withAnimation(Motion.resolve(Motion.release)) { lifted = true }
    }

    func update(_ translation: CGFloat) {
        guard let id = dragging, let f = frames[id] else { return }
        offset = translation
        // 中心越过邻居的中线才换位
        let c = mid(f) + translation
        var t = source
        for (i, other) in order.enumerated() where i != source {
            guard let o = frames[other] else { continue }
            if i > source, c > mid(o) { t = max(t, i) }
            if i < source, c < mid(o) { t = min(t, i) }
        }
        if t != target { withAnimation(Motion.resolve(Motion.layout)) { target = t } }
    }

    func end(commit: @escaping (_ from: Int, _ to: Int) -> Void) {
        guard dragging != nil else { return }
        let from = source, to = target
        withAnimation(Motion.resolve(Motion.slide), completionCriteria: .logicallyComplete) {
            offset = landing
            lifted = false
        } completion: {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                self.dragging = nil
                self.offset = 0
                if from != to { commit(from, to) }
            }
        }
    }

    /// 某一项现在该挪多少
    func shift(_ id: ID) -> CGFloat {
        guard let dragging, let i = order.firstIndex(of: id) else { return 0 }
        if id == dragging { return offset }
        let step = length(frames[dragging]) + spacing
        if source < target, i > source, i <= target { return -step }
        if source > target, i >= target, i < source { return step }
        return 0
    }

    /// 松手后该滑到的位置：越过了几个，就挪几个的长度
    private var landing: CGFloat {
        guard source != target else { return 0 }
        let passed = source < target ? order[(source + 1)...target] : order[target..<source]
        let total = passed.reduce(0) { $0 + length(frames[$1]) + spacing }
        return source < target ? total : -total
    }

    private func mid(_ r: CGRect) -> CGFloat { axis == .vertical ? r.midY : r.midX }
    private func length(_ r: CGRect?) -> CGFloat { (axis == .vertical ? r?.height : r?.width) ?? 0 }
}

/// 让一项可以拖着换位置
struct Reorderable<ID: Hashable>: ViewModifier {
    var id: ID
    var order: [ID]
    var axis: Axis
    var spacing: CGFloat
    var state: ReorderState<ID>
    @Binding var frames: [ID: CGRect]
    var isEnabled = true
    var commit: (Int, Int) -> Void

    func body(content: Content) -> some View {
        let mine = state.dragging == id
        let shift = state.shift(id)
        content
            .modifier(SlotFrames(id: id, space: "reorder", frames: $frames))
            .scaleEffect(mine && state.lifted && !Motion.isReduced ? 1.02 : 1)
            .shadow(color: Theme.shadow.opacity(mine && state.lifted ? 0.8 : 0), radius: 12, x: 2, y: 7)
            .offset(x: axis == .horizontal ? shift : 0, y: axis == .vertical ? shift : 0)
            .zIndex(mine ? 1 : 0)
            // 比里面的按钮优先：挪动超过 5pt 就算拖，不会误触成点击
            .highPriorityGesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .named("reorderHost"))
                    .onChanged { d in
                        if state.dragging == nil { state.begin(id, order: order, frames: frames, axis: axis, spacing: spacing) }
                        guard state.dragging == id else { return }
                        state.update(axis == .vertical ? d.translation.height : d.translation.width)
                    }
                    .onEnded { _ in if state.dragging == id { state.end(commit: commit) } },
                including: isEnabled && order.count > 1 ? .all : .subviews
            )
    }
}
