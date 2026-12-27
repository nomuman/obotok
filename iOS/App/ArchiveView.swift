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

enum ArchiveRoute: Hashable {
    case search, due
    case record(UUID, page: UUID? = nil, query: String = "")
}

enum Shelf: String, CaseIterable {
    case all = "すべて", pinned = "ピン留め", finished = "完了"

    func includes(_ record: CaptureRecord) -> Bool {
        switch self {
        case .all: return true
        case .pinned: return record.isPinned
        case .finished: return record.isCompleted
        }
    }
}

struct ArchiveFilters: View {
    @Binding var category: ArchiveFilter?
    @Binding var shelf: Shelf

    var body: some View {
        Picker("表示", selection: $shelf) {
            ForEach(Shelf.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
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

struct ArchiveView<Actions: View>: View {
    let initial: Destination
    let addPage: (UUID) -> Void
    let capture: () -> Void
    let family: () -> Void
    @ViewBuilder let actions: () -> Actions
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var path = [ArchiveRoute]()
    @State private var shelf: Shelf = .all
    @State private var category: ArchiveFilter?
    @State private var started = false
    @AppStorage("archiveList") private var list = false

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { bounds in
                ScrollView {
                    VStack(spacing: 0) {
                        BrandBar(family: family, actions: actions)
                        if store.ready {
                            library(height: bounds.size.height)
                        } else {
                            ProgressView("読み込み中").tint(Paper.chalk).foregroundStyle(Paper.chalk).padding(40)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .background(Paper.desk.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { dock }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ArchiveRoute.self) { route in
                switch route {
                case .search:
                    ArchiveSearch(category: $category, shelf: $shelf)
                case .due:
                    DeadlinesView()
                case .record(let id, let page, let query):
                    DetailView(id: id, page: page, query: query, addPage: addPage) { path = [.due] }
                }
            }
            .task {
                guard !started else { return }
                started = true
                switch initial {
                case .search: path = [.search]
                case .due: path = [.due]
                case .detail(let id, let page): path = [.record(id, page: page)]
                default: break
                }
            }
        }
    }

    private var filtered: Bool { shelf != .all || category != nil }

    @ViewBuilder private func library(height: CGFloat) -> some View {
        let records = store.search("", filter: category).filter(shelf.includes)
        let selected = filtered ? nil : CaptureRecord.featured(in: records, now: .now, calendar: ArchiveText.calendar)
        if let selected {
            FeaturedRecord(record: selected)
        }
        let filed = records.filter { records.count == 1 || $0.id != selected?.id }
        let groups = Dictionary(grouping: filed) { ArchiveText.calendar.startOfDay(for: $0.createdAt) }
        let days = groups.keys.sorted(by: >)
        Text("撮ったもの")
            .font(.seed(19, relativeTo: .headline, weight: .bold))
            .foregroundStyle(Paper.folderInk)
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, 24).padding(.top, 8).padding(.trailing, 56)
            .frame(minHeight: 44, alignment: .leading)
            .background(FolderTab().fill(Paper.folder))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, selected == nil ? 24 : 0)
        LazyVStack(alignment: .leading, spacing: 0) {
            if filtered { resetFilters }
            if days.isEmpty {
                controls(day: nil)
                empty
            }
            ForEach(days, id: \.self) { day in
                if day == days.first {
                    controls(day: day)
                } else {
                    dayTitle(day).padding(.top, 26).padding(.bottom, 16)
                }
                let records = groups[day] ?? []
                if list || typeSize.isAccessibilitySize {
                    ForEach(records) { record in
                        filedPhoto(record, asRow: true)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 19), GridItem(.flexible())],
                              alignment: .leading, spacing: 13) {
                        ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                            filedPhoto(record, asRow: false, angle: [-2.1, 2.3, -0.9, 1.2][index % 4])
                        }
                    }.padding(.top, 6)
                }
            }
        }
        .padding(.horizontal, 21).padding(.bottom, 36)
        .frame(maxWidth: .infinity, minHeight: max(0, height - (selected == nil ? 124 : 334)), alignment: .topLeading)
        .background { Paper.folder.padding(.top, -0.5).padding(.bottom, -height) }
        .foregroundStyle(Paper.folderInk)
        .tint(Paper.folderInk)
    }

    private func dayTitle(_ day: Date) -> some View {
        Text(PrintDate.recorded(day)).font(.seed(.subheadline, weight: .semibold))
            .foregroundStyle(Paper.folderSoft).padding(.leading, 3).accessibilityAddTraits(.isHeader)
    }

    private func controls(day: Date?) -> some View {
        HStack(spacing: 4) {
            if let day { dayTitle(day) }
            Spacer(minLength: 0)
            if !typeSize.isAccessibilitySize && !store.records.isEmpty {
                Button { list.toggle() } label: {
                    Image(systemName: list ? "square.grid.2x2" : "list.bullet").iconTarget(19)
                }.accessibilityLabel(list ? "写真を並べる" : "リストで表示")
            }
            if !store.records.isEmpty {
                Menu {
                    ArchiveFilters(category: $category, shelf: $shelf)
                } label: {
                    Image(systemName: "slider.horizontal.3").iconTarget(19)
                }.accessibilityLabel("種類、ピン留め、完了で絞り込む")
            }
        }
        .padding(.trailing, -9).frame(minHeight: 50)
        .buttonStyle(.plain)
    }

    private var resetFilters: some View {
        let labels = [category?.label, shelf == .all ? nil : shelf.rawValue].compactMap { $0 }
        return Button {
            category = nil
            shelf = .all
        } label: {
            Label(labels.joined(separator: "・") + "の絞り込みを解除", systemImage: "xmark.circle")
                .font(.seed(.subheadline, weight: .semibold)).frame(minHeight: 44)
        }.padding(.top, 6)
    }

    private func filedPhoto(_ record: CaptureRecord, asRow: Bool, angle: Double = 0) -> some View {
        NavigationLink(value: ArchiveRoute.record(record.id)) {
            FiledRecord(record: record, asRow: asRow, angle: angle)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(record.isPinned ? "ピンを外す" : "ピン留め", systemImage: record.isPinned ? "pin.slash" : "pin") {
                Task { await store.togglePin(record.id) }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle").font(.system(size: 32))
            Text(filtered ? "条件に合う写真はありません" : "まだ写真がありません")
                .font(.seed(.headline, weight: .semibold))
            if !filtered { Text("写真はこの端末に保存します。").font(.seed(.subheadline)) }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 40)
    }

    private var dock: some View {
        HStack(spacing: 0) {
            NavigationLink(value: ArchiveRoute.search) { dockItem("magnifyingglass", "探す") }
            Button(action: capture) {
                VStack(spacing: 3) {
                    Image(systemName: "camera").font(.system(size: 25, weight: .semibold))
                        .frame(width: 56, height: 56)
                        .background(Paper.sun, in: Circle())
                        .padding(4).background(Paper.folder, in: Circle())
                        .overlay { Circle().stroke(Paper.folderInk, lineWidth: 2) }
                    Text("撮る")
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
            }
            .accessibilityLabel("撮る")
            NavigationLink(value: ArchiveRoute.due) { dockItem("calendar", "期限") }
        }
        .font(.seed(.footnote, weight: .semibold)).dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 16).padding(.top, -19)
        .buttonStyle(.plain).foregroundStyle(Paper.folderInk)
        .background(alignment: .top) { Paper.folderRule.frame(height: 1) }
        .background(Paper.folder.ignoresSafeArea(edges: .bottom))
    }

    private func dockItem(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 23, weight: .medium)).frame(height: 26)
            Text(title)
        }
        .padding(.top, 20)
        .frame(maxWidth: .infinity, minHeight: 68)
        .contentShape(Rectangle())
    }
}

