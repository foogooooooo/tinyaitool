import SwiftUI

/// 「怎么用」里的小示意图。平时停在做完的样子；鼠标移上来，把这个动作演一遍。
struct HowToSketch: View {
    enum Kind { case menuBar, selection, controlClick, screenshot }

    let kind: Kind
    var playing = false
    @State private var t: CGFloat = 1

    static let size = CGSize(width: 92, height: 58)

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch kind {
            case .menuBar: MenuBarSketch(t: t)
            case .selection: SelectionSketch(t: t)
            case .controlClick: ControlClickSketch(t: t)
            case .screenshot: ScreenshotSketch(t: t)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Theme.slot)
        .clipShape(.rect(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        .onChange(of: playing) { _, on in
            guard on, !Motion.isReduced else { return }
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { t = 0 }
            withAnimation(.easeInOut(duration: 1.05)) { t = 1 }
        }
        .accessibilityHidden(true)
    }
}

/// 把 0…1 的总进度切出一段来用
private func part(_ t: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat { min(1, max(0, (t - from) / (to - from))) }

/// 一行假文字
private struct Bar: View {
    var width: CGFloat
    var color: Color = Theme.textMuted.opacity(0.28)
    var body: some View { Capsule().fill(color).frame(width: width, height: 3) }
}

private struct Pointer: View {
    var body: some View {
        Image(systemName: "cursorarrow").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text)
    }
}

/// 右键菜单：第一项亮着
private struct MiniMenu: View {
    var rows: [CGFloat]
    var sparkle = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2.5) {
                if sparkle { Image(systemName: "sparkles").font(.system(size: 5.5, weight: .bold)).foregroundStyle(.white) }
                Capsule().fill(.white.opacity(0.95)).frame(width: rows[0], height: 3)
            }
            .padding(.horizontal, 3)
            .frame(width: 34, height: 9, alignment: .leading)
            .background(Theme.accentFill, in: .rect(cornerRadius: 2.5))
            ForEach(Array(rows.dropFirst().enumerated()), id: \.offset) { _, w in Bar(width: w).padding(.leading, 3) }
        }
        .padding(3)
        .background(Theme.sketch, in: .rect(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line, lineWidth: 0.5))
        .shadow(color: Theme.shadow.opacity(0.7), radius: 3, x: 0.5, y: 2)
    }
}

private struct MenuBarSketch: View, Animatable {
    var t: CGFloat
    nonisolated var animatableData: CGFloat { get { t } set { t = newValue } }

    var body: some View {
        let drop = part(t, 0.25, 0.75)
        let ease = 1 - pow(1 - drop, 3)
        ZStack(alignment: .topTrailing) {
            HStack(spacing: 4) {
                Spacer()
                Bar(width: 7)
                Image(systemName: "sparkles").font(.system(size: 7.5, weight: .bold)).foregroundStyle(Theme.accentInk)
                    .compositingGroup()
                    .scaleEffect(1 + 0.35 * sin(.pi * part(t, 0.02, 0.3)))
                Bar(width: 7)
                Bar(width: 12)
            }
            .padding(.trailing, 7)
            .frame(width: 92, height: 11)
            .background(Theme.sketch)
            VStack(alignment: .leading, spacing: 4) {
                Bar(width: 30)
                Bar(width: 22)
                RoundedRectangle(cornerRadius: 3).fill(Theme.slotStrong).frame(width: 42, height: 8)
            }
            .padding(5)
            .background(Theme.sketch, in: .rect(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line, lineWidth: 0.5))
            .shadow(color: Theme.shadow.opacity(0.8), radius: 4, x: 1, y: 3)
            .scaleEffect(x: 0.12 + 0.88 * ease, y: 0.12 + 0.88 * ease, anchor: UnitPoint(x: 0.62, y: 0))
            .opacity(part(t, 0.22, 0.4))
            .offset(x: -14, y: 11 + 6 * ease)
        }
    }
}

private struct SelectionSketch: View, Animatable {
    var t: CGFloat
    nonisolated var animatableData: CGFloat { get { t } set { t = newValue } }

    var body: some View {
        let sweep = part(t, 0.05, 0.45)
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 5) {
                Bar(width: 62)
                Bar(width: 70)
                Bar(width: 52)
                Bar(width: 66)
                Bar(width: 40)
            }
            .padding(9)
            RoundedRectangle(cornerRadius: 2).fill(Theme.accent.opacity(0.28)).frame(width: 60 * sweep, height: 9).offset(x: 7, y: 14)
            MiniMenu(rows: [16, 20, 14])
                .scaleEffect(0.8 + 0.2 * part(t, 0.55, 0.75), anchor: .topLeading)
                .opacity(part(t, 0.55, 0.7))
                .offset(x: 46, y: 21)
            Pointer().offset(x: 8 + 34 * sweep, y: 15)
        }
    }
}

private struct ControlClickSketch: View, Animatable {
    var t: CGFloat
    nonisolated var animatableData: CGFloat { get { t } set { t = newValue } }

    var body: some View {
        let press = sin(.pi * part(t, 0.05, 0.45))
        ZStack(alignment: .topLeading) {
            Text("⌃").font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(Theme.text)
                .frame(width: 20, height: 19)
                .background(Theme.knobCap, in: .rect(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line, lineWidth: 0.5))
                .shadow(color: Theme.shadow.opacity(0.6), radius: 1, y: 1.5 * (1 - press))
                .offset(x: 12, y: 13 + 1.5 * press)
            Image(systemName: "computermouse").font(.system(size: 15, weight: .regular)).foregroundStyle(Theme.textSecondary)
                .scaleEffect(1 - 0.08 * sin(.pi * part(t, 0.25, 0.55)))
                .offset(x: 14, y: 35)
            MiniMenu(rows: [16, 20, 14, 18])
                .scaleEffect(0.8 + 0.2 * part(t, 0.5, 0.72), anchor: .topLeading)
                .opacity(part(t, 0.5, 0.65))
                .offset(x: 45, y: 9)
        }
    }
}

private struct ScreenshotSketch: View, Animatable {
    var t: CGFloat
    nonisolated var animatableData: CGFloat { get { t } set { t = newValue } }

    var body: some View {
        let grow = 1 - pow(1 - part(t, 0.1, 0.7), 2)
        let w = 8 + 46 * grow, h = 6 + 24 * grow
        ZStack(alignment: .topLeading) {
            picture
            Theme.text.opacity(0.30)
            picture.mask(alignment: .topLeading) { Rectangle().frame(width: w, height: h).offset(x: 18, y: 14) }
            Rectangle().strokeBorder(Color.white, lineWidth: 1).frame(width: w, height: h).offset(x: 18, y: 14)
            Image(systemName: "plus").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 1)
                .offset(x: 18 + w - 6, y: 14 + h - 7)
        }
    }

    private var picture: some View {
        ZStack(alignment: .topLeading) {
            Theme.sketch
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array([10.0, 18, 13, 24, 16].enumerated()), id: \.offset) { i, v in
                    RoundedRectangle(cornerRadius: 1.5).fill(i == 3 ? Theme.accentFill : Theme.accent.opacity(0.35)).frame(width: 6, height: v)
                }
            }
            .frame(width: 46, height: 26, alignment: .bottom)
            .offset(x: 22, y: 15)
            Bar(width: 34).offset(x: 8, y: 6)
            Bar(width: 60).offset(x: 8, y: 48)
        }
        .frame(width: 92, height: 58)
    }
}
