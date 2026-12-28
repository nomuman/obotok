import SwiftUI
import UserNotifications

struct PageThumbnail: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    @State private var photo: (id: UUID, image: UIImage)?

    var body: some View {
        GeometryReader { proxy in
            if let image = (photo?.id == page.id ? photo?.image : nil) ?? store.cachedThumbnail(for: page) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            } else {
                Rectangle().fill(.secondary.opacity(0.15)).overlay { Image(systemName: "photo") }
            }
        }
        .task(id: page.id) {
            guard photo?.id != page.id else { return }
            let result = await store.thumbnail(for: page)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.14)) { photo = result.map { (page.id, $0) } }
        }
        .accessibilityHidden(true)
    }
}

enum ArchiveRoute: Hashable {
    case search, due
    case record(UUID, page: UUID? = nil, query: String = "", event: UUID? = nil)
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

extension CaptureRecord {
    var completionAction: String {
        if isCompleted { return "未完了に戻す" }
        let hasTimer = pages.contains { $0.tools?.timer != nil || $0.tools?.reply?.answer == .waiting }
        return reminder == nil && !hasTimer ? "完了にする" : "完了して通知も止める"
    }
}

struct RecordActions: View {
    let record: CaptureRecord
    @EnvironmentObject private var store: ArchiveStore

    var body: some View {
        Button(record.isPinned ? "ピンを外す" : "ピン留め", systemImage: record.isPinned ? "pin.slash" : "pin") {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.smooth(duration: 0.2)) { store.togglePin(record.id) }
        }
        CompletionButton(record: record)
    }
}

struct CompletionButton: View {
    let record: CaptureRecord
    @EnvironmentObject private var store: ArchiveStore

