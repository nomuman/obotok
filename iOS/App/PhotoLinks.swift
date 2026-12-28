import SwiftUI

struct PhotoChoices: View {
    @EnvironmentObject private var store: ArchiveStore
    let excluding: UUID
    var candidates: [CapturePage] = []
    var rejected: Set<UUID> = []
    let select: (CapturePage) -> Void
    @State private var query = ""

    var body: some View {
        let suggested = query.isEmpty ? candidates.filter { !rejected.contains($0.id) } : []
        let skip = rejected.union(suggested.map(\.id)).union([excluding])
        let other = store.search(query).flatMap(\.pages).filter { !skip.contains($0.id) }
        List {
            if !suggested.isEmpty {
                Section("候補") { photos(suggested) }
            }
            if !other.isEmpty {
                Section("撮ったもの") { photos(other) }
            }
            if suggested.isEmpty && other.isEmpty {
                ContentUnavailableView(query.isEmpty ? "選べる写真がありません" : "見つかりませんでした", systemImage: "photo.on.rectangle")
            }
        }
        .searchable(text: $query, prompt: "呼び名や文字で探す")
    }

    @ViewBuilder private func photos(_ pages: [CapturePage]) -> some View {
        ForEach(pages) { page in
            Button { select(page) } label: {
                HStack(spacing: 12) {
                    PageThumbnail(page: page).frame(width: 62, height: 62).clipped().photoCorners(border: 2)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(page.text.split(whereSeparator: \.isNewline).first.map(String.init)
                             ?? store.record(page.recordID)?.title ?? "写真")
                            .font(.seed(.body, weight: .bold)).lineLimit(2)
                        ToolText(text: PrintDate.recorded(page.createdAt) + "　" +
                                 (store.record(page.recordID)?.pagePosition(page) ?? ""))
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }.contentShape(Rectangle())
            }
        }
    }
}

struct PhotoLinkView: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    let tool: PhotoTool
    let hints: PhotoHints
    let open: () -> Void
    @State private var candidates = [CapturePage]()

    private var seating: Bool { tool == .seat }
    private var linkedID: UUID? { seating ? page.tools?.seat?.page : page.tools?.reference }

    var body: some View {
        let linked = store.page(linkedID)
        let suggested = candidates.first { page.tools?.rejected?.contains($0.id) != true }
        VStack(alignment: .leading, spacing: 12) {
            if seating {
                Text(page.tools?.seat?.code ?? hints.seat?.label ?? "チケットの座席")
                    .font(.seed(.largeTitle, weight: .bold)).marked(Paper.highlight)
            } else {
                Label(linked == nil ? "別紙参照" : "選んだ別紙", systemImage: "map")
                    .font(.seed(.subheadline, weight: .bold)).foregroundStyle(Paper.soft)
                if let photo = linked ?? suggested {
                    HStack {
                        PageThumbnail(page: photo).frame(width: 56, height: 56).clipped().photoCorners(border: 2)
                        VStack(alignment: .leading, spacing: 4) {
                            if linked == nil { ToolText(text: "別紙の候補") }
                            Text(photo.text.split(whereSeparator: \.isNewline).first.map(String.init)
                                 ?? store.record(photo.recordID)?.title ?? "写真")
                                .font(.seed(.headline, weight: .bold)).lineLimit(2)
                        }
                    }
                }
            }
            if linkedID != nil && linked == nil { ToolText(text: "選んだ写真が見つかりません。別の写真を選んでください。") }
            Button(seating ? "座席表で見る" : (linked == nil ? "別紙を確かめる" : "別紙を見る"),
                   systemImage: seating ? "mappin" : "map", action: open)
                .buttonStyle(PaperButton())
            if linkedID != nil {
                Button(seating ? "座席表を外す" : "別紙を外す", systemImage: "link") {
                    store.updateTools(page) { tools in
                        if seating { tools.seat = nil } else { tools.reference = nil }
                    }
                }.font(.seed(.subheadline)).frame(minHeight: 44)
            } else if !seating, !(page.tools?.rejected ?? []).isEmpty {
                Button("外した候補を戻す", systemImage: "arrow.uturn.backward") {
                    store.updateTools(page) { $0.rejected = nil }
                }.font(.seed(.subheadline)).frame(minHeight: 44)
            }
        }
        .task(id: page.tools?.rejected) {
            guard !seating, linkedID == nil else { return }
            let records = store.records
            let result = await Task.detached { page.relatedPages(in: records, seating: false) }.value
            if !Task.isCancelled { candidates = result }
        }
    }
}

