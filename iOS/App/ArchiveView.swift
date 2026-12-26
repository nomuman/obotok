import SwiftUI
import UserNotifications

struct PageThumbnail: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    @State private var photo: UIImage?

    var body: some View {
        GeometryReader { proxy in
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            } else {
                Rectangle().fill(.secondary.opacity(0.15)).overlay { Image(systemName: "photo") }
            }
        }
        .task(id: page.id) {
            photo = nil
            let result = await store.thumbnail(for: page)
            if !Task.isCancelled { photo = result }
        }
        .accessibilityHidden(true)
    }
}

private enum Shelf: String, CaseIterable {
    case all = "すべて", due = "期限", pinned = "ピン留め", finished = "完了"
}

private struct RecordLink: Hashable {
    let id: UUID
    let page: UUID?
}

struct ArchiveView<Actions: View>: View {
    let initial: Destination
    let addPage: (UUID) -> Void
    let capture: () -> Void
    @ViewBuilder let actions: () -> Actions
    @EnvironmentObject private var store: ArchiveStore
    @State private var path = [RecordLink]()
    @State private var query = ""
    @State private var shelf: Shelf = .all
    @State private var category: CaptureCategory?
    @State private var started = false
    @FocusState private var typing: Bool

    private var visible: [CaptureRecord] {
        let input = store.search(query).filter { category == nil || category == $0.category }
        switch shelf {
        case .all: return input
        case .pinned: return input.filter(\.isPinned)
        case .finished: return input.filter(\.isCompleted)
        case .due:
            return input.filter { !$0.isCompleted && $0.nextDate != nil }
                .sorted { ($0.nextDate ?? .distantFuture) < ($1.nextDate ?? .distantFuture) }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            let results = visible
            List {
                Picker("表示", selection: $shelf) {
                    ForEach(Shelf.allCases, id: \.self) { shelf in Text(shelf.rawValue).tag(shelf) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                .listRowInsets(.init(top: 4, leading: 14, bottom: 10, trailing: 14))
                if let category {
                    Button("\(category.label) の絞り込みを解除", systemImage: "xmark.circle") { self.category = nil }
                        .font(.seed(.subheadline))
                }
                if !store.ready && store.errorMessage == nil {
                    ProgressView().frame(maxWidth: .infinity)
                } else if results.isEmpty {
                    empty.listRowSeparator(.hidden)
                }
                ForEach(results) { record in
                    CaptureRow(record: record, query: query)
                        .swipeActions(edge: .leading) {
                            Button(record.isPinned ? "ピンを外す" : "ピン留め", systemImage: record.isPinned ? "pin.slash" : "pin") {
                                Task { await store.togglePin(record.id) }
                            }.tint(Color("Ink"))
                        }
                }
            }
            .listStyle(.plain)
            .navigationTitle(shelf == .due ? "期限" : "撮ったもの")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "書類の言葉、型番、呼び名")
            .searchFocused($typing)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("撮る", systemImage: "camera", action: capture)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("種類", systemImage: category == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                        Picker("種類", selection: $category) {
                            Text("すべての種類").tag(nil as CaptureCategory?)
                            ForEach(CaptureCategory.allCases, id: \.self) { item in
                                Text(item.label).tag(Optional(item))
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("取り込みと設定", systemImage: "ellipsis.circle", content: actions)
                }
            }
            .navigationDestination(for: RecordLink.self) { link in
                DetailView(id: link.id, page: link.page, addPage: addPage)
            }
            .task {
                guard !started else { return }
                started = true
                switch initial {
                case .search: typing = true
                case .due: shelf = .due
                case .detail(let id, let page): path = [RecordLink(id: id, page: page)]
                default: break
                }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if !query.isEmpty || category != nil {
            ContentUnavailableView("見つかりませんでした", systemImage: "magnifyingglass",
                                   description: Text("言葉を短くするか、絞り込みを変えてみてください。"))
        } else if shelf == .all {
            ContentUnavailableView {
                Label("最初の一枚を撮る", systemImage: "camera")
            } description: {
                Text("ここにだけ保存されます。")
            } actions: {
                Button("カメラを開く", action: capture)
            }
        } else {
            ContentUnavailableView(shelf == .due ? "期限や通知はありません" : "\(shelf.rawValue)の写真はありません",
                                   systemImage: shelf == .due ? "calendar" : "tray")
        }
    }
}

extension CaptureRecord {
    var nextDate: Date? { reminder ?? deadlineCandidate?.date }
}

private struct CaptureRow: View {
    @EnvironmentObject private var store: ArchiveStore
    let record: CaptureRecord
    let query: String

    var body: some View {
        let match = record.matchingPage(for: query)
        NavigationLink(value: RecordLink(id: record.id, page: match?.page.id)) {
            content(page: match?.page ?? record.pages.first, excerpt: match?.line)
        }
    }

    private func content(page: CapturePage?, excerpt: String?) -> some View {
        HStack(alignment: .center, spacing: 15) {
            if let page {
                PageThumbnail(page: page).frame(width: 65, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if record.isPinned { Image(systemName: "pin.fill").accessibilityLabel("ピン留め") }
                    if record.isCompleted { Image(systemName: "checkmark.circle.fill").accessibilityLabel("完了") }
                    Text(record.category.label)
                    Text(record.createdAt, format: .dateTime.year().month().day())
                    if record.pages.count > 1 { Text("\(record.pages.count)枚") }
                }.font(.seed(.caption)).foregroundStyle(.secondary)
                Text(record.title).font(.seed(.body, weight: .medium)).lineLimit(2)
                if let excerpt {
                    Text(excerpt).font(.seed(.subheadline)).foregroundStyle(.secondary).lineLimit(2)
                }
                if record.superseded == true {
                    Text("変更のお知らせがあります").font(.seed(.footnote)).foregroundStyle(.secondary)
                }
                if !record.isCompleted, let due = record.deadlineCandidate {
                    Text("\(due.label)の候補　\(due.date.formatted(.dateTime.month().day()))")
                        .font(.seed(.footnote)).foregroundStyle(Color("Ink"))
                }
                if let alarm = record.reminder {
                    let confirmed = store.scheduled.contains(record.id)
                    let prefix = alarm <= Date() ? "通知時刻を経過" : (confirmed ? "通知" : "予約未確認")
                    Label("\(prefix)　\(alarm.formatted(.dateTime.month().day().hour().minute()))",
                          systemImage: confirmed ? "bell" : "clock")
                        .foregroundStyle(.secondary).font(.seed(.footnote))
                } else if record.needsBack {
                    Text("裏面に続きがありそうです").font(.seed(.footnote)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var store: ArchiveStore
    @State private var denied = false
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                if store.settingsRecovered {
                    Section {
                        Text("設定を読み込めなかったため、自動通知と覚えた準備時間をリセットしました。写真は残っています。")
                    }
                }
                Section {
                    Toggle("期限の前に知らせる", isOn: Binding(
                        get: { store.autoReminders },
                        set: { enabled in
                            working = true
                            Task {
                                await store.setAutoReminders(enabled)
                                await check()
                                working = false
                            }
                        }
                    )).disabled(working)
                    if let issue = store.schedulingIssue {
                        Text(issue).font(.seed(.footnote)).foregroundStyle(.secondary)
                    }
                    if denied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        Link("通知がオフです。設定を開く", destination: url)
                    }
                } header: { Text("これから撮る写真") }
                footer: {
                    Text("年と期限がはっきり読めた一部の写真だけに通知を設定します。日付は原文でも確かめてください。オフにすると自動の通知を取り消します。")
                }
                Section("すぐに撮る") {
                    Text("ロック画面やコントロールセンターの編集で「Obotok で撮る」を追加できます。")
                    Text("カメラを開いたまま、音量ボタンでも撮影できます。")
                    Text("他のアプリの共有シートからも写真を取り込めます。")
                }
                Section("保存先") {
                    RestoreButton()
                    Text("撮った写真はこの端末のObotok内に保存します。端末のバックアップ対象外です。アプリを削除すると記録も消えます。")
                    Text("家族に送った写真は別のコピーです。元の写真を削除しても、共有は続きます。")
                }
                Section("このアプリについて") {
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                       let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                        LabeledContent("バージョン", value: "\(version)（\(build)）")
                    }
                    NavigationLink("フォントのライセンス") { FontLicense() }
                }
            }
            .toolbar { Button("閉じる") { dismiss() } }
            .navigationTitle("設定").navigationBarTitleDisplayMode(.inline)
            .task(id: phase) { if phase == .active { await check() } }
        }
        .archiveErrors()
    }

    private func check() async {
        denied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}

private struct FontLicense: View {
    var body: some View {
        ScrollView {
            if let url = Bundle.main.url(forResource: "LINE-Seed-JP-OFL", withExtension: "txt"),
               let license = try? String(contentsOf: url, encoding: .utf8) {
                Text(license).font(.seed(.footnote)).padding().textSelection(.enabled)
            }
        }.navigationTitle("LINE Seed JP")
    }
}

extension View {
    func archiveErrors() -> some View { modifier(ArchiveErrors()) }
}

private struct ArchiveErrors: ViewModifier {
    @EnvironmentObject private var store: ArchiveStore
    func body(content: Content) -> some View {
        content.alert("確認してください", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) { Button("閉じる") { store.errorMessage = nil } } message: {
            Text(store.errorMessage ?? "")
        }
    }
}
