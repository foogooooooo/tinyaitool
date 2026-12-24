import AppKit
import SwiftUI

/// App 图标。图标四周自带一圈留白，这里按看得见的部分对齐。
struct AppIconImage: View {
    /// 看得见的边长
    var size: CGFloat

    var body: some View {
        let full = size * 256 / 206
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: full, height: full)
            .padding(-(full - size) / 2)
            .accessibilityHidden(true)
    }
}

/// 第一次打开时说清：这是什么、以后去哪找它。图标像水滴一样落下来，压扁一点再弹回。
struct WelcomeHero: View {
    @State private var landed = 0
    @Environment(\.isPageActive) private var isActive

    private struct Drop {
        var y: CGFloat = 0
        var squash: CGFloat = 0
        var opacity = 1.0
    }

    var body: some View {
        HStack(spacing: 16) {
            AppIconImage(size: 54)
                .shadow(color: Theme.shadow.opacity(0.7), radius: 8, x: 1, y: 4)
                .keyframeAnimator(initialValue: Drop(), trigger: landed) { icon, d in
                    icon.scaleEffect(x: 1 + d.squash, y: 1 - d.squash, anchor: .bottom).offset(y: d.y).opacity(d.opacity)
                } keyframes: { _ in
                    KeyframeTrack(\.y) {
                        MoveKeyframe(-26)
                        CubicKeyframe(0, duration: 0.26, startVelocity: 0, endVelocity: 190)
                    }
                    KeyframeTrack(\.squash) {
                        MoveKeyframe(-0.07)
                        LinearKeyframe(-0.04, duration: 0.25)
                        CubicKeyframe(0.085, duration: 0.08)
                        SpringKeyframe(0, duration: 0.5, spring: Spring(duration: 0.32, bounce: 0.42))
                    }
                    KeyframeTrack(\.opacity) {
                        MoveKeyframe(0)
                        LinearKeyframe(1, duration: 0.12)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text("TinyAITool 住在屏幕最上面的顶栏").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Text("点 \(Image(systemName: "sparkles")) 就能问；选中文字、框一块屏幕，也能直接拿来问。")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("点顶栏的星星图标就能问；选中文字、框一块屏幕，也能直接拿来问。")
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 6)
        .padding(.vertical, 4)
        .onChange(of: isActive, initial: true) { _, on in if on, landed == 0, !Motion.isReduced { landed = 1 } }
    }
}

/// 点过「去打开」之后，在那一行底下展开：系统设置里要找什么、点哪里、回来会怎样
struct PermissionGuide: View {
    let kind: PermissionKind

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            SwitchSketch()
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, text in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("\(i + 1)").font(.system(size: 10.5, weight: .semibold, design: .rounded)).foregroundStyle(Theme.textSecondary)
                            .frame(width: 16, height: 16)
                            .background(Theme.slotStrong, in: .circle)
                        Text(text).font(.system(size: 12)).foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("开关开着，这里却没打勾？在列表里选中 TinyAITool，点「−」删掉，再点「再去看看」。")
                    .font(Theme.caption).foregroundStyle(Theme.textMuted).lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.slot, in: .rect(cornerRadius: Theme.radiusControl, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var steps: [String] {
        switch kind {
        case .accessibility:
            ["在弹出的系统设置里找到 TinyAITool", "打开它右边的开关，可能要输一次开机密码", "回到这里，会自动打勾"]
        case .screenCapture:
            ["在弹出的系统设置里找到 TinyAITool", "打开它右边的开关，可能要输一次开机密码", "点上面的「重启生效」，会回到这一页"]
        }
    }
}

/// 系统设置里那张列表的缩略图：指针移到 TinyAITool 那一行，把开关打开。没打勾之前隔一会儿演一遍。
private struct SwitchSketch: View {
    @Environment(MainWindowModel.self) private var model
    @Environment(\.isPageActive) private var isActive
    @State private var t: CGFloat = 1

    var body: some View {
        SwitchSketchFrame(t: t)
            .frame(width: 132, height: 84, alignment: .topLeading)
            .background(Theme.sketch, in: .rect(cornerRadius: 9, style: .continuous))
            .clipShape(.rect(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            .accessibilityHidden(true)
            .task(id: isActive && model.isVisible) {
                guard isActive, model.isVisible, !Motion.isReduced else { return }
                while !Task.isCancelled {
                    var reset = Transaction()
                    reset.disablesAnimations = true
                    withTransaction(reset) { t = 0 }
                    try? await Task.sleep(for: .milliseconds(60))
                    withAnimation(.easeInOut(duration: 1.3)) { t = 1 }
                    try? await Task.sleep(for: .seconds(3.4))
                }
            }
    }
}

private struct SwitchSketchFrame: View, Animatable {
    var t: CGFloat
    nonisolated var animatableData: CGFloat { get { t } set { t = newValue } }

    var body: some View {
        let go = slice(0, 0.55), press = sin(.pi * slice(0.55, 0.78)), on = slice(0.62, 0.8)
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                other(38)
                Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, 26)
                HStack(spacing: 6) {
                    AppIconImage(size: 13)
                    Text("TinyAITool").font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.text)
                    Spacer(minLength: 0)
                    toggle(on: on)
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(Theme.accent.opacity(0.10 * go))
                Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, 26)
                other(30)
            }
            Image(systemName: "cursorarrow").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                .shadow(color: Theme.sketch, radius: 1)
                .scaleEffect(1 - 0.14 * press, anchor: .topLeading)
                .offset(x: 62 + 49 * go, y: 72 - 28 * go)
        }
    }

    private func slice(_ from: CGFloat, _ to: CGFloat) -> CGFloat { min(1, max(0, (t - from) / (to - from))) }

    private func other(_ width: CGFloat) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Theme.slotStrong).frame(width: 13, height: 13)
            Capsule().fill(Theme.textMuted.opacity(0.28)).frame(width: width, height: 3.5)
            Spacer(minLength: 0)
            toggle(on: 0).opacity(0.6)
        }
        .padding(.horizontal, 9)
        .frame(height: 27.5)
    }

    private func toggle(on: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.textMuted.opacity(0.35))
            Capsule().fill(Theme.accentFill).opacity(on)
            Circle().fill(.white).frame(width: 9, height: 9).offset(x: 1 + 8 * on)
        }
        .frame(width: 19, height: 11)
    }
}

/// 还没设快捷键时占住键帽的位置，点一下去设
struct EmptyKeySlot: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("设快捷键").font(.system(size: 11, weight: .medium)).foregroundStyle(hovering ? Theme.accentInk : Theme.textMuted)
                .padding(.horizontal, 7)
                .frame(height: 20)
                .overlay {
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(hovering ? Theme.accentInk.opacity(0.7) : Theme.textMuted.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
                }
                .contentShape(.rect)
        }
        .buttonStyle(QuietPressStyle())
        .fixedSize()
        .animation(hovering ? Motion.hoverIn : Motion.hoverOut, value: hovering)
        .onHover { hovering = $0 }
        .help("去「快捷键」页设一个")
    }
}
