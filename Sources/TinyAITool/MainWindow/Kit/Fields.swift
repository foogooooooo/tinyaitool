import SwiftUI

/// 还没存下去的输入。换页、关窗、退出前统一存一遍，不丢字。
@MainActor
final class PendingSaves {
    static let shared = PendingSaves()
    private var pending: [UUID: () -> Void] = [:]

    func set(_ id: UUID, _ save: (() -> Void)?) { pending[id] = save }

    func flush() {
        let all = pending.values
        pending = [:]
        all.forEach { $0() }
    }
}

/// 停手 0.5 秒存一次
@MainActor
final class DebouncedSaver {
    nonisolated static let delay: Duration = .milliseconds(500)
    private let id = UUID()
    private var task: Task<Void, Never>?
    private var save: (() -> Void)?

    var isPending: Bool { save != nil }

    func schedule(after delay: Duration = DebouncedSaver.delay, _ save: @escaping () -> Void) {
        task?.cancel()
        self.save = save
        PendingSaves.shared.set(id) { [weak self] in self?.flush() }
        task = Task { [weak self] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { self?.flush() }
        }
    }

    func flush() {
        task?.cancel()
        PendingSaves.shared.set(id, nil)
        let now = save
        save = nil
        now?()
    }

    func cancel() {
        task?.cancel()
        save = nil
        PendingSaves.shared.set(id, nil)
    }
}

/// 输入框的凹槽和焦点边
struct FieldChrome: ViewModifier {
    var focused: Bool
    var radius: CGFloat = 9

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Theme.slot, in: shape)
            .overlay(shape.strokeBorder(focused ? Theme.accent : Theme.line, lineWidth: focused ? 1.25 : 0.5))
            .overlay(shape.inset(by: -2.5).strokeBorder(Theme.accent.opacity(focused ? 0.18 : 0), lineWidth: 2.5))
            .animation(focused ? Motion.hoverIn : Motion.hoverOut, value: focused)
    }
}

/// 单行输入：停手或失焦就存。还在输入时不改框里的字，失焦后才换成真正存下的值
struct AutoSaveField<Accessory: View>: View {
    var label: String
    var placeholder: String
    var value: String
    var font: Font = .system(size: 13)
    var isSecure = false
    var autofocus = false
    var save: (String) -> Bool
    @ViewBuilder var accessory: Accessory

    @State private var text = ""
    @State private var saver = DebouncedSaver()
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Group {
                if isSecure {
                    SecureField(label, text: $text, prompt: prompt)
                } else {
                    TextField(label, text: $text, prompt: prompt)
                }
            }
            .labelsHidden()
            .textFieldStyle(.plain)
            .font(font)
            .foregroundStyle(Theme.text)
            .focused($focused)
            .onSubmit { saver.flush() }
            accessory
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .frame(height: 30)
        .modifier(FieldChrome(focused: focused))
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .onAppear {
            text = value
            if autofocus { focused = true }
        }
        .onChange(of: value) { _, new in
            guard !saver.isPending else { return }
            // 自己刚存下的、只是去掉了首尾空格：等失焦再换，免得吃掉正在打的空格
            if focused, new == text.trimmed { return }
            text = new
        }
        .onChange(of: text) { _, new in
            guard new != value else { saver.cancel(); return }
            saver.schedule { commit(new) }
        }
        .onChange(of: focused) { _, on in
            guard !on else { return }
            if saver.isPending { saver.flush() } else { text = value }
        }
        .onDisappear { saver.flush() }
    }

    private func commit(_ new: String) {
        let saved = save(new)
        // 存下的值和原来不同时，由上面的 onChange(of: value) 换上
        if !focused, !saved || new.trimmed == value { text = value }
    }

    private var prompt: Text { Text(placeholder).foregroundStyle(Theme.textMuted.opacity(0.85)) }
}

extension AutoSaveField where Accessory == EmptyView {
    init(label: String, placeholder: String, value: String, font: Font = .system(size: 13), isSecure: Bool = false,
         autofocus: Bool = false, save: @escaping (String) -> Bool) {
        self.init(label: label, placeholder: placeholder, value: value, font: font, isSecure: isSecure, autofocus: autofocus, save: save) { EmptyView() }
    }
}

/// 多行输入，高度跟着内容长
struct AutoSaveEditor: View {
    var label: String
    var placeholder: String
    var value: String
    var minHeight: CGFloat = 56
    var maxHeight: CGFloat = 220
    var save: (String) -> Bool

    @State private var text = ""
    @State private var saver = DebouncedSaver()
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            // 看不见的一份，只用来撑高度
            Text(text.isEmpty ? " " : text + "\u{200B}")
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hidden()
                .accessibilityHidden(true)
            if text.isEmpty {
                Text(placeholder).foregroundStyle(Theme.textMuted.opacity(0.85)).padding(.horizontal, 5).allowsHitTesting(false)
            }
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                .foregroundStyle(Theme.text)
                .focused($focused)
                .accessibilityLabel(label)
        }
        .font(.system(size: 13))
        .lineSpacing(3)
        .padding(.horizontal, 5)
        .padding(.vertical, 8)
        .frame(minHeight: minHeight, maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(FieldChrome(focused: focused, radius: Theme.radiusControl))
        .onAppear { text = value }
        .onChange(of: value) { _, new in
            guard !saver.isPending else { return }
            if focused, new == text.trimmed { return }
            text = new
        }
        .onChange(of: text) { _, new in
            guard new != value else { saver.cancel(); return }
            // 还在输入时没存上也不动框里的字，失焦后再退回
            saver.schedule { if !save(new), !focused { text = value } }
        }
        .onChange(of: focused) { _, on in
            guard !on else { return }
            if saver.isPending { saver.flush() } else { text = value }
        }
        .onDisappear { saver.flush() }
    }
}

/// 搜索框
struct SearchField: View {
    var placeholder: String
    @Binding var text: String
    var onDown: () -> Void = {}
    /// 变成 true 时把光标放进来
    var wantsFocus: Binding<Bool> = .constant(false)
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.textMuted)
            TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundStyle(Theme.textMuted.opacity(0.85)))
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($focused)
                .onKeyPress(.downArrow) { focused = false; onDown(); return .handled }
                .onKeyPress(.escape) {
                    guard !text.isEmpty else { return .ignored }
                    text = ""
                    return .handled
                }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.textMuted).frame(width: 20, height: 20)
                }
                .buttonStyle(QuietPressStyle())
                .help("清空搜索")
                .accessibilityLabel("清空搜索")
                .transition(.opacity)
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: 28)
        .modifier(FieldChrome(focused: focused, radius: 14))
        .animation(Motion.hoverIn, value: text.isEmpty)
        .onChange(of: wantsFocus.wrappedValue, initial: true) { _, want in
            guard want else { return }
            // 这一页可能刚从藏着变成显示，等它能接光标了再放
            DispatchQueue.main.async {
                focused = true
                wantsFocus.wrappedValue = false
            }
        }
    }
}
