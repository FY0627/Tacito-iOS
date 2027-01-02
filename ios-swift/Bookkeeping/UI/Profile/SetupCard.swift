import SwiftUI
import UIKit
import BKBackend

/// 设置一个快捷指令的卡片：图标、名字、右边主题色的按钮，下面写接着要做的。
/// 「我的 › 快捷指令」三张排在一页；新手引导那一页的大标题已经是名字，`symbol` 传 nil、名字换成「添加快捷指令」
struct SetupCard<Content: View>: View {
    let title: LocalizedStringKey
    let symbol: String?
    let button: LocalizedStringKey
    let action: () -> Void
    let content: Content

    init(
        _ title: LocalizedStringKey,
        symbol: String?,
        button: LocalizedStringKey,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.symbol = symbol
        self.button = button
        self.action = action
        self.content = content()
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                // 字号大、英文长时按钮换到名字下面
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        name.fixedSize()
                        Spacer(minLength: 8)
                        add.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        name
                        add
                    }
                }
                content
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 14, trailing: 16))
        }
    }

    private var name: some View {
        HStack(spacing: 12) {
            if let symbol { CategoryIcon(symbol: symbol) }
            Text(title).font(.body.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // 看着 34 点高，能点的有 44 点
    private var add: some View {
        Button(action: action) {
            Text(button)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).padding(.vertical, 7)
                .tintCapsule()
                .padding(.vertical, 5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// iOS 26 要建的几个自动化，一格一个。点一下复制格子里的字，到快捷指令里粘贴
struct AutomationWords: View {
    /// 刚复制的那一格，勾显示一会儿就变回来
    @State private var copied: Word?
    @State private var copies = 0

    /// 短信和邮件里都有「空格」，是两格
    private struct Word: Hashable {
        let group: Int
        let text: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line(0, "信息包含", symbol: "message", words: [" ", "。", "，", "】"])
            line(1, "主题包含", symbol: "envelope", words: [" ", "你", "您"])
        }
        .sensoryFeedback(.success, trigger: copies)
        .task(id: copies) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { copied = nil }
        }
    }

    private func line(_ group: Int, _ title: LocalizedStringKey, symbol: String, words: [String]) -> some View {
        let name = Label(title, systemImage: symbol).foregroundStyle(Color.secondary)
        let chips = HStack(spacing: 6) {
            ForEach(words, id: \.self) { chip(Word(group: group, text: $0)) }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                name.fixedSize()
                Spacer(minLength: 8)
                chips.fixedSize()
            }
            VStack(alignment: .leading, spacing: 0) {
                name
                chips
            }
        }
    }

    private func chip(_ word: Word) -> some View {
        let done = copied == word
        let title = word.text == " " ? L("空格") : word.text
        return Button {
            UIPasteboard.general.string = word.text
            copied = word
            copies += 1
            AccessibilityNotification.Announcement(L("已复制")).post()
        } label: {
            // 勾盖在字上，格子宽度不变
            Text(verbatim: title)
                .fontWeight(.semibold)
                .opacity(done ? 0 : 1)
                .overlay {
                    if done { Image(systemName: "checkmark").fontWeight(.bold) }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(minWidth: 36)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("复制 \(title)"))
    }
}

/// 自己侧载的手动步骤
struct StepRow: View {
    let number: Int
    let text: LocalizedStringKey
    @AppStorage(ThemeColor.key) private var themeColor = ThemeColor.defaultValue
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.footnote.weight(.bold))
                .foregroundStyle(ThemeColor.ink(stored: themeColor, scheme: scheme))
                .frame(width: 24, height: 24)
                .background(.tint, in: Circle())
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 手动步骤一条条排在卡片里
struct SetupSteps: View {
    let steps: [LocalizedStringKey]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                StepRow(number: index + 1, text: step)
            }
        }
    }
}

extension View {
    /// 主题色胶囊底，字的黑白跟着主题色深浅
    func tintCapsule() -> some View { modifier(TintCapsule()) }
}

private struct TintCapsule: ViewModifier {
    @AppStorage(ThemeColor.key) private var themeColor = ThemeColor.defaultValue
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .foregroundStyle(ThemeColor.ink(stored: themeColor, scheme: scheme))
            .background(.tint, in: Capsule())
    }
}
