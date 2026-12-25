import SwiftUI

enum Metrics {
    static let sidebarWidth: CGFloat = 198
    static let sidebarInset: CGFloat = 8
    static let sidebarRadius: CGFloat = 18
    static let headerHeight: CGFloat = 52
    static let pagePadding: CGFloat = 22
    static let pageMaxWidth: CGFloat = 720
    static let sectionGap: CGFloat = 20
    static let rowPadding: CGFloat = 16
}

/// 一页：标题 + 往下滚的分组。内容滑到标题底下时渐渐淡掉，不留一条硬边。
struct SettingsPage<Accessory: View, Content: View>: View {
    var title: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.sectionGap) { content }
                    .padding(.horizontal, Metrics.pagePadding)
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                    .frame(maxWidth: Metrics.pageMaxWidth + Metrics.pagePadding * 2, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            .contentMargins(.top, Metrics.headerHeight, for: .scrollContent)
            .contentMargins(.top, Metrics.headerHeight, for: .scrollIndicators)
            .slimScroller(topInset: Metrics.headerHeight)
            .fadeEdges(top: (Metrics.headerHeight - 20, 20), bottom: 0)
            PageHeader(title: title) { accessory }
                .padding(.horizontal, Metrics.pagePadding)
                .frame(maxWidth: Metrics.pageMaxWidth + Metrics.pagePadding * 2)
        }
    }
}

extension View {
    /// 滚动内容在上下边缘淡掉。`top` = (完全看不见的高度, 过渡的高度)
    func fadeEdges(top: (hidden: CGFloat, fade: CGFloat), bottom: CGFloat) -> some View {
        mask {
            VStack(spacing: 0) {
                Color.clear.frame(height: top.hidden)
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: top.fade)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottom)
            }
        }
    }
}

/// 横着滚的一排：还有没露出来的那一侧渐渐淡掉，滚到头的那一侧完整显示
private struct FadeScrolledEnds: ViewModifier {
    /// 内容能画到容器外面多远
    let bleed: CGFloat
    @State private var hidden = Ends()

    private struct Ends: Equatable {
        var leading = false
        var trailing = false
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Ends.self) { g in
                Ends(leading: g.visibleRect.minX > 1, trailing: g.visibleRect.maxX < g.contentSize.width - 1)
            } action: { _, now in hidden = now }
            .mask {
                HStack(spacing: 0) {
                    fade(hidden.leading, from: .leading, to: .trailing)
                    Color.black
                    fade(hidden.trailing, from: .trailing, to: .leading)
                }
                .padding(.horizontal, -bleed)
                // 上下留出影子和拖动时抬起来的余地
                .padding(.vertical, -28)
                .animation(Motion.hoverOut, value: hidden)
            }
    }

    private func fade(_ on: Bool, from: UnitPoint, to: UnitPoint) -> some View {
        LinearGradient(colors: [.black.opacity(on ? 0 : 1), .black], startPoint: from, endPoint: to).frame(width: bleed + 20)
    }
}

extension View {
    func fadeScrolledEnds(bleed: CGFloat) -> some View { modifier(FadeScrolledEnds(bleed: bleed)) }
}

extension SettingsPage where Accessory == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

struct PageHeader<Accessory: View>: View {
    var title: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            accessory
        }
        .frame(height: Metrics.headerHeight)
        .contentShape(.rect)
        .gesture(WindowDragGesture())
    }
}

/// 一组设置：上面一个小标题，下面一张卡片，里面一行一项
struct SettingsSection<Trailing: View, Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    trailing
                }
                .frame(minHeight: 20)
                .padding(.leading, 4)
            }
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity)
                .contentBlock()
            if let note {
                Text(note).font(Theme.caption).foregroundStyle(Theme.textMuted).padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension SettingsSection where Trailing == EmptyView {
    init(title: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, note: note, trailing: { EmptyView() }, content: content)
    }
}

/// 行与行之间的细线
struct RowDivider: View {
    var inset: CGFloat = Metrics.rowPadding
    var body: some View { Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, inset) }
}

/// 一行一项：左边说是什么，最多一句说明；右边是控件
struct SettingsRow<Control: View>: View {
    var title: String
    var detail: String?
    var symbol: String?
    @ViewBuilder var control: Control

    init(_ title: String, detail: String? = nil, symbol: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.textSecondary).frame(width: 20)
            }
            RowText(title: title, detail: detail)
            Spacer(minLength: 16)
            control.layoutPriority(1)
        }
        .padding(.horizontal, Metrics.rowPadding)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
    }
}

struct RowText: View {
    var title: String
    var detail: String?
    var detailColor: Color = Theme.textMuted

    var body: some View {
        VStack(alignment: .leading, spacing: 2.5) {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
            if let detail {
                Text(detail).font(Theme.caption).foregroundStyle(detailColor).lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
        }
    }
}

/// 就地说明结果或问题的一行字
struct InlineNote: View {
    var text: String
    var symbol: String
    var color: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
            Text(text).font(Theme.caption).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .foregroundStyle(color)
    }
}
