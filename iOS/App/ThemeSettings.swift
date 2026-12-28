import SwiftUI
import UIKit

struct ThemeSettingsLink: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        NavigationLink {
            ThemeSettings()
        } label: {
            LabeledContent {
                Text(theme.title).foregroundStyle(Paper.soft)
            } label: {
                HStack(spacing: 10) {
                    ThemeIcon(theme: theme, size: 32)
                    Text("テーマ")
                }
            }
        }
        .accessibilityIdentifier("themeSettings")
    }
}

private struct ThemeIcon: View {
    let theme: AppTheme
    let size: CGFloat

    var body: some View {
        Image(decorative: theme.preview)
            .resizable().frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .shadow(color: .black.opacity(0.14), radius: 2, y: 2)
            .accessibilityHidden(true)
    }
}

private struct ThemeSettings: View {
    @AppStorage(AppTheme.key) private var theme = AppTheme.classic
    @AppStorage("matchThemeIcon") private var syncIcon = true
    @Environment(\.dismiss) private var dismiss
    @State private var choice: AppTheme?
    @State private var iconChoice: Bool?
    @State private var applying = false
    @State private var iconFailed = false
    @State private var iconName = UIApplication.shared.alternateIconName

    private var selection: AppTheme { choice ?? theme }
    private var canChangeIcon: Bool { UIApplication.shared.supportsAlternateIcons }
    private var linkIcon: Bool { iconChoice ?? syncIcon }
    private var needsIcon: Bool { canChangeIcon && linkIcon && iconName != selection.alternateIcon }
    private var hasChanges: Bool { selection != theme || needsIcon || linkIcon != syncIcon }
    private var actionTitle: String {
        if selection != theme { return "このテーマを使う" }
        return needsIcon ? "アイコンを変更" : "設定を保存"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ForEach(AppTheme.allCases, id: \.self) { option in
                    Button { choice = option } label: {
                        ThemeSample(theme: option, selected: selection == option)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(option.title)
                    .accessibilityAddTraits(selection == option ? .isSelected : [])
                    .accessibilityIdentifier("theme.\(option.rawValue)")
                }
                if canChangeIcon {
                    Toggle("ホーム画面のアイコンも変更", isOn: Binding(get: { linkIcon }, set: { iconChoice = $0 }))
                        .font(.seed(.callout)).tint(Paper.tint)
                        .frame(minHeight: 48)
                        .accessibilityIdentifier("theme.syncIcon")
                }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: apply) {
                Text(actionTitle)
                    .font(.seed(.headline, weight: .bold))
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(Paper.print)
                    .background(Paper.sun, in: RoundedRectangle(cornerRadius: 15))
            }
            .buttonStyle(PressStyle())
            .disabled(!hasChanges)
            .opacity(hasChanges ? 1 : 0.55)
            .accessibilityIdentifier("theme.apply")
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(Paper.page)
        }
        .disabled(applying)
        .interactiveDismissDisabled(applying)
        .navigationTitle("テーマ")
        .navigationBarTitleDisplayMode(.inline)
        .background(Paper.page)
        .foregroundStyle(Paper.ink)
        .environment(\.appTheme, selection)
        .alert("アイコンを変更できませんでした", isPresented: $iconFailed) {
            Button("閉じる", role: .cancel) {}
        } message: {
            Text("アプリ内のテーマは保存しました。しばらく待ってから「アイコンを変更」を押してください。")
        }
    }

    private func apply() {
        guard !applying && hasChanges else { return }
        let selected = selection
        theme = selected
        syncIcon = linkIcon
        guard needsIcon else {
            dismiss()
            return
        }
        applying = true
        Task {
            defer { applying = false }
            do {
                try await UIApplication.shared.setAlternateIconName(selected.alternateIcon)
                dismiss()
            } catch {
                iconName = UIApplication.shared.alternateIconName
                iconFailed = true
            }
        }
    }
}

private struct ThemeSample: View {
    let theme: AppTheme
    let selected: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        HStack(spacing: 14) {
            ThemeIcon(theme: theme, size: typeSize.isAccessibilitySize ? 46 : 62)
            VStack(alignment: .leading, spacing: 5) {
                Text(theme.title).font(.seed(.headline, weight: .bold))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    PaperIcon(.pocketSearch, size: 26)
                    PaperIcon(.pocketCamera, size: 28)
                    PaperIcon(.pocketCalendar, size: 26)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 23, weight: .medium))
                .opacity(selected ? 1 : 0.45)
        }
        .padding(16)
        .foregroundStyle(Paper.chalk)
        .background(Paper.desk, in: shape)
        .overlay { if selected { shape.strokeBorder(Paper.chalk, lineWidth: 2.5) } }
        .contentShape(shape)
        .environment(\.appTheme, theme)
    }
}
