import SwiftUI
import UIKit

struct DetailView: View {
    let id: UUID
    let query: String
    let addPage: (UUID) -> Void
    @EnvironmentObject private var store: ArchiveStore
    @EnvironmentObject private var family: FamilyStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @State private var expanded: CapturePage?
    @State private var editingReminder = false
    @State private var editingName = false
    @State private var name = ""
    @State private var deleting = false
    @State private var busy = false

    init(id: UUID, page: UUID?, query: String, addPage: @escaping (UUID) -> Void) {
        self.id = id
        self.query = query
        self.addPage = addPage
        _selected = State(initialValue: page)
    }

    var body: some View {
        Group {
            if let record = store.record(id),
               let page = record.pages.first(where: { $0.id == selected }) ?? record.pages.first {
                GeometryReader { bounds in
                    content(record, page, photoHeight: min(248, max(180, bounds.size.height / 3)))
                }
                .navigationTitle(Text("記録日 \(record.createdAt, format: .dateTime.year().month(.twoDigits).day(.twoDigits))"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(record.isPinned ? "ピンを外す" : "ピン留め", systemImage: record.isPinned ? "pin.fill" : "pin") {
                            Task { await store.togglePin(id) }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        let url = ArchiveStore.fileURL(for: page)
                        FamilyShareButton(store: family, id: page.id, file: url, position: record.pagePosition(page))
                    }
                }
                .sheet(isPresented: $editingReminder) {
                    ReminderEditor(record: record).privacyCover()
                }
            } else if store.ready {
                ContentUnavailableView("記録が見つかりません", systemImage: "tray")
            } else { ProgressView() }
        }
        .fullScreenCover(item: $expanded) { page in
            PictureInspector(page: page).privacyCover()
        }
        .alert("呼び名", isPresented: $editingName) {
            TextField("例　寝室の加湿器", text: $name)
            Button("保存") { Task { await store.setAlias(name, for: id) } }
            Button("キャンセル", role: .cancel) {}
        } message: { Text("自分の言葉で検索できます。空にすると元の表示に戻ります。") }
        .confirmationDialog("全ページと通知を削除しますか？", isPresented: $deleting, titleVisibility: .visible) {
            Button("この端末から削除", role: .destructive) {
                Task {
                    await store.delete(id)
                    if store.record(id) == nil { dismiss() }
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: { Text("元に戻せません。家族に共有したコピーは残ります。") }
    }

    private func content(_ record: CaptureRecord, _ page: CapturePage, photoHeight: CGFloat) -> some View {
        List {
            Section {
                Button { name = record.alias; editingName = true } label: {
                    HStack(spacing: 12) {
                        Text(record.title).font(.seed(.title3, weight: .semibold)).foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        Image(systemName: "pencil").accessibilityLabel("呼び名を変更")
                    }
                }
                .accessibilityLabel("\(record.title)、呼び名を変更")
                Button { expanded = page } label: {
                    FittedPage(page: page)
                        .id(page.id)
                        .frame(maxWidth: .infinity).frame(height: photoHeight)
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 15, weight: .medium))
                                .frame(width: 36, height: 36)
                                .background(.regularMaterial, in: Circle()).padding(8)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("写真を拡大")
                .accessibilityValue(record.pagePosition(page))
                .listRowInsets(EdgeInsets())
                if let match = record.matchingPage(for: query), match.page.id == page.id,
                   let line = match.line, line != record.title {
                    Label {
                        Text(line).textSelection(.enabled)
                    } icon: { Image(systemName: "magnifyingglass").accessibilityLabel("一致した行") }
                }
                if record.pages.count > 1 {
                    pageStrip(record, selected: page)
                }
                Button(record.needsBack ? "裏面を撮る" : "ページを追加", systemImage: "plus.rectangle.on.rectangle") {
                    addPage(id)
                }
                Picker("種類", selection: Binding(
                    get: { record.categoryOverride },
                    set: { value in Task { await store.setCategory(value, for: id) } }
                )) {
                    Text("自動（\(record.automaticCategory.label)）").tag(nil as CaptureCategory?)
                    ForEach(CaptureCategory.allCases, id: \.self) { item in
                        Text(item.label).tag(Optional(item))
                    }
                }
                .pickerStyle(.menu)
            }
            let hasDates = !record.dates.isEmpty || record.reminder != nil || record.superseded == true
            if hasDates { schedule(record) }
            reading(page)
            if !hasDates { schedule(record) }
            Section {
                SealedExportButton(record: record)
                Button("記録を削除", systemImage: "trash", role: .destructive) { deleting = true }
            }
        }
        .contentMargins(.top, 12, for: .scrollContent)
        .listSectionSpacing(16)
    }

    private func pageStrip(_ record: CaptureRecord, selected page: CapturePage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(record.pagePosition(page)).font(.seed(.footnote)).foregroundStyle(Color.supportingText)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(record.pages) { item in
                            let active = item.id == page.id
                            Button { selected = item.id } label: {
                                PageThumbnail(page: item).frame(width: 48, height: 58)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                                    .padding(3)
                                    .overlay {
                                        if active {
                                            RoundedRectangle(cornerRadius: 8).stroke(Color("Ink"), lineWidth: 2)
                                        }
                                    }
                            }
                            .id(item.id)
                            .accessibilityLabel(record.pagePosition(item))
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .buttonStyle(.plain)
                        }
                    }.padding(2)
                }
                .onChange(of: page.id, initial: true) { _, id in proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func reading(_ page: CapturePage) -> some View {
        Section {
            if page.pending {
                ProgressView("読み取り中")
            } else if page.failed || page.text.isEmpty {
                Text(page.failed ? "文字を読み取れませんでした" : "文字は見つかりませんでした")
                Button("もう一度読み取る") { Task { await store.retry(id) } }
            } else {
                Text(page.text).font(.seed(.body)).lineSpacing(4).textSelection(.enabled)
            }
            if !page.tags.isEmpty {
                Text(page.tags.joined(separator: "　")).font(.seed(.footnote)).foregroundStyle(Color.supportingText)
            }
        } header: { Text("このページの読み取り結果").foregroundStyle(Color.supportingText) }
    }

    @ViewBuilder private func sources(_ record: CaptureRecord) -> some View {
        if record.superseded == true {
            Label("変更のお知らせがあります。元の期限と手動の通知を確認してください。", systemImage: "exclamationmark.triangle")
                .font(.seed(.subheadline))
        } else if record.dates.count > 1 {
            Label("複数の日付を写真で確認してください", systemImage: "calendar")
                .font(.seed(.subheadline))
        } else if let date = record.dates.first, !date.explicitYear || !date.confident {
            Label("日付を写真で確認してください", systemImage: "calendar")
                .font(.seed(.subheadline))
        }
        ForEach(record.pages.filter { !$0.dates.isEmpty }) { source in
            VStack(alignment: .leading, spacing: 6) {
                if record.pages.count > 1 {
                    Text(record.pagePosition(source)).font(.seed(.footnote)).foregroundStyle(Color.supportingText)
                }
                HStack(alignment: .center, spacing: 12) {
                    Text(source.dateLines).textSelection(.enabled).lineSpacing(5)
                    Spacer(minLength: 0)
                    Button { expanded = source } label: {
                        Image(systemName: "doc.text.magnifyingglass")
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(record.pages.count == 1 ? "日付を写真で確認" : "\(record.pagePosition(source))の日付を写真で確認")
                    .buttonStyle(.plain).foregroundStyle(Color("Ink"))
                }
            }
        }
    }

    private func schedule(_ record: CaptureRecord) -> some View {
        Section {
            sources(record)
            if let reminder = record.reminder {
                let elapsed = reminder <= Date()
                let confirmed = store.scheduled.contains(record.id)
                let pending = store.schedulingIssue == nil ? "予約を確認中" : "予約未確認"
                let state = elapsed ? "通知時刻を過ぎました" : (confirmed ? "通知を予約済み" : pending)
                Button { editingReminder = true } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.automatic ? "自動通知・\(state)" : state)
                                .font(.seed(.footnote)).foregroundStyle(Color.supportingText)
                            Text(reminder, format: .dateTime.year().month().day().weekday().hour().minute())
                        }
                    } icon: { Image(systemName: confirmed && !elapsed ? "bell.fill" : "clock") }
                }
                .accessibilityHint("通知の日時を変更")
                if !elapsed, !confirmed, let issue = store.schedulingIssue {
                    if case .unconfirmed = issue {
                        Button("同じ日時でもう一度予約", systemImage: "arrow.clockwise") {
                            store.retryReminder(for: id)
                        }
                    } else if case .notAllowed = issue, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        Link("通知がオフです。設定を開く", destination: url)
                    } else {
                        Text(issue.message).font(.seed(.footnote)).foregroundStyle(Color.supportingText)
                    }
                }
                Button(elapsed ? "過ぎた通知を外す" : "通知を取り消す", role: .destructive) {
                    Task { await store.setReminder(nil, for: id) }
                }
            } else if !record.isCompleted {
                let suggestion = record.notificationProposal
                if let date = suggestion {
                    Button {
                        busy = true
                        Task { await store.setReminder(date, for: id); busy = false }
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.taskLabel.map { "提案　\($0)" } ?? "通知の提案")
                                    .font(.seed(.footnote)).foregroundStyle(Color.supportingText)
                                Text("\(date, format: .dateTime.month().day().weekday().hour().minute())に通知を設定")
                                    .font(.seed(.body, weight: .semibold))
                            }
                        } icon: { Image(systemName: "bell.badge") }
                    }
                }
                Button(suggestion == nil ? "日時を選んで通知" : "別の日時を選ぶ", systemImage: "calendar.badge.clock") {
                    editingReminder = true
                }
            }
            if let days = record.learnedLeadDays, let task = record.taskLabel {
                let lead = days == 0 ? "当日" : "\(days)日前"
                Button("「\(task)」の\(lead)の設定を忘れる") {
                    Task { await store.forgetRule(for: id) }
                }.font(.seed(.subheadline))
            }
            let finish = record.reminder == nil ? "完了にする" : "完了して通知を止める"
            Button(record.isCompleted ? "未完了に戻す" : finish,
                   systemImage: record.isCompleted ? "arrow.uturn.backward" : "checkmark.circle") {
                Task { await store.toggleCompleted(id) }
            }
        } header: {
            Text(record.dates.isEmpty ? "通知" : "写真の日付と通知").foregroundStyle(Color.supportingText)
        }
        .disabled(busy)
    }
}