struct PhotoLinkEditor: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    let page: CapturePage
    let tool: PhotoTool
    let hints: PhotoHints
    let add: () -> Void
    @State private var selection: CapturePage?
    @State private var candidates = [CapturePage]()
    @State private var rejected = Set<UUID>()
    @State private var code = ""
    @State private var mark: CGPoint?
    @State private var suggested = false
    @State private var ready = false

    private var seating: Bool { tool == .seat }
    private var linkedID: UUID? { seating ? page.tools?.seat?.page : page.tools?.reference }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if !ready {
                    ProgressView()
                } else if let selection {
                    preview(selection)
                } else {
                    PhotoChoices(excluding: page.id, candidates: candidates, rejected: rejected, select: choose)
                    Button(seating ? "座席表を撮る" : "別紙を撮る", systemImage: "camera") {
                        dismiss()
                        add()
                    }.buttonStyle(PaperButton(outlined: true)).padding(.horizontal, 20)
                }
            }
            .navigationTitle(seating ? "座席表" : "別紙")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                if selection != nil {
                    ToolbarItem(placement: .primaryAction) { Button("選び直す") { selection = nil } }
                }
            }
        }
        .task {
            code = page.tools?.seat?.code ?? hints.seat?.label ?? ""
            rejected = seating ? [] : (page.tools?.rejected ?? [])
            let records = store.records
            let seat = seating
            candidates = await Task.detached { page.relatedPages(in: records, seating: seat) }.value
            guard !Task.isCancelled else { return }
            if let first = store.page(linkedID) ?? candidates.first { choose(first) }
            ready = true
        }
        .background(Paper.page).tint(Paper.tint)
        .presentationDetents([.large])
    }

    private func choose(_ photo: CapturePage) {
        selection = photo
        if photo.id == linkedID {
            mark = page.tools?.seat?.mark
            suggested = false
        } else {
            mark = SeatNumber.read([code])?.location(in: photo)
            suggested = mark != nil
        }
    }

    private func preview(_ photo: CapturePage) -> some View {
        VStack(spacing: 12) {
            if seating {
                TextField("座席番号　例 E列 12番", text: $code)
                    .font(.seed(.title2, weight: .bold)).textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)
                    .onChange(of: code) { old, _ in
                        guard !old.isEmpty else { return }
                        mark = nil
                        suggested = false
                    }
            }
            LinkedPhoto(page: photo, mark: seating ? mark : nil, place: seating ? { point in
                mark = point
                suggested = false
            } : nil)
            .id(photo.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Paper.desk, ignoresSafeAreaEdges: [])
            if seating {
                ToolText(text: suggested ? "座席番号をもとに丸を付けました。位置が違う場合は正しい席をタップしてください。" :
                            "座席表を拡大し、自分の席をタップすると丸が付きます。")
            } else {
                ToolText(text: photo.id == linkedID ? "選んだ別紙" : "別紙の候補")
                Text(photo.text.split(whereSeparator: \.isNewline).first.map(String.init)
                     ?? store.record(photo.recordID)?.title ?? "写真").lineLimit(2)
                    .font(.seed(.headline, weight: .bold))
            }
            let unchanged = photo.id == linkedID && (!seating ||
                (page.tools?.seat?.mark == mark && page.tools?.seat?.code == code))
            let label = unchanged ? (seating ? "チケットへ戻る" : "案内へ戻る") :
                (seating ? "この座席表を使う" : "この別紙を使う")
            Button(label) {
                if !unchanged {
                    store.updateTools(page) { tools in
                        if seating {
                            tools.seat = SeatLink(code: code.trimmingCharacters(in: .whitespacesAndNewlines),
                                                  page: photo.id, mark: mark)
                        } else { tools.reference = photo.id }
                    }
                }
                dismiss()
            }.buttonStyle(PaperButton())
            .disabled(seating && !(1...32).contains(ArchiveText.compact(code).count))
            if !seating, linkedID != photo.id {
                Button("候補から外す") {
                    rejected.insert(photo.id)
                    store.updateTools(page) { $0.rejected = rejected }
                    selection = nil
                }.frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 12)
    }
}

