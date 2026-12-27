import SwiftUI
import UIKit

struct DetailView: View {
    let id: UUID
    let query: String
    let showDeadlines: () -> Void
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sharing: FamilySelection?
    @State private var readingOpen = false

    init(id: UUID, page: UUID?, query: String, addPage: @escaping (UUID) -> Void, showDeadlines: @escaping () -> Void) {
        self.id = id
        self.query = query
        self.showDeadlines = showDeadlines
        self.addPage = addPage
        _selected = State(initialValue: page)
    }

    var body: some View {
        Group {
            if let record = store.record(id),
               let page = record.pages.first(where: { $0.id == selected }) ?? record.pages.first {
                VStack(spacing: 0) {
                    header(record, page)
                    GeometryReader { bounds in
                        content(record, page, size: bounds.size)
                    }
                }
                .foregroundStyle(Paper.chalk).tint(Paper.chalk)
                .background(Paper.desk.ignoresSafeArea())
                .toolbar(.hidden, for: .navigationBar)
                .sharePreview($sharing, store: family)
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

    private func usesPhotoTitle(_ record: CaptureRecord, _ page: CapturePage) -> Bool {
        if !query.isEmpty { return record.matchingPage(for: query)?.page.id != page.id }
        return record.dates.isEmpty && record.reminder == nil && record.superseded != true
    }

    private func header(_ record: CaptureRecord, _ page: CapturePage) -> some View {
        PageHeader {
            Button { name = record.alias; editingName = true } label: {
                HStack(spacing: 5) {
                    if record.isPinned { Image(systemName: "pin.fill") }
                    Text(usesPhotoTitle(record, page) ? "原本" : record.title)
                }
                .frame(minHeight: 44)
            }
            .accessibilityLabel("\(record.title)、呼び名を変更")
        } actions: {
            Menu {
                Button(record.isPinned ? "ピンを外す" : "ピン留め", systemImage: record.isPinned ? "pin.slash" : "pin") {
                    Task { await store.togglePin(id) }
                }
                Button("呼び名を変更", systemImage: "pencil") { name = record.alias; editingName = true }
                Button(record.needsBack ? "裏面を撮る" : "ページを追加", systemImage: "plus.rectangle.on.rectangle") {
                    addPage(id)
                }
                Button(shareLabel(record, page), systemImage: "square.and.arrow.up") {
                    sharing = FamilySelection(record: record, page: page)
                }
                Button("記録を削除", systemImage: "trash", role: .destructive) { deleting = true }
            } label: {
                Image(systemName: "ellipsis").iconTarget(22)
            }.accessibilityLabel("記録の操作")
        }
    }

    private func content(_ record: CaptureRecord, _ page: CapturePage, size: CGSize) -> some View {
        let dated = query.isEmpty && (!record.dates.isEmpty || record.reminder != nil || record.superseded == true)
        let match = record.matchingPage(for: query)
        let excerpt = (match?.page.id == page.id ? match?.line : nil) ?? page.matchingLine(query)
        let source = record.deadlineReference
        let mark = dated ? (source?.page.id == page.id ? record.preparationLine ?? source?.date.source : nil) : excerpt
        let photoHeight = dated ? min(316, max(194, size.height * 0.415)) : min(328, max(198, size.height * 0.37))
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id("start")
                    if !dated { headline(record, page, excerpt: excerpt) }
                    Button { expanded = page } label: {
                        PagePhoto(page: page, placement: .full, line: mark, query: query)
                            .id(page.id)
                            .frame(maxWidth: size.width - 44, maxHeight: photoHeight)
                            .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
                            .rotationEffect(.degrees(dated ? -1 : 0))
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, minHeight: photoHeight)
                    .padding(.top, dated ? 18 : 6)
                    .padding(.bottom, dated ? 32 : 24)
                    .accessibilityLabel("写真を拡大").accessibilityValue(record.pagePosition(page))
                    VStack(alignment: .leading, spacing: 0) {
                        if dated {
                            notification(record, page)
                            Paper.rule.frame(height: 1).padding(.vertical, 20)
                        }
                        pageStrip(record, selected: page)
                        reading(page)
                        Button(shareLabel(record, page), systemImage: "square.and.arrow.up") {
                            sharing = FamilySelection(record: record, page: page)
                        }.buttonStyle(PaperButton())
                        if !dated {
                            Paper.rule.frame(height: 1).padding(.vertical, 24)
                            notification(record, page)
                        }
                        details(record)
                    }
                    .padding(.horizontal, 24).padding(.top, dated ? 23 : 20).padding(.bottom, 44)
                    .sheetEdge()
                }
            }
            .onChange(of: page.id) { _, _ in
                readingOpen = false
                proxy.scrollTo("start", anchor: .top)
            }
        }
    }