    var body: some View {
        Button(record.completionAction, systemImage: record.isCompleted ? "arrow.uturn.backward" : "checkmark.circle") {
            if record.isCompleted {
                UISelectionFeedbackGenerator().selectionChanged()
            } else {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
            }
            withAnimation(.smooth(duration: 0.2)) { store.toggleCompleted(record.id) }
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

struct ArchivePrompt<Icon: View>: View {
    enum Illustration: String {
        case photoBuddy = "PhotoBuddy"
        case firstPhoto = "FirstPhoto"
        case findPaper = "FindPaper"
        case deskCalendar = "DeskCalendar"
    }

    @Environment(\.appTheme) private var theme
    let image: Illustration
    let title: String
    let message: String
    let button: String
    let icon: Icon
    var compact = false
    var shortButton: String?
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var guidance: some View {
        Text(message)
            .font(.seed(.subheadline)).lineSpacing(3)
            .opacity(0.82)
    }

    var body: some View {
        let tight = compact || typeSize.isAccessibilitySize
        VStack(spacing: 0) {
            if !compact && typeSize < .accessibility4 {
                Image(decorative: theme.asset(image.rawValue)).resizable().scaledToFit()
                    .frame(height: typeSize.isAccessibilitySize ? 90 : 164)
                    .shadow(color: Paper.print.color(for: theme).opacity(0.16), radius: 9, x: 2, y: 8)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .padding(.bottom, 22)
            }
            HStack(spacing: 8) {
                if compact && !typeSize.isAccessibilitySize {
                    Image(decorative: theme.asset(image.rawValue)).resizable().scaledToFit().frame(height: 32)
                }
                Text(title)
                    .font(.seed(compact ? .headline : .title3, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
            }
            if !typeSize.isAccessibilitySize { guidance.padding(.top, 8) }
            Button(action: action) {
                Group {
                    if typeSize.isAccessibilitySize {
                        Text(compact ? shortButton ?? button : button)
                    } else {
                        Label { Text(button) } icon: { icon }
                    }
                }
                .font(.seed(.callout, weight: .bold))
                .padding(.horizontal, 18).padding(.vertical, 10)
                .frame(minHeight: 48).contentShape(Rectangle())
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(lineWidth: 1).opacity(0.5) }
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(button)
            .accessibilityHint(compact && typeSize.isAccessibilitySize ? message : "")
            .padding(.top, tight ? 14 : 22)
            if typeSize.isAccessibilitySize && !compact { guidance.padding(.top, 16) }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.vertical, tight ? 6 : 24)
    }
}

extension Destination {
    @MainActor func archivePath(in store: ArchiveStore) -> [ArchiveRoute] {
        switch self {
        case .search: return [.search]
        case .due: return [.due]
        case .detail(let id, let page, let event):
            return [.record(id, page: page ?? store.record(id)?.reminderPage?.id, event: event)]
        case .archive, .capture: return []
        }
    }
}

struct ArchiveView<Actions: View>: View {
    @EnvironmentObject private var sound: AppSound
    @State var path: [ArchiveRoute]
    let cameraPresented: Bool
    let addPage: (UUID) -> Void
    let sharePhoto: (CaptureRecord, CapturePage) -> Void
    let capture: () -> Void
    let importPhotos: () -> Void
    let family: () -> Void
    @ViewBuilder let actions: () -> Actions
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var shelf: Shelf = .all
    @State private var category: ArchiveFilter?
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
                .scrollIndicators(typeSize.isAccessibilitySize ? .automatic : .hidden)
                .animation(.easeOut(duration: 0.18), value: shelf)
                .animation(.easeOut(duration: 0.18), value: category)
            }
            .background(Paper.desk)
            .safeAreaInset(edge: .bottom, spacing: 0) { dock }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ArchiveRoute.self) { route in
                Group {
                    switch route {
                    case .search:
                        ArchiveSearch(category: $category, shelf: $shelf, capture: capture)
                    case .due:
                        DeadlinesView(capture: capture) {
                            clearFilters()
                            path = []
                        }
                    case .record(let id, let page, let query, let event):
                        DetailView(id: id, page: page, query: query, event: event, addPage: addPage, sharePhoto: sharePhoto) {
                            if path.dropLast().last == .due { path.removeLast() }
                            else { path.append(.due) }
                        }
                    }
                }
                .accessibilityHidden(cameraPresented)
                .swipeBack(enabled: !cameraPresented) {
                    if path.last == route {
                        withAnimation { _ = path.popLast() }
                    }
                }
            }
        }
        .onChange(of: path) { previous, next in
            if next.count > previous.count, case .record = next.last { sound.play(.page) }
        }
    }

    private var filtered: Bool { shelf != .all || category != nil }

    @ViewBuilder private func library(height: CGFloat) -> some View {
        let records = store.search("", filter: category).filter(shelf.includes)
        let selected = filtered || records.count < 2 ? nil : store.featuredRecord
        if let selected {
            FeaturedRecord(record: selected)
        }
        let filed = records.filter { $0.id != selected?.id }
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
            if days.isEmpty {
                if !store.records.isEmpty { controls(day: nil) }
                empty
            } else if filtered {
                resetFilters
            }
            ForEach(days, id: \.self) { day in
                if day == days.first {
                    controls(day: day)
                } else {
                    dayTitle(day).padding(.top, 26).padding(.bottom, 16)
                }
                let records = groups[day] ?? []
                if store.records.count == 1, !filtered, !list, let only = records.first {
                    FeaturedRecord(record: only, inFolder: true)
                } else if list || typeSize.isAccessibilitySize {
                    ForEach(records) { record in
                        filedPhoto(record, asRow: true)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 19), GridItem(.flexible())],
                              alignment: .leading, spacing: 13) {
                        ForEach(records) { record in
                            filedPhoto(record, asRow: false)
                        }
                    }.padding(.top, 6)
                }
            }
        }
        .padding(.horizontal, 21).padding(.bottom, 36)
        .frame(maxWidth: .infinity, minHeight: max(0, height - (selected == nil ? 124 : 334)),
               alignment: store.records.isEmpty ? .center : .topLeading)
        .background { Rectangle().fill(Paper.folder).padding(.top, -0.5).padding(.bottom, -height) }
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
            if !typeSize.isAccessibilitySize && day != nil {
                Button { withAnimation(.smooth(duration: 0.22)) { list.toggle() } } label: {
                    Image(systemName: list ? "square.grid.2x2" : "list.bullet").iconTarget(19)
                }.accessibilityLabel(list ? "写真を並べる" : "リストで表示")
                    .sensoryFeedback(.selection, trigger: list)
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

    private var filterSummary: String {
        [category?.label, shelf == .all ? nil : shelf.rawValue].compactMap { $0 }.joined(separator: "・")
    }

    private func clearFilters() {
        category = nil
        shelf = .all
    }

    private var resetFilters: some View {
        Button(action: clearFilters) {
            Label(filterSummary + "の絞り込みを解除", systemImage: "xmark.circle")
                .font(.seed(.subheadline, weight: .semibold)).frame(minHeight: 44)
        }.padding(.top, 6)
    }

    private func filedPhoto(_ record: CaptureRecord, asRow: Bool) -> some View {
        let active = record.pages.first { $0.tools?.timer != nil || $0.tools?.reply?.answer == .waiting }
        let route = record.pages.first?.tools?.route
        let stop = route.flatMap { trip in record.pages.first { $0.id == trip.page } }
        let page = (asRow ? record.reminderPage : nil) ?? active ?? stop ?? record.pages.first
        return NavigationLink(value: ArchiveRoute.record(record.id, page: page?.id)) {
            FiledRecord(record: record, page: page, asRow: asRow)
        }
        .buttonStyle(PressStyle())
        .contextMenu { RecordActions(record: record) }
    }

    @ViewBuilder private var empty: some View {
        if store.records.isEmpty {
            ArchivePrompt(image: .photoBuddy, title: "まだ写真がありません",
                          message: "「撮る」でおたよりや家電のラベルを\nこのiPhoneに保存できます。",
                          button: "写真を取り込む", icon: PaperIcon(.pocketPhotos, size: 26)) {
                clearFilters()
                importPhotos()
            }
        } else {
            ArchivePrompt(image: .findPaper, title: "条件に合う写真はありません",
                          message: "「\(filterSummary)」で絞り込んでいます。",
                          button: "絞り込みを解除", icon: Image(systemName: "xmark.circle"), action: clearFilters)
        }
    }

    private var dock: some View {
        HStack(alignment: .bottom, spacing: 0) {
            NavigationLink(value: ArchiveRoute.search) { dockItem(.pocketSearch, "探す", motion: .search) }
            Button(action: capture) {
                VStack(spacing: 3) {
                    PaperIcon(.pocketCamera, size: 44).iconMotion(.camera)
                        .frame(width: 56, height: 56)
                        .background(Paper.sun, in: Circle())
                        .padding(4).background(Paper.folder, in: Circle())
                        .overlay { Circle().stroke(Paper.shutterRing, lineWidth: 2) }
                    Text("撮る")
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
            }
            .accessibilityLabel("撮る")
            NavigationLink(value: ArchiveRoute.due) { dockItem(.pocketCalendar, "期限", motion: .calendar) }
        }
        .font(.seed(.footnote, weight: .semibold)).dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 16).padding(.top, typeSize.isAccessibilitySize ? 8 : -19)
        .buttonStyle(DockPressStyle()).foregroundStyle(Paper.folderInk)
        .background(alignment: .top) { Rectangle().fill(Paper.folderRule).frame(height: 1) }
        .background(Paper.folder, ignoresSafeAreaEdges: .bottom)
    }

    private func dockItem(_ icon: PocketIcon, _ title: String, motion: IconMotion) -> some View {
        VStack(spacing: 3) {
            PaperIcon(icon, size: 36).iconMotion(motion)
            Text(title)
        }
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .bottom)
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
    let page: CapturePage?
    let asRow: Bool

    var body: some View {
        let layout = asRow ? AnyLayout(HStackLayout(spacing: 15))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
        layout {
            if let page {
                PageThumbnail(page: page)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(width: asRow ? 52 : nil)
                    .photoCorners(border: asRow ? 2 : 4)
                    .overlay(alignment: .bottomTrailing) {
                        if !asRow && record.pages.count > 1 {
                            Text("\(record.pages.count)枚")
                                .font(.seed(.footnote, weight: .bold))
                                .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Paper.badge, in: RoundedRectangle(cornerRadius: 5))
                                .padding(9)
                        }
                    }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    if record.isPinned { PaperIcon(.pocketPin, size: 19, label: "ピン留め") }
                    if record.isCompleted { PaperIcon(.pocketCheck, size: 19, label: "完了") }
                    Text(record.title).tracking(-0.6)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }.font(.seed(asRow ? .body : .subheadline, weight: .semibold))
                if let summary = page?.toolSummary ?? record.pages.first?.toolSummary {
                    Text(summary).foregroundStyle(Paper.folderSoft).lineLimit(2)
                }
                if asRow {
                    let position = page.map(record.pagePosition) ?? ""
                    Text(store.category(for: record).label + (position.isEmpty ? "" : "　" + position))
                    if let issue = record.reviewMessage { Text(issue) }
                    if let date = record.widgetDeadline, let label = record.deadlineCandidate?.label {
                        Text("\(label)候補　\(PrintDate.dated(date, year: true))")
                    }
                    if let date = record.reminder ?? record.notificationProposal {
                        let state = store.reminderStatus(for: record).summary
                        Text("\(state)　\(PrintDate.recorded(date)) \(PrintDate.time(date))")
                    }
                }
            }
            .font(.seed(.footnote)).frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, asRow ? 10 : 0)
        .overlay(alignment: .bottom) { if asRow { Rectangle().fill(Paper.folderRule).frame(height: 1) } }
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
                Section { ThemeSettingsLink() }
                Section {
                    Toggle(isOn: Binding(
                        get: { store.autoReminders },
                        set: { enabled in
                            working = true
                            Task {
                                await store.setAutoReminders(enabled)
                                await check()
                                working = false
                            }
                        }
                    )) {
                        PaperLabel(title: "期限の前に知らせる", icon: .pocketBell, size: 32)
                    }.disabled(working)
                    if denied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        Link("通知がオフです。設定を開く", destination: url)
                    } else if let issue = store.schedulingIssue {
                        Text(issue.message).font(.seed(.footnote)).foregroundStyle(Color.supportingText)
                    }
                } header: { Text("これから撮る写真") }
                footer: {
                    Text("年と期限がはっきり読めた写真が対象です。日付は写真でも確認してください。オフにすると自動の通知を取り消します。")
                }
                Section {
                    NavigationLink {
                        PlusView()
                    } label: {
                        PaperLabel(title: "Obotok Plus", icon: .pocketPlus, size: 32)
                    }
                } footer: { Text("PDF・テキスト書き出しと購入の復元") }
                SoundSettings()
                Section("保存と復元") {
                    RestoreButton()
                    Text("写真はこの端末のObotokに保存します。端末のバックアップには含まれず、アプリの削除で消えます。")
                        .font(.seed(.subheadline))
                    Text("共有コードは24時間有効です。元の写真を消しても、相手が保存したコピーは残ります。")
                        .font(.seed(.subheadline))
                }
                Section {
                    DisclosureGroup {
                        Text("音量ボタンでも撮影できます。")
                        Text("ロック画面やコントロールセンターに「Obotok で撮る」を追加できます。")
                        Text("他のアプリの共有シートからも写真を取り込めます。")
                    } label: {
                        PaperLabel(title: "撮影と取り込みのヒント", icon: .pocketBulb, size: 32)
                    }
                }
                Section("このアプリについて") {
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                       let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                        LabeledContent("バージョン", value: "\(version)（\(build)）")
                    }
                    Link("プライバシーポリシー", destination: ObotokPages.privacy)
                    Link("使い方とお問い合わせ", destination: ObotokPages.support)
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
