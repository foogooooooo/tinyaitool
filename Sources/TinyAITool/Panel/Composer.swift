import SwiftUI

/// 输入区：附件托盘 → 文字 → 一行工具。
struct Composer: View {
    @Environment(PanelContext.self) private var panel
    /// 量出来之前是 0，先按一行画
    @State private var textHeight: CGFloat = 0
    @State private var glow = 0.0

    var body: some View {
        let session = panel.session
        VStack(alignment: .leading, spacing: 0) {
            if session.editingMessageID != nil {
                EditingBanner().transition(.opacity)
            }
            if !session.attachments.isEmpty {
                AttachmentTray().transition(.opacity)
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if let command = session.armedCommand {
                    ArmedToken(command: command)
                        .transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
                }
                input
            }
            .padding(.horizontal, 13)
            .padding(.top, 12)
            .padding(.bottom, 5)
            toolbar
        }
        .contentBlock(radius: 18)
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.accent.opacity(0.13 * glow))
                .strokeBorder(Theme.accent.opacity(0.75 * glow), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
        .animation(Motion.resolve(Motion.layout), value: session.attachments.map(\.id))
        .animation(Motion.resolve(Motion.layout), value: session.editingMessageID)
        .animation(Motion.resolve(Motion.slide), value: session.armedCommand)
        .onChange(of: session.carryFlash) {
            glow = 1
            withAnimation(.easeOut(duration: 0.9).delay(0.12)) { glow = 0 }
        }
        .anchor(.composer)
    }

    private var input: some View {
        ComposerTextView(panel: panel, textSize: panel.textSize, maxHeight: 168, height: $textHeight)
            .frame(height: max(textHeight, ComposerTextView.lineHeight(panel.textSize)))
            .frame(maxWidth: .infinity)
            .alignmentGuide(.firstTextBaseline) { [size = panel.textSize] _ in size * 0.99 }
            .overlay(alignment: .topLeading) {
                // 直接看草稿，不另存一份「是否为空」：两份对不上时提示会和文字叠在一起
                if panel.session.draft.isEmpty {
                    Text(placeholder)
                        .font(Theme.body(panel.textSize))
                        .foregroundStyle(Theme.textMuted.opacity(0.85))
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .contentTransition(.opacity)
                }
            }
            .animation(Motion.content, value: placeholder)
    }

    private var placeholder: String {
        let session = panel.session
        if session.armedCommand != nil { return "输入或粘贴内容" }
        if !session.attachments.isEmpty { return "问问这张图" }
        return session.messages.isEmpty ? "问点什么，输入 / 用快捷指令" : "接着问"
    }

    private var toolbar: some View {
        let session = panel.session
        return HStack(spacing: 1) {
            GlassIconButton(symbol: "camera.viewfinder", help: "截图提问", symbolSize: 13.5) { panel.actions.startScreenshot() }
            GlassIconButton(symbol: "photo", help: "加图片，也可以直接粘贴或拖进来") { panel.actions.pickImages() }
            if session.supportsWebSearch {
                GlassIconButton(symbol: "globe", help: session.webSearch ? "联网搜索：开" : "联网搜索：关", isOn: session.webSearch) {
                    session.webSearch.toggle()
                }
            }
            Spacer()
            if panel.config.config.sendWithCommandEnter, session.canSend {
                Text("⌘↩").font(Theme.shortcut).foregroundStyle(Theme.textMuted).padding(.trailing, 7).transition(.opacity)
            }
            SendButton()
        }
        .padding(.horizontal, 7)
        .padding(.bottom, 7)
    }
}

/// 发送 ↔ 停止，同一个按钮
private struct SendButton: View {
    @Environment(PanelContext.self) private var panel