    private func headline(_ record: CaptureRecord, _ page: CapturePage, excerpt: String?) -> some View {
        let title = excerpt ?? record.title
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Ribbon().fill(Paper.sun).frame(width: 13, height: 19)
                Text(record.pages.count > 1 ? record.pagePosition(page) : "\(PrintDate.recorded(page.createdAt))に記録")
            }
            .foregroundStyle(Paper.onDesk).font(.seed(.subheadline))
            if title.count <= 14 && !typeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    if let token = query.split(whereSeparator: \.isWhitespace).last,
                       let range = title.range(of: String(token), options: [.caseInsensitive, .widthInsensitive]) {
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(String(title[..<range.lowerBound]))
                            Text(String(title[range])).marked(height: 10, offset: -4)
                            Text(String(title[range.upperBound...]))
                        }
                        .font(.seed(51, relativeTo: .largeTitle, weight: .bold))
                        .tracking(-1.7).fixedSize()
                        .accessibilityElement(children: .ignore).accessibilityLabel(title)
                    }
                    Text(title).font(.seed(38, relativeTo: .title, weight: .bold))
                        .tracking(-0.7).lineLimit(2).minimumScaleFactor(0.75).marked()
                }
            } else {
                Text(title).font(.seed(.title2, weight: .bold)).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 22).padding(.top, 24).padding(.bottom, 14)
    }

    private func shareLabel(_ record: CaptureRecord, _ page: CapturePage) -> String {
        guard record.pages.count > 1, let index = record.pages.firstIndex(where: { $0.id == page.id }) else {
            return "この写真を共有"
        }
        return "\(index + 1)枚目を共有"
    }

    private func pageStrip(_ record: CaptureRecord, selected page: CapturePage) -> some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            if record.pages.count > 1 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(Array(record.pages.enumerated()), id: \.element.id) { index, item in
                                let active = item.id == page.id
                                Button {
                                    if active { expanded = item } else { selected = item.id }
                                } label: {
                                    VStack(spacing: 5) {
                                        PageThumbnail(page: item).frame(width: 62, height: 50).clipped()
                                            .overlay { Rectangle().stroke(Paper.rule) }
                                            .padding(2)
                                            .overlay {
                                                if active { RoundedRectangle(cornerRadius: 4).stroke(Paper.ink, lineWidth: 2) }
                                            }
                                        Text(String(index + 1)).font(.seed(.footnote, weight: active ? .bold : .regular))
                                    }
                                }
                                .id(item.id).buttonStyle(.plain)
                                .accessibilityLabel(record.pagePosition(item))
                                .accessibilityHint(active ? "写真を拡大" : "このページを表示")
                                .accessibilityAddTraits(active ? .isSelected : [])
                            }
                        }.padding(2)
                    }
                    .onChange(of: page.id, initial: true) { _, id in proxy.scrollTo(id, anchor: .center) }
                }
            }
            Button(record.needsBack ? "裏面を撮る" : "ページを追加", systemImage: "plus") {
                addPage(id)
            }.font(.seed(.subheadline, weight: .semibold)).frame(minHeight: 44).layoutPriority(1)
        }
    }

    private func reading(_ page: CapturePage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Paper.rule.frame(height: 1).padding(.top, 15)
            DisclosureGroup(isExpanded: $readingOpen) {
                VStack(alignment: .leading, spacing: 10) {
                    if page.pending {
                        ProgressView("読み取り中")
                    } else if page.failed || page.text.isEmpty {
                        Text(page.failed ? "文字を読み取れませんでした" : "文字は見つかりませんでした")
                        Button("もう一度読み取る") { Task { await store.retry(id) } }.frame(minHeight: 44)
                    } else {
                        Text(page.text).font(.seed(.body)).lineSpacing(4).textSelection(.enabled)
                    }
                    if !page.tags.isEmpty {
                        Text(page.tags.joined(separator: "　")).font(.seed(.footnote)).foregroundStyle(Paper.soft)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text(page.pending ? "読み取り中" : (page.failed ? "読み取りを再試行" : "読み取った文字"))
                    .font(.seed(.callout, weight: .semibold)).frame(minHeight: 44)
            }
        }.padding(.bottom, 14)
    }

    private func details(_ record: CaptureRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Paper.rule.frame(height: 1)
            if record.deadlineCandidate != nil && record.widgetDeadline != nil {
                sources(record)
            }
            Text("記録日　\(PrintDate.dated(record.createdAt, year: true))")
                .font(.seed(.subheadline)).foregroundStyle(Paper.soft)
            let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Text("種類").font(.seed(.subheadline)).foregroundStyle(Paper.soft)
                Picker("種類", selection: Binding(
                    get: { record.categoryOverride },
                    set: { item in Task { await store.setCategory(item, for: id) } }
                )) {
                    Text("自動（\(record.automaticCategory.label)）").tag(nil as CaptureCategory?)
                    ForEach(CaptureCategory.allCases, id: \.self) { item in
                        Text(item.label).tag(Optional(item))
                    }
                }
                .pickerStyle(.menu).labelsHidden().frame(minHeight: 44)
            }
            SealedExportButton(record: record).frame(minHeight: 44)
            Button("記録を削除", systemImage: "trash", role: .destructive) { deleting = true }
                .frame(minHeight: 44).foregroundStyle(Paper.danger)
        }.font(.seed(.callout)).padding(.top, 28)
    }

    @ViewBuilder private func notification(_ record: CaptureRecord, _ page: CapturePage) -> some View {
        if let date = record.widgetDeadline, let deadline = record.deadlineCandidate {
            let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                HStack(spacing: 9) {
                    Ribbon().fill(Paper.gold).frame(width: 15, height: 23)
                    Text(deadline.label + "候補").font(.seed(.subheadline)).foregroundStyle(Paper.soft)
                }
                Text(PrintDate.dated(date, year: true)).font(.seed(.headline, weight: .bold))
                    .frame(maxWidth: .infinity, alignment: typeSize >= .xxLarge ? .leading : .trailing)
            }
            if record.pages.count > 1, let source = record.deadlineReference?.page, source.id != page.id {
                Button(record.pagePosition(source) + "の日付を確認") { selected = source.id }.frame(minHeight: 44)
            }
            Text(record.preparationTitle ?? record.title)
                .font(.seed(24, relativeTo: .title2, weight: .bold)).tracking(-0.4)
                .padding(.top, 11).textSelection(.enabled)
            Paper.rule.frame(height: 1).padding(.vertical, 18)
        } else if !record.dates.isEmpty || record.superseded == true {
            VStack(alignment: .leading, spacing: 12) { sources(record) }
            Paper.rule.frame(height: 1).padding(.vertical, 18)
        }
        ReminderControls(record: record, showDeadlines: showDeadlines) { editingReminder = true }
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

}

private extension CapturePage {
    var dateLines: String {
        var seen = Set<String>()
        return dates.map(\.source).filter { seen.insert($0).inserted }.joined(separator: "\n")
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
