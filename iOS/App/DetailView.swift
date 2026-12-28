import SwiftUI
import UIKit

struct DetailView: View {
    @EnvironmentObject private var sound: AppSound
    let id: UUID
    let query: String
    let showDeadlines: () -> Void
    let addPage: (UUID) -> Void
    let sharePhoto: (CaptureRecord, CapturePage) -> Void
    @EnvironmentObject private var store: ArchiveStore
    @State private var exportingPlus = false
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @Namespace private var photoTransition
    @Namespace private var thumbnailTransition
    @Namespace private var dateTransition
    @State private var expanded: ExpandedPhoto?
    @State private var preview: (id: UUID, image: UIImage)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editingReminder = false
    @State private var editingName = false
    @State private var newMark: IconMotion?
    @State private var name = ""
    @State private var deleting = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var readingOpen = false
    @State private var analysis: PhotoAnalysis?
    @State private var focusedEvent: UUID?
    @State private var pickingTool = false
    @State private var link: PhotoTool?
    @State private var addingLink: (page: UUID, tool: PhotoTool)?

    private struct ExpandedPhoto: Identifiable {
        let page: CapturePage
        let origin: Namespace.ID
        var id: UUID { page.id }
    }

    init(id: UUID, page: UUID?, query: String, event: UUID?, addPage: @escaping (UUID) -> Void,
         sharePhoto: @escaping (CaptureRecord, CapturePage) -> Void, showDeadlines: @escaping () -> Void) {
        self.id = id
        self.query = query
        self.showDeadlines = showDeadlines
        self.addPage = addPage
        self.sharePhoto = sharePhoto
        _selected = State(initialValue: page)
        _focusedEvent = State(initialValue: event)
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
                .background(Paper.desk)
                .toolbar(.hidden, for: .navigationBar)
                .task(id: PhotoAnalysis.Input(page, record)) {
                    let result = await PhotoAnalysis.read(page, alias: record.alias, records: store.records)
                    if !Task.isCancelled { analysis = result }
                }
                .sheet(isPresented: $pickingTool) {
                    PhotoToolPicker(page: page, choices: analysis?.choices(page, in: record) ?? [])
                }
                .sheet(isPresented: $exportingPlus) {
                    NavigationStack {
                        PlusView(record: record)
                            .toolbar { Button("閉じる") { exportingPlus = false } }
                    }.privacyCover()
                }
                .sheet(isPresented: $editingReminder) {
                    ReminderEditor(record: record).privacyCover()
                }
            } else if store.ready {
                ContentUnavailableView("記録が見つかりません", systemImage: "tray")
            } else { ProgressView() }
        }
        .fullScreenCover(item: $expanded, onDismiss: PictureInspector.didClose) { photo in
            let page = photo.page
            let image = preview?.id == page.id ? preview?.image : store.cachedThumbnail(for: page)
            PictureInspector(title: "写真", preview: image) {
                await store.originalPhoto(for: page)
            }
            .privacyCover()
            .navigationTransition(.zoom(sourceID: page.id, in: photo.origin))
        }
        .alert("呼び名", isPresented: $editingName) {
            TextField("例　寝室の加湿器", text: $name)
            Button("保存") { store.setAlias(name, for: id) }
            Button("キャンセル", role: .cancel) {}
        } message: { Text("「寝室の加湿器」と付けると、「寝室」でも探せます。空欄で保存すると呼び名を外せます。") }
        .alert("この記録をiPhoneから削除しますか？", isPresented: $deleting) {
            Button("記録を削除", role: .destructive) {
                Task {
                    await store.delete(id)
                    if store.record(id) == nil { dismiss() }
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("全ページと通知が消えます。元に戻せません。「家族の写真」や共有アルバムに追加した写真と、相手が保存した写真は残ります。共有コードも期限まで使えます。")
        }
    }

    private func usesPhotoTitle(_ record: CaptureRecord, _ page: CapturePage) -> Bool {
        if !query.isEmpty { return record.matchingPage(for: query)?.page.id != page.id }
        if !actions(record, page).isEmpty { return false }
        return record.dates.isEmpty && record.reminder == nil && record.superseded != true
    }

    private func actions(_ record: CaptureRecord, _ page: CapturePage) -> [PhotoTool] {
        analysis?.choices(page, in: record, event: focusedEvent) ?? []
    }

    private func header(_ record: CaptureRecord, _ page: CapturePage) -> some View {
        PageHeader {
            Button { name = record.alias; editingName = true } label: {
                HStack(spacing: 5) {
                    if record.isPinned {
                        PaperIcon(.pocketPin, size: 21).iconMotion(.pin, when: newMark == .pin)
                    }
                    if record.isCompleted {
                        PaperIcon(.pocketCheck, size: 21).iconMotion(.check, when: newMark == .check)
                    }
                    Text(usesPhotoTitle(record, page) ? "呼び名を変更" : record.title)
                }
                .frame(minHeight: 44)
                .transaction { $0.animation = nil }
            }
            .accessibilityLabel("\(record.title)、呼び名を変更")
            .onChange(of: record.isPinned) { _, value in newMark = value ? .pin : nil }
            .onChange(of: record.isCompleted) { _, value in newMark = value ? .check : nil }
            .accessibilityValue([record.isPinned ? "ピン留め" : nil, record.isCompleted ? "完了" : nil]
                .compactMap { $0 }.joined(separator: "、"))
        } actions: {
            Menu {
                Button("写真からできること", systemImage: "photo.badge.plus") { pickingTool = true }
                RecordActions(record: record)
                Button("呼び名を変更", systemImage: "pencil") { name = record.alias; editingName = true }
                Button(record.needsBack ? "裏面を撮る" : "ページを追加", systemImage: "plus.rectangle.on.rectangle") {
                    addPage(id)
                }
                Button(shareLabel(record, page), systemImage: "square.and.arrow.up") {
                    sharePhoto(record, page)
                }
                Button("PDF・テキスト書き出し", systemImage: "doc.richtext") { exportingPlus = true }
                Button("記録を削除", systemImage: "trash", role: .destructive) { deleting = true }
            } label: {
                Image(systemName: "ellipsis").iconTarget(22)
            }.accessibilityLabel("記録の操作")
        }
    }

    private func content(_ record: CaptureRecord, _ page: CapturePage, size: CGSize) -> some View {
        let choices = actions(record, page)
        let compact = !choices.isEmpty && query.isEmpty
        let dated = query.isEmpty && (!record.dates.isEmpty || record.reminder != nil || record.superseded == true)
        let match = record.matchingPage(for: query)
        let excerpt = (match?.page.id == page.id ? match?.line : nil) ?? page.matchingLine(query)
        let source = record.deadlineReference
        let mark = dated ? (source?.page.id == page.id ? record.preparationLine ?? source?.date.source : nil) : excerpt
        let photoHeight = dated || compact ? min(316, max(194, size.height * 0.415)) : min(328, max(198, size.height * 0.37))
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id("start")
                    if !dated && !compact { headline(record, page, excerpt: excerpt) }
                    if (dated || compact) && record.pages.count > 1 {
                        Text(record.pagePosition(page))
                            .font(.seed(.subheadline)).foregroundStyle(Paper.onDesk)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 4).accessibilityHidden(true)
                    }
                    Button { expanded = ExpandedPhoto(page: page, origin: photoTransition) } label: {
                        PagePhoto(page: page, placement: .full, line: mark, query: query) { image in
                            preview = (page.id, image)
                        }
                        .id(page.id)
                        .expandBadge()
                        .frame(maxWidth: max(0, size.width - 44), maxHeight: photoHeight)
                        .matchedTransitionSource(id: page.id, in: photoTransition)
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("写真を拡大").accessibilityValue(record.pagePosition(page))
                    .overlay {
                        if let analysis, let tool = choices.first, let preview, preview.id == page.id, query.isEmpty {
                            PhotoActionBadge(page: page, hints: analysis.hints, tool: tool,
                                             imageSize: preview.image.size, link: $link)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: photoHeight)
                    .padding(.top, (dated || compact) && record.pages.count == 1 ? 18 : 6)
                    .padding(.bottom, 24)
                    VStack(alignment: .leading, spacing: 0) {
                        PageQRCodes(page: page).id(page.id)
                        if let analysis, !choices.isEmpty {
                            PhotoActionPanel(record: record, page: page, analysis: analysis,
                                             choices: choices, link: $link, select: selectPage, addPage: {
                                if let tool = choices.first, tool == .reference || tool == .seat {
                                    addingLink = (page.id, tool)
                                }
                                addPage(id)
                            }, showMore: { pickingTool = true })
                            .id(page.id)
                        }
                        if dated {
                            notification(record, page)
                            Rectangle().fill(Paper.rule).frame(height: 1).padding(.vertical, 20)
                        }
                        pageStrip(record, selected: page)
                        reading(page)
                        Button(shareLabel(record, page), systemImage: "square.and.arrow.up") {
                            sharePhoto(record, page)
                        }.buttonStyle(PaperButton())
                        if !dated {
                            Rectangle().fill(Paper.rule).frame(height: 1).padding(.vertical, 24)
                            notification(record, page)
                        }
                        details(record)
                    }
                    .padding(.horizontal, 24).padding(.top, dated ? 23 : 20).padding(.bottom, 44)
                    .sheetEdge()
                }
            }
            .onChange(of: record.pages.count) { oldCount, newCount in
                if newCount > oldCount {
                    if let addingLink, addingLink.page == page.id {
                        link = addingLink.tool
                    } else {
                        selected = record.pages.last?.id
                    }
                    addingLink = nil
                }
            }
            .onChange(of: page.tools?.preferred) { _, _ in
                focusedEvent = nil
                proxy.scrollTo("start", anchor: .top)
            }
            .onChange(of: page.id) { _, _ in
                readingOpen = false
                focusedEvent = nil
                addingLink = nil
                link = nil
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.24)) { proxy.scrollTo("start", anchor: .top) }
            }
        }
    }

    private func headline(_ record: CaptureRecord, _ page: CapturePage, excerpt: String?) -> some View {
        let title = excerpt ?? record.title
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Ribbon().fill(Paper.tag).frame(width: 13, height: 19)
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

    private func selectPage(_ page: CapturePage) {
        sound.play(.page)
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.easeOut(duration: 0.16)) { selected = page.id }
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
                                    if active { expanded = ExpandedPhoto(page: item, origin: thumbnailTransition) }
                                    else { selectPage(item) }
                                } label: {
                                    VStack(spacing: 5) {
                                        PageThumbnail(page: item).frame(width: 50, height: 50).clipped()
                                            .matchedTransitionSource(id: item.id, in: thumbnailTransition)
                                            .overlay { Rectangle().stroke(Paper.rule) }
                                            .padding(2)
                                            .overlay {
                                                if active { RoundedRectangle(cornerRadius: 4).stroke(Paper.ink, lineWidth: 2) }
                                            }
                                        Text(String(index + 1)).font(.seed(.footnote, weight: active ? .bold : .regular))
                                    }
                                }
                                .id(item.id).buttonStyle(PressStyle())
                                .accessibilityLabel(record.pagePosition(item))
                                .accessibilityHint(active ? "写真を拡大" : "このページを表示")
                                .accessibilityAddTraits(active ? .isSelected : [])
                            }
                        }.padding(2)
                    }
                    .onChange(of: page.id, initial: true) { old, id in
                        withAnimation(old == id || reduceMotion ? nil : .smooth(duration: 0.22)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }
            Button { addPage(id) } label: {
                PaperLabel(title: record.needsBack ? "裏面を撮る" : "ページを追加", icon: .pocketAddPage, size: 24)
            }.font(.seed(.subheadline, weight: .semibold)).frame(minHeight: 44).layoutPriority(1)
        }
    }

    private func reading(_ page: CapturePage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().fill(Paper.rule).frame(height: 1).padding(.top, 15)
            DisclosureGroup(isExpanded: $readingOpen) {
                VStack(alignment: .leading, spacing: 10) {
                    if page.pending {
                        ProgressView("写真は保存済みです。文字を読み取り中です。")
                    } else if page.failed || page.text.isEmpty {
                        Text(page.failed ? "写真は保存済みです。読み取り直すか、呼び名を付けると後で探せます。" : "この写真に文字は見つかりませんでした。呼び名を付けると後で探せます。")
                        Button("呼び名を変更") {
                            name = store.record(id)?.alias ?? ""
                            editingName = true
                        }.frame(minHeight: 44)
                        Button("もう一度読み取る") { Task { await store.retry(id) } }.frame(minHeight: 44)
                    } else {
                        Text(page.text).font(.seed(.body)).lineSpacing(4).textSelection(.enabled)
                    }
                    if !page.tags.isEmpty {
                        Text(page.tags.joined(separator: "　")).font(.seed(.footnote)).foregroundStyle(Paper.soft)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text(page.pending ? "読み取り中" : (page.failed ? "文字を読み取れませんでした" : "読み取った文字"))
                    .font(.seed(.callout, weight: .semibold)).frame(minHeight: 44)
            }
        }.padding(.bottom, 14)
    }

    private func details(_ record: CaptureRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().fill(Paper.rule).frame(height: 1)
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
                    set: { store.setCategory($0, for: id) }
                )) {
                    Text("自動（\(store.automaticCategory(for: record).label)）").tag(nil as CaptureCategory?)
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
                    Text(deadline.candidateTitle).font(.seed(.subheadline)).foregroundStyle(Paper.soft)
                }
                let fullDate = PrintDate.dated(date, year: true)
                ViewThatFits(in: .horizontal) {
                    Text(fullDate).fixedSize()
                    Text(verbatim: "\(ArchiveText.calendar.component(.year, from: date))年\n\(PrintDate.dated(date))")
                }
                .font(.seed(.headline, weight: .bold))
                .frame(maxWidth: .infinity, alignment: typeSize >= .xxLarge ? .leading : .trailing)
                .accessibilityLabel(fullDate)
            }
            if record.pages.count > 1, let source = record.deadlineReference?.page, source.id != page.id {
                Button(record.pagePosition(source) + "の日付を確認") { selectPage(source) }.frame(minHeight: 44)
            }
            Text(record.preparationTitle ?? record.title)
                .font(.seed(24, relativeTo: .title2, weight: .bold)).tracking(-0.4)
                .padding(.top, 11).textSelection(.enabled)
            Rectangle().fill(Paper.rule).frame(height: 1).padding(.vertical, 18)
        } else if !record.dates.isEmpty || record.superseded == true {
            VStack(alignment: .leading, spacing: 12) { sources(record) }
            Rectangle().fill(Paper.rule).frame(height: 1).padding(.vertical, 18)
        }
        ReminderControls(record: record, showDeadlines: showDeadlines) { editingReminder = true }
    }

    @ViewBuilder private func sources(_ record: CaptureRecord) -> some View {
        if record.superseded == true {
            Label("変更のお知らせがあります。元の期限と自分で予約した通知を確認してください。", systemImage: "exclamationmark.triangle")
                .font(.seed(.subheadline))
        } else if record.dates.count > 1 {
            PaperLabel(title: "日付が\(record.dates.count)件あります。どれが期限か写真で確認してください。", icon: .pocketCalendar, size: 24)
                .font(.seed(.subheadline))
        } else if record.dates.first?.explicitYear == false {
            PaperLabel(title: "年を読み取れませんでした。何年の日付か写真で確認してください。", icon: .pocketCalendar, size: 24)
                .font(.seed(.subheadline))
        } else if record.dates.first?.confident == false {
            PaperLabel(title: "読み取った日付を写真と見比べてください。", icon: .pocketCalendar, size: 24)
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
                    Button { expanded = ExpandedPhoto(page: source, origin: dateTransition) } label: {
                        Image(systemName: "doc.text.magnifyingglass")
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(record.pages.count == 1 ? "日付を写真で確認" : "\(record.pagePosition(source))の日付を写真で確認")
                    .matchedTransitionSource(id: source.id, in: dateTransition)
                    .buttonStyle(PressStyle()).foregroundStyle(Paper.tint)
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
    @Namespace private var sourceTransition
    @State private var reviewing: CapturePage?
    @State private var remember = false
    @State private var working = false

    init(record: CaptureRecord) {
        self.record = record
        let next = Date.now.addingTimeInterval(3600)
        let value = record.reminder ?? record.notificationProposal ?? next
        _time = State(initialValue: value > Date() ? value : next)
    }

    private var nextTiming: String? {
        guard record.remember(time, calendar: ArchiveText.calendar) != nil,
              let timing = record.reminderTiming(time) else { return nil }
        return "\(timing) \(PrintDate.time(time))"
    }

    var body: some View {
        NavigationStack {
            Form {
                if record.dates.count == 1, let candidate = record.dates.first {
                    if let page = record.deadlineReference?.page {
                        Button { reviewing = page } label: {
                            HStack {
                                Text(candidate.source).multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Image(systemName: "doc.text.magnifyingglass")
                            }
                            .font(.seed(.subheadline)).frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                        .matchedTransitionSource(id: page.id, in: sourceTransition)
                        .accessibilityLabel("日付を写真で確認　\(candidate.source)")
                        .accessibilityValue(record.pagePosition(page))
                        .accessibilityIdentifier("reminderSourcePhoto")
                    } else {
                        Text(candidate.source).font(.seed(.subheadline))
                    }
                }
                DatePicker("通知する日時", selection: $time, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.graphical)
                if let task = record.taskLabel, let timing = nextTiming {
                    Section {
                        Toggle(isOn: $remember) {
                            Text("次回の候補にも使う")
                            Text("「\(task)」の通知")
                        }
                        .accessibilityLabel("次回の候補にも使う、対象は「\(task)」")
                    } footer: {
                        Text(remember
                             ? "次回からの候補は\(timing)です。自動通知の対象なら、その日時で予約します。"
                             : "オフのままなら今回だけです。オンにすると、次も\(timing)を候補にします。")
                    }
                }
            }
            .disabled(working)
            .navigationTitle("通知の予約").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }.disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("予約") {
                        working = true
                        Task {
                            await store.setReminder(time, for: record.id, remember: remember && nextTiming != nil)
                            working = false
                            if store.errorMessage == nil { dismiss() }
                        }
                    }.disabled(working || time <= Date())
                }
            }
        }
        .interactiveDismissDisabled(working)
        .fullScreenCover(item: $reviewing, onDismiss: PictureInspector.didClose) { page in
            PictureInspector(title: "日付を写真で確認", preview: store.cachedThumbnail(for: page)) {
                await store.originalPhoto(for: page)
            }
            .privacyCover()
            .navigationTransition(.zoom(sourceID: page.id, in: sourceTransition))
        }
        .archiveErrors()
    }
}