private struct FolderTab: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: rect.width - 46, y: 0))
            path.addCurve(to: CGPoint(x: rect.width, y: rect.height),
                          control1: CGPoint(x: rect.width - 23, y: 0),
                          control2: CGPoint(x: rect.width - 28, y: rect.height))
            path.addLine(to: CGPoint(x: 0, y: rect.height))
            path.closeSubpath()
        }
    }
}

private struct FiledRecord: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let record: CaptureRecord
    let asRow: Bool
    let angle: Double

    var body: some View {
        let layout = asRow ? AnyLayout(HStackLayout(spacing: 15))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
        layout {
            if let page = record.pages.first {
                PageThumbnail(page: page)
                    .frame(width: asRow ? 75 : nil, height: asRow ? 52 : 91)
                    .photoCorners(angle: angle, border: asRow ? 2 : 4)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    if record.isPinned { Image(systemName: "pin.fill").accessibilityLabel("ピン留め") }
                    if record.isCompleted { Image(systemName: "checkmark.circle.fill").accessibilityLabel("完了") }
                    Text(record.title).tracking(-0.6)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }.font(.seed(asRow ? .body : .subheadline, weight: .semibold))
                if asRow {
                    Text(store.category(for: record).label + (record.pages.count > 1 ? "　\(record.pages.count)枚" : ""))
                    if let issue = record.reviewMessage { Text(issue) }
                    if let date = record.widgetDeadline, let label = record.deadlineCandidate?.label {
                        Text("\(label)候補　\(PrintDate.dated(date, year: true))")
                    }
                    if let date = record.reminder {
                        let state = date <= .now ? "通知時刻を経過" : (store.scheduled.contains(record.id) ? "予約済み" : "予約未確認")
                        Text("\(state)　\(PrintDate.recorded(date)) \(PrintDate.time(date))")
                    }
                }
            }
            .font(.seed(.footnote)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, asRow ? 10 : 0)
        .overlay(alignment: .bottom) { if asRow { Paper.folderRule.frame(height: 1) } }
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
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
