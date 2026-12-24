import CoreGraphics

/// 一块屏幕上的框选逻辑：只有状态，不碰界面。坐标全是屏幕像素。
struct SelectionMachine: Equatable {
    enum Phase: Equatable {
        /// 没按下：光标下的窗口亮着
        case hovering
        /// 按下了，还没超过 4pt
        case pressed
        case dragging
    }

    enum Release: Equatable {
        case ignored
        /// 没拖动：截光标下的窗口（或整个屏幕）
        case click
        case selection(PixelRect)
        /// 拖了但太小
        case misfire
    }

    let size: PixelSize
    let scale: CGFloat
    private(set) var phase: Phase = .hovering
    private(set) var pointer: PixelPoint
    /// 按下的位置
    private(set) var anchor: PixelPoint
    /// 选区跟着光标的那个角。平移夹到屏幕边之后会和光标错开一段，之后保持这段距离，不跳
    private(set) var head: PixelPoint
    private var headOffset = PixelPoint(x: 0, y: 0)
    private var pan: Pan?
    var isSquare = false

    private struct Pan: Equatable {
        var from: PixelPoint
        var anchor: PixelPoint
        var head: PixelPoint
        var rect: PixelRect
    }

    init(size: PixelSize, scale: CGFloat, pointer: PixelPoint) {
        self.size = size
        self.scale = scale
        self.pointer = size.clamp(pointer)
        anchor = self.pointer
        head = self.pointer
    }

    var isPanning: Bool { pan != nil }

    var selection: PixelRect? {
        phase == .dragging ? SelectionMath.rect(anchor: anchor, head: head, square: isSquare, in: size) : nil
    }

    mutating func move(to p: PixelPoint) {
        pointer = size.clamp(p)
        switch phase {
        case .hovering:
            break
        case .pressed:
            head = pointer
            if SelectionMath.exceedsClick(from: anchor, to: pointer, scale: scale) { phase = .dragging }
        case .dragging:
            if let pan {
                let d = SelectionMath.clampedOffset(pointer - pan.from, for: pan.rect, in: size)
                anchor = pan.anchor + d
                head = pan.head + d
            } else {
                head = size.clamp(pointer + headOffset)
            }
        }
    }

    mutating func nudge(dx: Int, dy: Int) { move(to: pointer + .init(x: dx, y: dy)) }

    mutating func press() {
        guard phase == .hovering else { return }
        phase = .pressed
        anchor = pointer
        head = pointer
        headOffset = .init(x: 0, y: 0)
        pan = nil
    }

    /// 按住空格平移
    mutating func setPanning(_ on: Bool) {
        if on {
            guard pan == nil, let rect = selection else { return }
            pan = Pan(from: pointer, anchor: anchor, head: head, rect: rect)
        } else if pan != nil {
            pan = nil
            headOffset = head - pointer
        }
    }

    mutating func release() -> Release {
        defer {
            phase = .hovering
            pan = nil
        }
        switch phase {
        case .hovering: return .ignored
        case .pressed: return .click
        case .dragging:
            guard let r = selection, !SelectionMath.isMisfire(r, scale: scale) else { return .misfire }
            return .selection(r)
        }
    }

    /// 放弃这一次拖动，回到悬停
    mutating func reset() {
        phase = .hovering
        pan = nil
    }
}