private struct LinkedPhoto: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    let mark: CGPoint?
    var place: ((CGPoint) -> Void)?
    @State private var image: UIImage?
    @State private var zoomed = false
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                ZoomableImage(image: image, title: "選んだ写真", zoomed: $zoomed, mark: mark, place: place)
            } else if failed { Text("写真を開けません").foregroundStyle(Paper.chalk) }
            else { ProgressView().tint(Paper.chalk) }
        }
        .privacySensitive()
        .task(id: page.id) {
            image = await store.originalPhoto(for: page)
            failed = image == nil
        }
    }
}

struct ReturnRouteView: View {
    @EnvironmentObject private var store: ArchiveStore
    let record: CaptureRecord
    let page: CapturePage
    let select: (CapturePage) -> Void
    let add: () -> Void

    var body: some View {
        if let first = record.pages.first, let last = record.pages.last {
            let route = first.tools?.route
            let position = PhotoRoute(page: page.id).position(in: record.pages)
            if route?.arrived == true {
                Label("着きました！", systemImage: "checkmark.circle.fill")
                    .font(.seed(.title2, weight: .bold))
                Button("もう一度たどる", systemImage: "arrow.clockwise") {
                    move(to: last, first: first)
                }.buttonStyle(PaperButton(outlined: true))
            } else if let route, record.pages.count > 1, route.page == page.id {
                HStack {
                    ToolText(text: "目印　\(position + 1) / \(record.pages.count)")
                    Spacer()
                    if record.pages.count < 11 {
                        ForEach(record.pages.reversed()) { item in
                            Circle().fill(item.id == page.id ? Paper.ink : Paper.rule)
                                .frame(width: 8, height: 8)
                        }
                    }
                }
                Text(page.text.split(whereSeparator: \.isNewline).first.map(String.init)
                     ?? (page.id == first.id ? "最初に撮った場所" : "この目印まで進む"))
                    .font(.seed(.title3, weight: .bold)).lineLimit(3)
                HStack {
                    Button("前の目印") {
                        step(from: position, by: -1, first: first)
                    }.buttonStyle(PaperButton(outlined: true)).disabled(position == 0)
                    Button(page.id == first.id ? "着いた" : "次の目印") {
                        if page.id == first.id {
                            store.updateTools(first) { $0.route?.arrived = true }
                        } else { step(from: position, by: 1, first: first) }
                    }.buttonStyle(PaperButton())
                }
            } else {
                Label("帰り道をたどる", systemImage: "arrow.uturn.backward").font(.seed(.headline, weight: .bold))
                ToolText(text: "行きに目印を撮っておくと、帰りに最後の写真から順にたどれます。")
                if record.pages.count > 1 {
                    Button(route == nil ? "最後の目印からたどる" : "続きからたどる") {
                        move(to: record.pages.first(where: { $0.id == route?.page }) ?? last, first: first)
                    }.buttonStyle(PaperButton())
                }
            }
            HStack {
                Button("目印を追加", systemImage: "camera") {
                    store.updateTools(first) { $0.preferred = .route; $0.route = nil }
                    add()
                }.frame(minHeight: 44)
                if route != nil {
                    Spacer()
                    Button("道順をリセット") { store.updateTools(first) { $0.route = nil } }
                        .frame(minHeight: 44)
                }
            }.font(.seed(.subheadline))
        }
    }

    private func step(from position: Int, by change: Int, first: CapturePage) {
        let index = record.pages.count - 1 - (position + change)
        guard record.pages.indices.contains(index) else { return }
        move(to: record.pages[index], first: first)
    }

    private func move(to next: CapturePage, first: CapturePage) {
        store.updateTools(first) { $0.route = PhotoRoute(page: next.id) }
        select(next)
    }
}