private extension CapturePage {
    var dateLines: String {
        var seen = Set<String>()
        return dates.map(\.source).filter { seen.insert($0).inserted }.joined(separator: "\n")
    }
}

extension CaptureRecord {
    func pagePosition(_ page: CapturePage) -> String {
        guard pages.count > 1, let index = pages.firstIndex(where: { $0.id == page.id }) else { return "" }
        return "\(pages.count)枚中\(index + 1)枚目"
    }

    fileprivate var notificationProposal: Date? {
        guard let date = deadlineCandidate, date.explicitYear, date.confident else { return nil }
        return suggestedReminder
    }
}

private struct ReminderEditor: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    let record: CaptureRecord
    @State private var time: Date
    @State private var remember = false
    @State private var working = false

    init(record: CaptureRecord) {
        self.record = record
        let next = Date.now.addingTimeInterval(3600)
        let value = record.reminder ?? record.notificationProposal ?? next
        _time = State(initialValue: value > Date() ? value : next)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let candidate = record.dates.first, record.dates.count == 1 {
                    Text(candidate.source).font(.seed(.subheadline))
                }
                DatePicker("通知する日時", selection: $time, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.graphical)
                if let task = record.taskLabel, let lead = record.remember(time, calendar: ArchiveText.calendar) {
                    Section {
                        Toggle("次の「\(task)」にも使う", isOn: $remember)
                    } footer: {
                        Text("次回は\(lead.days == 0 ? "当日" : "\(lead.days)日前")の\(time.formatted(.dateTime.hour().minute()))に提案します。自動通知が有効な場合は対象の写真に設定します。")
                    }
                }
            }
            .navigationTitle("通知").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        working = true
                        Task {
                            let allowed = record.remember(time, calendar: ArchiveText.calendar) != nil
                            await store.setReminder(time, for: record.id, remember: remember && allowed)
                            working = false
                            if store.errorMessage == nil { dismiss() }
                        }
                    }.disabled(working || time <= Date())
                }
            }
        }.archiveErrors()
    }
}

