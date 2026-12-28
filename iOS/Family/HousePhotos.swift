import SwiftUI
import UIKit

struct HouseSendButton: View {
    let selection: FamilySelection
    let compact: Bool
    var onStart: () -> Void = {}
    @ObservedObject private var home = HouseStore.shared
    @State private var sent = false
    @State private var confirm = false
    @State private var failure: HouseError?

    var body: some View {
        Group {
            if compact {
                action.font(.seed(.callout, weight: .bold))
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .foregroundStyle(Paper.print).background(Paper.sun, in: Capsule())
            } else { action.buttonStyle(PaperButton()) }
        }
        .disabled(sent || home.busy || home.sending)
        .alert("この写真を家族全員と共有しますか？", isPresented: $confirm) {
            Button("家族の写真に追加") {
                onStart()
                Task {
                    do {
                        try await home.add(selection)
                        sent = true
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } catch { failure = error as? HouseError ?? .network }
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("写真を縮小し、暗号化してCloudflareに保存します。写真に写った名前や住所は、あとから参加する人を含め家族全員に見えます。")
        }
        .alert(failure == .network ? "写真を追加できたか確認できません" : "写真を追加できませんでした",
               isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("閉じる") {}
        } message: {
            Text(failure == .network
                 ? "接続を確認してから「家族の写真」を更新し、この写真があるか確かめてください。"
                 : failure?.localizedDescription ?? "")
        }
    }

    private var action: some View {
        Button { confirm = true } label: {
            Label(sent ? "家族の写真に追加済み" : "家族の写真に追加", systemImage: sent ? "checkmark" : "person.2.fill")
        }
    }
}

struct HousePhotos: View {
    let importPhoto: FamilyImport
    @ObservedObject private var home = HouseStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var items = [HousePhoto]()
    @State private var selected: HousePhoto?
    @State private var picking = false
    @State private var loading = false
    @State private var failure: String?
    @State private var used = 0
    @State private var count = 0
    @State private var query = ""
    @State private var readings = [String: String]()
    @State private var failed = Set<String>()
    @State private var version = UUID()
    @State private var copyPrompt = false
    @State private var checked = 0
    @State private var copied = Set<String>()
    @State private var copying = false
    @State private var stop = false
    @State private var saveResult: String?

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var results: [HousePhoto] {
        term.isEmpty ? items : items.filter { readings[$0.id]?.localizedStandardContains(term) == true }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("\(count)枚").bold()
                    Spacer()
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(used), countStyle: .decimal)) / 2 GB")
                }.font(.seed(.footnote)).foregroundStyle(Paper.soft)
                ProgressView(value: min(1, Double(used) / 2_000_000_000))
                if !home.untrusted.isEmpty {
                    Text(HouseError.key.localizedDescription)
                } else if !home.canPost {
                    Text(home.state?.rotate == true ? HouseError.rotation.localizedDescription : "今は写真を追加できません。閲覧と保存はできます。")
                }
                if !term.isEmpty && !items.isEmpty && failure == nil {
                    Text(items.count < count
                         ? "全\(count)枚のうち、読み込んだ\(items.count)枚を検索しています。残りは「続きを読み込む」で検索できます。"
                         : "全\(items.count)枚をこのiPhoneで検索")
                        .font(.seed(.footnote)).foregroundStyle(Paper.soft)
                    if readings.count + failed.count < items.count {
                        ProgressView("文字を読み取り中　\(readings.count + failed.count) / \(items.count)")
                    } else if readings.isEmpty {
                        Text("写真の文字を読み取れませんでした")
                    } else if results.isEmpty {
                        Text(failed.isEmpty ? "読み込んだ写真には見つかりませんでした。" : "読み取れた範囲では見つかりませんでした。")
                    }
                    if !failed.isEmpty {
                        Button("\(failed.count)枚をもう一度読み取る") { failed.removeAll(); version = UUID() }
                    }
                }
                if let failure {
                    Text(failure).foregroundStyle(Paper.danger)
                    Button("再読み込み") { Task { await load() } }
                } else if let saveResult {
                    Text(saveResult).foregroundStyle(Paper.tint)
                }
                if items.isEmpty && failure == nil && !loading {
                    ContentUnavailableView("写真はまだありません", systemImage: "photo.stack",
                        description: Text(home.canPost ? "「写真を追加」で家族と共有する写真を選べます。" : "家族が写真を追加すると、ここに表示されます。"))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 134), spacing: 12)], spacing: 18) {
                    ForEach(results) { item in
                        Button { selected = item } label: {
                            HouseTile(item: item, revision: version)
                        }.buttonStyle(PressStyle())
                    }
                }
                if loading { ProgressView().frame(maxWidth: .infinity) }
                if !loading && items.count < count {
                    Button("続きを読み込む") { Task { await load(more: true) } }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }.padding()
        }
        .searchable(text: $query, prompt: "写真の文字を探す")
        .background(Paper.page)
        .navigationTitle("家族の写真")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("まとめて保存", systemImage: "square.and.arrow.down") { copyPrompt = true }
                .disabled(items.isEmpty || copying)
        }
        .task { await load() }
        .task(id: term.isEmpty || loading || copying ? nil : version) { await readText() }
        .refreshable { await load() }
        .onChange(of: home.state?.owner) { _, value in
            if value == nil { selected = nil; dismiss() }
        }
        .onChange(of: phase) { _, value in
            if value == .active && !copying && !picking && selected == nil { Task { await load() } }
        }
        .safeAreaInset(edge: .bottom) { controls }
        .sheet(isPresented: $picking, onDismiss: { Task { await load() } }) {
            AlbumPicker(group: nil, existing: Set(items.map(\.id))).privacyCover()
        }
        .sheet(item: $selected) { item in
            FamilyPreview(date: item.date, canDelete: home.owner || home.member == item.author,
                          readPhoto: { try await home.photo(item) },
                          deletePhoto: { try await home.erase(item) },
                          explain: HouseError.explain, importPhoto: importPhoto) {
                Task { await load() }
            }.privacyCover()
        }
        .alert("家族の写真をすべて自分のObotokに保存しますか？", isPresented: $copyPrompt) {
            Button("すべて自分のObotokに保存") { Task { await saveAll() } }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("検索結果にない写真も、まだ読み込んでいない写真も対象です。写真1枚につき新しい記録を1件作ります。保存済みの写真と重複することがあります。通信量とiPhoneの空き容量を確認してください。")
        }
        .interactiveDismissDisabled(copying)
        .navigationBarBackButtonHidden(copying)
        .privacySensitive()
    }

    @ViewBuilder private var controls: some View {
        if copying {
            HStack {
                ProgressView("保存中　\(checked) / \(count)")
                Spacer()
                Button("中止") { stop = true }
            }.padding().background(Paper.sheet)
        } else if home.canPost {
            Button("写真を追加", systemImage: "plus") { picking = true }
                .buttonStyle(PaperButton()).padding().background(Paper.page)
                .disabled(loading || home.busy || home.sending)
        }
    }

    private func load(more: Bool = false) async {
        guard !loading, !copying else { return }
        loading = true
        failure = nil
        saveResult = nil
        defer { loading = false }
        do {
            let page = try await home.page(before: more ? items.last?.seq : nil)
            if more {
                let shown = Set(items.map(\.id))
                items += page.items.filter { !shown.contains($0.id) }
            } else {
                items = page.items
                readings.removeAll()
                failed.removeAll()
            }
            count = page.count
            used = page.used
            version = UUID()
        } catch {
            guard !Task.isCancelled else { return }
            failure = HouseError.explain(error)
            if !more { items = []; readings.removeAll(); selected = nil }
        }
    }

    private func readText() async {
        guard !term.isEmpty, !loading, !copying else { return }
        for photo in items where readings[photo.id] == nil && !failed.contains(photo.id) {
            do {
                try Task.checkCancellation()
                let bytes = try await home.photo(photo)
                try Task.checkCancellation()
                let text = try await PageReader.albumText(bytes)
                try Task.checkCancellation()
                readings[photo.id] = text
            } catch {
                guard !Task.isCancelled else { return }
                failed.insert(photo.id)
                if error as? HouseError == .busy || error as? HouseError == .capacity {
                    failure = HouseError.explain(error)
                    return
                }
            }
        }
    }

    private func saveAll() async {
        guard !copying else { return }
        let previous = copied.count
        checked = 0
        stop = false
        copying = true
        failure = nil
        saveResult = nil
        defer { copying = false }
        do {
            var cursor: Int?
            repeat {
                let batch = try await home.page(before: cursor)
                count = batch.count
                for item in batch.items {
                    guard !stop else { throw HouseError.cancelled }
                    try Task.checkCancellation()
                    if copied.contains(item.id) { checked += 1; continue }
                    let bytes = try await home.photo(item)
                    guard !stop else { throw HouseError.cancelled }
                    do { _ = try await importPhoto(bytes) }
                    catch { throw HouseError.save }
                    copied.insert(item.id)
                    checked += 1
                    try await Task.sleep(for: .milliseconds(260))
                }
                cursor = batch.items.last?.seq
                if batch.items.count < 80 { break }
            } while cursor != nil
            let saved = copied.count - previous
            saveResult = saved > 0 ? "\(saved)枚を自分のObotokに保存しました。" : "新しく保存する写真はありません。"
        } catch {
            let saved = copied.count - previous
            let progress = saved > 0 ? "\(saved)枚を自分のObotokに保存しました。" : ""
            if error as? HouseError == .cancelled {
                saveResult = progress + "保存を中止しました。"
            } else {
                failure = progress + HouseError.explain(error)
            }
        }
    }
}

private struct HouseTile: View {
    let item: HousePhoto
    let revision: UUID
    @State private var thumb: UIImage?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Rectangle().fill(.quaternary)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let thumb { Image(uiImage: thumb).resizable().scaledToFill() }
                    else if failed { Image(systemName: "photo.badge.exclamationmark") }
                    else { ProgressView() }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(item.date, format: .dateTime.year().month().day().hour().minute())
                .font(.seed(.caption))
            Text(item.author == HouseStore.shared.member ? "自分" : String(item.author.prefix(8)).uppercased())
                .font(.seed(.caption)).foregroundStyle(Paper.soft)
        }
        .task(id: revision) {
            guard thumb == nil else { return }
            failed = false
            do {
                let bytes = try await HouseStore.shared.photo(item, small: true)
                try Task.checkCancellation()
                thumb = UIImage(data: bytes)
                failed = thumb == nil
            } catch { failed = !Task.isCancelled }
        }
    }
}
