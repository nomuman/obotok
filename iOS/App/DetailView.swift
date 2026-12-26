import SwiftUI
import UIKit

struct DetailView: View {
    let id: UUID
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

    init(id: UUID, page: UUID?, addPage: @escaping (UUID) -> Void) {
        self.id = id
        self.addPage = addPage
        _selected = State(initialValue: page)
    }

    var body: some View {
        Group {
            if let record = store.record(id),
               let page = record.pages.first(where: { $0.id == selected }) ?? record.pages.first {
                content(record, page)
                    .navigationTitle(record.createdAt.formatted(.dateTime.year().month().day()))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(record.isPinned ? "ピンを外す" : "ピン留め", systemImage: record.isPinned ? "pin.fill" : "pin") {
                                Task { await store.togglePin(id) }
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            let url = ArchiveStore.fileURL(for: page)
                            FamilyShareButton(store: family, id: page.id, file: url)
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

    private func content(_ record: CaptureRecord, _ page: CapturePage) -> some View {
        List {
            Section {
                Button { expanded = page } label: {
                    FittedPage(page: page).frame(maxWidth: .infinity).frame(height: 270)
                        .background(Color(uiColor: .secondarySystemBackground))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .padding(9).background(.regularMaterial, in: Circle()).padding(9)
                        }
                }
                .accessibilityLabel("写真を拡大").buttonStyle(.plain)
                .listRowInsets(EdgeInsets())
                if record.pages.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(record.pages) { item in
                                Button { selected = item.id } label: {
                                    PageThumbnail(page: item).frame(width: 51, height: 62)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                        .padding(3).overlay(RoundedRectangle(cornerRadius: 7).stroke(
                                            item.id == page.id ? Color("Ink") : .clear, lineWidth: 2))
                                }
                                .accessibilityLabel("\((record.pages.firstIndex(where: { $0.id == item.id }) ?? 0) + 1)ページ")
                                .accessibilityAddTraits(item.id == page.id ? .isSelected : [])
                                .buttonStyle(.plain)
                            }
                        }.padding(2)
                    }
                }
                Button { name = record.alias; editingName = true } label: {
                    HStack {
                        Text(record.title).font(.seed(.headline)).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "pencil").accessibilityLabel("呼び名を変更")
                    }
                }
                Button(record.needsBack ? "裏面を撮る" : "ページを追加", systemImage: "plus.rectangle.on.rectangle") {
                    addPage(id)
                }
            }
            schedule(record)
            Section {
                if page.pending {
                    ProgressView("読み取り中")
                } else if page.failed || page.text.isEmpty {
                    Text(page.failed ? "文字を読み取れませんでした" : "文字は見つかりませんでした")
                    Button("もう一度読み取る") { Task { await store.retry(id) } }
                } else {
                    Text(page.text).font(.seed(.body)).textSelection(.enabled)
                }
                if !page.tags.isEmpty {
                    Text(page.tags.joined(separator: "　")).font(.seed(.footnote)).foregroundStyle(.secondary)
                }
            } header: { Text("このページの読み取り結果") }
            Section {
                SealedExportButton(record: record)
                Button("記録を削除", systemImage: "trash", role: .destructive) { deleting = true }
            }
        }
    }

    @ViewBuilder private func schedule(_ record: CaptureRecord) -> some View {
        Section {
            if record.superseded == true {
                Text("同じ組と行事の変更案内があります。元の期限と手動で設定した通知を確認してください。")
                    .font(.seed(.footnote))
            }
            if record.dates.count > 1 { Text("日付が複数あります。原文を確認してください。").font(.seed(.footnote)) }
            ForEach(record.dates) { value in
                VStack(alignment: .leading, spacing: 4) {
                    Text(value.source).textSelection(.enabled)
                    if !value.explicitYear || !value.confident {
                        Text("日付を写真で確認してください").foregroundStyle(.secondary).font(.seed(.footnote))
                    }
                }
            }
            if let reminder = record.reminder {
                if reminder > Date(), !store.scheduled.contains(record.id) {
                    Text(store.schedulingIssue ?? "通知の予約はまだ確認できていません")
                        .font(.seed(.footnote)).foregroundStyle(.secondary)
                }
                Button {
                    editingReminder = true
                } label: {
                    Label {
                        Text(reminder, format: .dateTime.year().month().day().weekday().hour().minute())
                    } icon: { Image(systemName: store.scheduled.contains(record.id) ? "bell.fill" : "clock") }
                }
                Button("通知を取り消す", role: .destructive) { Task { await store.setReminder(nil, for: id) } }
            } else if !record.isCompleted {
                if let date = record.suggestedReminder, record.dates.first?.explicitYear == true,
                   record.dates.first?.confident == true {
                    Button {
                        busy = true
                        Task { await store.setReminder(date, for: id); busy = false }
                    } label: {
                        Label("\(date.formatted(.dateTime.month().day().hour().minute()))に通知", systemImage: "bell")
                    }.disabled(busy)
                }
                Button("日時を選んで通知", systemImage: "calendar.badge.clock") { editingReminder = true }
            }
            if let days = record.learnedLeadDays, let task = record.taskLabel {
                Button("「\(task)」の\(days)日前の設定を忘れる") {
                    Task { await store.forgetRule(for: id) }
                }.font(.seed(.footnote))
            }
            Button(record.isCompleted ? "未完了に戻す" : "完了して通知を止める",
                   systemImage: record.isCompleted ? "arrow.uturn.backward" : "checkmark.circle") {
                Task { await store.toggleCompleted(id) }
            }
        } header: {
            Text(record.automatic && record.reminder != nil ? "自動で設定した通知" : "期限と通知")
        }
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
        let value = record.reminder ?? record.suggestedReminder ?? next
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
            let value = await store.thumbnail(for: page)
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
            Button("閉じる", systemImage: "xmark.circle.fill") { dismiss() }
                .labelStyle(.iconOnly).font(.system(size: 26)).foregroundStyle(.white, .black)
                .frame(width: 52, height: 52)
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
