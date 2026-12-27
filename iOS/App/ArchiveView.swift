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
    var query = ""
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
    @State private var category: ArchiveFilter?
    @State private var started = false
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var filtered: [CaptureRecord] {
        store.search(query, filter: category).filter { record in
            switch shelf {
            case .pinned: return record.isPinned
            case .finished: return record.isCompleted
            case .all, .due: return true
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !store.ready {
                    ProgressView("読み込み中").frame(maxWidth: .infinity)
                } else if store.records.isEmpty {
                    empty.listRowSeparator(.hidden)
                } else {
                    filters
                    let results = filtered
                    if shelf == .due {
                        dates(DeadlineList(results, now: .now, calendar: ArchiveText.calendar))
                    } else if results.isEmpty {
                        empty.listRowSeparator(.hidden)
                    } else {
                        rows(results)
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("撮ったもの")
            .toolbarTitleDisplayMode(.inlineLarge)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "写真の文字・型番・呼び名")
            .searchFocused($typing)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !typing && query.isEmpty && store.ready && !store.records.isEmpty {
                    captureButton.padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("種類", systemImage: category == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                        Picker("種類", selection: $category) {
                            Text("すべての種類").tag(nil as ArchiveFilter?)
                            Section("書類") {
                                Text(ArchiveFilter.documents.label).tag(Optional(ArchiveFilter.documents))
                                ForEach(CaptureCategory.allCases.filter(\.isDocument), id: \.self) { item in
                                    Text(item.label).tag(Optional(ArchiveFilter.category(item)))
                                }
                            }
                            Section {
                                ForEach(CaptureCategory.allCases.filter { !$0.isDocument }, id: \.self) { item in
                                    Text(item.label).tag(Optional(ArchiveFilter.category(item)))
                                }
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("取り込みと設定", systemImage: "ellipsis.circle", content: actions)
                }
            }
            .navigationDestination(for: RecordLink.self) { link in
                DetailView(id: link.id, page: link.page, query: link.query, addPage: addPage)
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

    private var captureButton: some View {
        Button(action: capture) {
            Label("撮る", systemImage: "camera.fill")
                .labelStyle(.titleAndIcon)
                .font(.seed(.headline, weight: .semibold))
                .padding(.horizontal, 32)
                .padding(.vertical, 12)
                .frame(minHeight: 52)
                .foregroundStyle(Color(red: 0.04, green: 0.18, blue: 0.16))
                .background(Color.shutter, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var filters: some View {
        Group {
            if typeSize.isAccessibilitySize {
                Picker("表示", selection: $shelf) {
                    ForEach(Shelf.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu).labelsHidden()
            } else {
                HStack(spacing: 0) {
                    ForEach(Shelf.allCases, id: \.self) { item in
                        let active = item == shelf
                        Button { shelf = item } label: {
                            Text(item.rawValue)
                                .font(.seed(.subheadline, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? Color("Ink") : .supportingText)
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                                .overlay(alignment: .bottom) {
                                    if active { Capsule().fill(Color("Ink")).frame(height: 3) }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .background(alignment: .bottom) {
                    Rectangle().fill(Color(uiColor: .separator)).frame(height: 0.5)
                }
            }
        }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        if let category {
            Button("\(category.label)の絞り込みを解除", systemImage: "xmark.circle") { self.category = nil }
                .font(.seed(.subheadline))
        }
    }

    @ViewBuilder private func dates(_ list: DeadlineList) -> some View {
        if list.isEmpty {
            empty.listRowSeparator(.hidden)
        } else {
            if !list.upcoming.isEmpty {
                Section { rows(list.upcoming, context: .deadlines) } header: {
                    Text("今日からの期限と通知").foregroundStyle(Color.supportingText)
                }
            }
            if !list.review.isEmpty {
                Section { rows(list.review, context: .review) } header: {
                    Text("写真で確認").foregroundStyle(Color.supportingText)
                }
            }
            if !list.past.isEmpty {
                Section { rows(list.past, context: .deadlines) } header: {
                    Text("過ぎた日付").foregroundStyle(Color.supportingText)
                }
            }
        }
    }

    private func rows(_ records: [CaptureRecord], context: RowContext = .library) -> some View {
        ForEach(records) { record in
            CaptureRow(record: record, query: query, context: context)
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                .swipeActions(edge: .leading) {
                    Button(record.isPinned ? "ピンを外す" : "ピン留め", systemImage: record.isPinned ? "pin.slash" : "pin") {
                        Task { await store.togglePin(record.id) }
                    }.tint(Color("Ink"))
                }
        }
    }

    @ViewBuilder private var empty: some View {
        if store.records.isEmpty {
            ContentUnavailableView {
                Label("まだ写真がありません", systemImage: "photo.on.rectangle")
            } description: {
                Text("写真はこの端末に保存します。")
                    .foregroundStyle(Color.supportingText)
            } actions: { captureButton }
        } else if !query.isEmpty || category != nil {
            ContentUnavailableView {
                Label("見つかりませんでした", systemImage: "magnifyingglass")
            } actions: {
                if shelf != .all || category != nil {
                    Button("すべての写真から探す") { category = nil; shelf = .all }
                        .buttonStyle(.bordered).tint(Color("Ink"))
                } else {
                    Button("検索をやり直す") { query = ""; typing = true }
                        .buttonStyle(.bordered).tint(Color("Ink"))
                }
            }
        } else {
            let title = switch shelf {
            case .due: "期限や通知はありません"
            case .pinned: "ピン留めした写真はありません"
            case .finished: "完了した記録はありません"
            case .all: "写真はありません"
            }
            ContentUnavailableView {
                Label(title, systemImage: shelf == .due ? "calendar" : "tray")
            } actions: {
                Button("すべての写真を見る") { shelf = .all }
                    .buttonStyle(.bordered).tint(Color("Ink"))
            }
        }
    }
}

private enum RowContext { case library, deadlines, review }

private struct CaptureRow: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let record: CaptureRecord
    let query: String
    let context: RowContext

    var body: some View {
        let match = record.matchingPage(for: query)
        let reference = record.deadlineReference
        let target = match?.page ?? (context == .library ? nil : reference?.page)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        NavigationLink(value: RecordLink(id: record.id, page: target?.id, query: query)) {
            layout {
                if let page = target ?? record.pages.first {
                    PageThumbnail(page: page)
                        .frame(width: 80, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(record.title)
                        .font(.seed(.body, weight: .semibold))
                        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    if let excerpt = match?.line, excerpt != record.title {
                        Text(excerpt).font(.seed(.subheadline)).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    }
                    status(source: reference?.date.source, excerpt: match?.line).font(.seed(.footnote))
                    metadata(target).font(.seed(.footnote)).foregroundStyle(Color.supportingText)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private func status(source: String?, excerpt: String?) -> some View {
        if record.superseded == true {
            Label("変更のお知らせあり", systemImage: "exclamationmark.triangle")
        } else if record.needsBack {
            Label("裏面を確認", systemImage: "doc.on.doc")
        } else if !record.isCompleted {
            if let date = record.widgetDeadline, let due = record.deadlineCandidate {
                Label {
                    Text("\(due.label)の候補　\(date, format: .dateTime.year().month().day())")
                } icon: { Image(systemName: "calendar") }
                .foregroundStyle(Color("Ink"))
            } else if !record.isProcessing, let source, context != .library || record.deadlineCandidate != nil {
                if source != record.title && source != excerpt {
                    Text(context == .review ? source : "要確認　\(source)")
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                } else if context != .review {
                    Text("日付は写真で確認")
                }
            }
        }
        if let alarm = record.reminder {
            let confirmed = store.scheduled.contains(record.id)
            let prefix = alarm <= Date() ? "通知時刻を経過" : (confirmed ? "通知" : "予約未確認")
            Label {
                Text("\(prefix)　\(alarm, format: .dateTime.year().month().day().hour().minute())")
            } icon: { Image(systemName: confirmed ? "bell" : "clock") }
        }
    }

    private func metadata(_ target: CapturePage?) -> some View {
        var parts = [store.category(for: record).label]
        if context == .library && (target == nil || record.pages.count == 1) {
            let style = Date.FormatStyle.dateTime.locale(Locale(identifier: "ja_JP")).month().day()
            let thisYear = ArchiveText.calendar.isDate(record.createdAt, equalTo: .now, toGranularity: .year)
            let date = record.createdAt.formatted(thisYear ? style : style.year())
            parts.append("\(date)に記録")
        } else if context == .review && record.dates.count > 1 {
            parts.append("日付\(record.dates.count)件")
        }
        if record.pages.count > 1 {
            if let target {
                parts.append(record.pagePosition(target))
            } else { parts.append("\(record.pages.count)枚") }
        }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            if record.isPinned { Image(systemName: "pin.fill").accessibilityLabel("ピン留め") }
            if record.isCompleted { Image(systemName: "checkmark.circle.fill").accessibilityLabel("完了") }
            Text(parts.joined(separator: typeSize.isAccessibilitySize ? "\n" : "  ·  "))
        }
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
                    if denied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        Link("通知がオフです。設定を開く", destination: url)
                    } else if let issue = store.schedulingIssue {
                        Text(issue.message).font(.seed(.footnote)).foregroundStyle(Color.supportingText)
                    }
                } header: { Text("これから撮る写真") }
                footer: {
                    Text("年と期限がはっきり読めた写真が対象です。日付は写真でも確認してください。オフにすると自動の通知を取り消します。")
                }
                Section("保存と復元") {
                    RestoreButton()
                    Text("写真はこの端末のObotokに保存します。端末のバックアップには含まれず、アプリの削除で消えます。")
                        .font(.seed(.subheadline))
                    Text("家族に送ったコピーは、元の写真を消しても共有されます。")
                        .font(.seed(.subheadline))
                }
                Section {
                    DisclosureGroup("撮影と取り込みのヒント") {
                        Text("音量ボタンでも撮影できます。")
                        Text("ロック画面やコントロールセンターに「Obotok で撮る」を追加できます。")
                        Text("他のアプリの共有シートからも写真を取り込めます。")
                    }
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