    var body: some View {
        let session = panel.session
        let enabled = session.canSend || session.isBusy
        Button {
            session.isBusy ? session.stop() : session.send()
            panel.actions.focusInput()
        } label: {
            Image(systemName: session.isBusy ? "stop.fill" : "arrow.up")
                .font(.system(size: session.isBusy ? 11 : 13.5, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(enabled ? AnyShapeStyle(.white) : AnyShapeStyle(Theme.textMuted))
                .frame(width: 29, height: 29)
                .background {
                    ZStack {
                        Circle().fill(Theme.slotStrong)
                        Circle().fill(Theme.accentFill)
                            .overlay(Circle().strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
                            .opacity(enabled ? 1 : 0)
                            .scaleEffect(enabled || Motion.isReduced ? 1 : 0.6)
                    }
                }
                .contentShape(.circle)
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
        .animation(Motion.resolve(Motion.release), value: enabled)
        .animation(Motion.resolve(Motion.slide), value: session.isBusy)
        .help(session.isBusy ? "停止（Esc）" : "发送")
        .accessibilityLabel(session.isBusy ? "停止生成" : "发送")
    }
}

struct PressScaleStyle: ButtonStyle {
    var scale = 0.9
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.isReduced ? scale : 1)
            .opacity(configuration.isPressed && Motion.isReduced ? 0.7 : 1)
            .animation(configuration.isPressed ? Motion.press : Motion.resolve(Motion.release), value: configuration.isPressed)
    }
}

/// 已经选好、等内容的快捷指令
private struct ArmedToken: View {
    @Environment(PanelContext.self) private var panel
    let command: QuickCommand

    var body: some View {
        Button { panel.session.disarmCommand() } label: {
            HStack(spacing: 4) {
                Text(command.label).font(Theme.label)
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).opacity(0.7)
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Theme.accent.opacity(0.13), in: .rect(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .fixedSize()
        .help("去掉「\(command.label)」")
    }
}

private struct EditingBanner: View {
    @Environment(PanelContext.self) private var panel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "pencil").font(.system(size: 11, weight: .semibold))
            Text("正在改这条提问，发送后从这里重新回答").font(Theme.caption)
            Spacer()
            Button("取消") { panel.session.cancelEditing() }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 13)
        .padding(.top, 10)
    }
}

// MARK: - 附件

struct AttachmentTray: View {
    static let size: CGFloat = 54
    static let radius: CGFloat = 9
    @Environment(PanelContext.self) private var panel

    var body: some View {
        HStack(spacing: 8) {
            ForEach(panel.session.attachments) { image in
                AttachmentThumb(image: image)
                    .transition(Motion.isReduced ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }
}

private struct AttachmentThumb: View {
    @Environment(PanelContext.self) private var panel
    let image: ImageAttachment
    @State private var hovering = false

    var body: some View {
        let hidden = panel.ui.flying.contains(image.id) || panel.ui.zoomed?.image.id == image.id
        let shape = RoundedRectangle(cornerRadius: AttachmentTray.radius, style: .continuous)
        ImageThumb(image: image)
            .frame(width: AttachmentTray.size, height: AttachmentTray.size)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.line, lineWidth: 0.5))
            .opacity(hidden ? 0 : 1)
            .background(shape.fill(Theme.slot))
            .contentShape(shape)
            .onTapGesture {
                if let rect = panel.ui.attachmentFrames[image.id] { panel.ui.zoom(image, from: rect) }
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    panel.session.removeImage(id: image.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: 17, height: 17)
                        .background(.black.opacity(0.62), in: .circle)
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                }
                .buttonStyle(PressScaleStyle())
                .offset(x: 5, y: -5)
                .opacity(hovering ? 1 : 0)
                .scaleEffect(hovering || Motion.isReduced ? 1 : 0.6)
                .accessibilityLabel("移除图片")
            }
            .onHover { hovering = $0 }
            .animation(hovering ? Motion.hoverIn : Motion.hoverOut, value: hovering)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PanelUI.stageSpace)) } action: {
                panel.ui.attachmentFrames[image.id] = $0
            }
            .onDisappear { panel.ui.attachmentFrames[image.id] = nil }
            .help(image.source ?? "图片")
            .accessibilityElement(children: .contain)
            .accessibilityLabel("图片\(image.source.map { "，来自 \($0)" } ?? "")")
    }
}

/// 缩略图。解码一次并缓存，不在每次重绘时解整张大图。
struct ImageThumb: View {
    let image: ImageAttachment
    var maxPixel = 360

    var body: some View {
        if let cg = ThumbCache.shared.thumb(for: image, maxPixel: maxPixel) {
            Image(decorative: cg, scale: 2).resizable().aspectRatio(contentMode: .fill)
        } else {
            Image(systemName: "photo").foregroundStyle(Theme.textMuted)
        }
    }
}

@MainActor
final class ThumbCache {
    static let shared = ThumbCache()
    private let cache = NSCache<NSString, CGImage>()

    func thumb(for image: ImageAttachment, maxPixel: Int) -> CGImage? {
        let key = "\(image.id)-\(maxPixel)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let src = CGImageSourceCreateWithData(image.data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
              ] as CFDictionary)
        else { return nil }
        cache.setObject(cg, forKey: key)
        return cg
    }
}