private struct FittedPage: View {
    let page: CapturePage
    @EnvironmentObject private var store: ArchiveStore
    @State private var picture: UIImage?
    var body: some View {
        Group {
            if let picture { Image(uiImage: picture).resizable().scaledToFit() }
            else { Image(systemName: "photo") }
        }.task(id: page.id) {
            picture = nil
            let value = await store.thumbnail(for: page, pixels: 1200)
            if !Task.isCancelled { picture = value }
        }
    }
}

private struct PictureInspector: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    @State private var photo: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let photo { ZoomableImage(image: photo) }
            else if failed { Text("写真を開けませんでした").foregroundStyle(.white) }
            else { ProgressView().tint(.white) }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 26)).foregroundStyle(.white, .black)
                    .frame(width: 52, height: 52).contentShape(Rectangle())
            }.accessibilityLabel("閉じる")
        }
        .task {
            if let data = try? await store.data(for: page), let image = UIImage(data: data) { photo = image }
            else { failed = true }
        }
    }
}

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    final class Coordinator: NSObject, UIScrollViewDelegate {
        let image = UIImageView()
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.maximumZoomScale = 10
        scroll.bouncesZoom = true
        let view = context.coordinator.image
        view.image = image
        view.contentMode = .scaleAspectFit
        view.frame = scroll.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.addSubview(view)
        return scroll
    }
    func updateUIView(_ view: UIScrollView, context: Context) {}
}
