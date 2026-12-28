import SwiftUI

enum ObotokPages {
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let privacy = HouseClient.origin?.appendingPathComponent("privacy") ?? URL(string: "https://github.com/nomuman/obotok/blob/main/docs/privacy.md")!
    static let support = HouseClient.origin?.appendingPathComponent("support") ?? URL(string: "https://github.com/nomuman/obotok/blob/main/docs/support.md")!
}

struct Welcome: View {
    let start: (Destination) -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize

    private var scrollActions: Bool { typeSize.isAccessibilitySize || verticalSize == .compact }

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.height < 590 && !scrollActions
            ScrollView {
                VStack(spacing: 0) {
                    ObotokWordmark()
                        .foregroundStyle(Paper.chalk)
                        .frame(maxWidth: .infinity, minHeight: compact ? 46 : 56, alignment: .leading)
                    if !scrollActions {
                        Image(decorative: theme.asset("PhotoBuddy")).resizable().scaledToFit()
                            .iconMotion(.hello)
                            .frame(height: min(180, max(82, bounds.size.height - 450)))
                            .overlay { if theme != .classic { BuddyStars() } }
                            .padding(.bottom, compact ? 6 : 12)
                            .accessibilityHidden(true)
                    }
                    Group {
                        if scrollActions {
                            Text("おたよりを撮って「遠足」で探す")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            VStack(spacing: -4) {
                                Text("おたよりを撮って")
                                Text("「遠足」で探す").marked(height: 12, offset: -3)
                            }
                        }
                    }
                    .font(.seed(scrollActions ? .title2 : .largeTitle, weight: .bold))
                    .foregroundStyle(Paper.chalk)
                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                    Text("家電は型番の一部でも探せます。\n持ち物の準備に合わせて通知を予約できます。")
                        .font(.seed(.callout)).lineSpacing(3)
                        .foregroundStyle(Paper.onDesk)
                        .multilineTextAlignment(scrollActions ? .leading : .center)
                        .frame(maxWidth: .infinity, alignment: scrollActions ? .leading : .center)
                        .padding(.top, 12)
                }
                .padding(.horizontal, 24).padding(.bottom, compact ? 16 : 28)
                VStack(alignment: .leading, spacing: 6) {
                    Text("撮った写真はObotokに自動で保存")
                        .font(.seed(.subheadline, weight: .bold))
                    Text("文字はこのiPhoneで読み取ります。写真は「写真」アプリや端末のバックアップには入りません。Obotokを削除すると記録も消えます。大切な記録は暗号化して書き出してください。")
                        .font(.seed(.footnote)).lineSpacing(3).foregroundStyle(Paper.soft)
                    Link(destination: ObotokPages.privacy) {
                        Text("プライバシーポリシー").underline().font(.seed(.footnote)).frame(minHeight: 44)
                    }
                    if scrollActions { actions }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.top, compact ? 16 : 22)
                .sheetEdge()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !scrollActions {
                actions.padding(.horizontal, 24).padding(.top, 8).background(Paper.page)
            }
        }
        .background(Paper.desk)
    }

    private var actions: some View {
        VStack(spacing: 4) {
            Button { start(.capture) } label: {
                PaperLabel(title: "カメラを開く", icon: .pocketCamera, size: 30)
                    .font(.seed(.headline, weight: .bold))
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(Paper.print).background(Paper.sun, in: RoundedRectangle(cornerRadius: 15))
            }
            Button { start(.archive) } label: {
                ViewThatFits(in: .horizontal) {
                    PaperLabel(title: "撮らずに一覧へ", icon: .pocketTray, size: 25)
                    Text("撮らずに\n一覧へ").multilineTextAlignment(.center)
                }
                .foregroundStyle(Paper.ink).frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("撮らずに一覧へ")
        }.buttonStyle(PressStyle())
    }
}

private struct BuddyStars: View {
    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            let height = space.size.height
            Group {
                Image(systemName: "sparkle").foregroundStyle(.white)
                    .font(.system(size: height * 0.19)).position(x: width * 0.04, y: height * 0.28)
                Image(systemName: "sparkle").foregroundStyle(Paper.tag)
                    .font(.system(size: height * 0.10)).position(x: width * 0.12, y: height * 0.50)
                Image(systemName: "sparkle").foregroundStyle(Paper.tag)
                    .font(.system(size: height * 0.13)).position(x: width * 0.89, y: height * 0.24)
                Image(systemName: "sparkle").foregroundStyle(.white)
                    .font(.system(size: height * 0.17)).position(x: width * 0.98, y: height * 0.60)
            }
        }
        .allowsHitTesting(false)
    }
}
