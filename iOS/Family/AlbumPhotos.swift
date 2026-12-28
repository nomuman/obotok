import SwiftUI
import CloudKit
import UIKit

struct AlbumPhotos: View {
    let store: AlbumStore
    let group: FamilyGroup
    let importPhoto: FamilyImport?
    @Environment(\.scenePhase) private var phase
    @State private var picking = false
    @State private var posts = [FamilyPost]()
    @Namespace private var photoTransition
    @State private var selected: FamilyPost?
    @State private var failure: String?
    @State private var loading = true
    @State private var revision = UUID()

    @State private var query = ""
    @State private var readings = [CKRecord.ID: String]()
    @State private var failedReads = Set<CKRecord.ID>()
    @State private var retry = UUID()
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filtered: [FamilyPost] {
        term.isEmpty ? posts : posts.filter { readings[$0.id]?.localizedStandardContains(term) == true }
    }

    var body: some View {
        ScrollView {
            if !term.isEmpty && !posts.isEmpty {
                if readings.count + failedReads.count < posts.count {
                    ProgressView("このiPhoneで文字を読み取り中　\(readings.count + failedReads.count) / \(posts.count)")
                } else if readings.isEmpty {
                    Text("写真の文字を読み取れませんでした")
                } else if filtered.isEmpty {
                    Text(failedReads.isEmpty ? "見つかりませんでした" : "読み取れた範囲では見つかりませんでした")
                }
                if !failedReads.isEmpty {
                    Button("\(failedReads.count)枚をもう一度読み取る") { failedReads.removeAll(); retry = UUID() }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 18) {
                ForEach(filtered) { post in
                    Button { selected = post } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Rectangle().fill(.quaternary)
                                .aspectRatio(1, contentMode: .fit)
                                .overlay {
                                    if let image = UIImage(data: post.thumbnail) {
                                        Image(uiImage: image).resizable().scaledToFill()
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .matchedTransitionSource(id: post.id, in: photoTransition)
                            Text(post.date, format: .dateTime.month().day().hour().minute())
                                .font(.seed(.caption))
                            Text(post.mine ? "自分" : "メンバー")
                                .font(.seed(.caption)).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding()
        }
        .searchable(text: $query, prompt: "写真の文字を探す")
        .task(id: term.isEmpty || loading ? nil : retry) {
            guard !term.isEmpty, !loading else { return }
            for post in posts where readings[post.id] == nil && !failedReads.contains(post.id) {
                guard !Task.isCancelled else { return }
                do {
                    let data = try await store.read(post, in: group)
                    try Task.checkCancellation()
                    let text = try await PageReader.albumText(data)
                    guard !Task.isCancelled else { return }
                    readings[post.id] = text
                } catch {
                    guard !Task.isCancelled else { return }
                    failedReads.insert(post.id)
                }
            }
        }
        .overlay {
            if let failure {
                VStack {
                    Text(failure)
                    Button("再読み込み") { Task { await reload() } }
                }.padding()
            } else if loading && posts.isEmpty {
                ProgressView()
            } else if posts.isEmpty {
                Text(group.canSend ? "「写真を追加」で共有する写真を選べます。" : "このアルバムにはまだ写真がありません。").foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if group.canSend {
                Button("写真を追加", systemImage: "plus") { picking = true }
                    .buttonStyle(PaperButton()).padding().background(Paper.page)
                    .disabled(loading || failure != nil)
            }
        }
        .sheet(isPresented: $picking, onDismiss: { Task { await reload() } }) {
            AlbumPicker(group: group, existing: Set(posts.map { $0.id.recordName })).privacyCover()
        }
        .navigationTitle(group.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .refreshable { await reload() }
        .onChange(of: phase) { _, current in
            if current == .active { Task { await reload() } }
        }
        .sheet(item: $selected) { post in
            FamilyPreview(date: post.date, canDelete: group.owned || (post.mine && group.canSend),
                          readPhoto: { try await store.read(post, in: group) },
                          deletePhoto: { try await store.withdraw(post, in: group) },
                          explain: AlbumIssue.explain, importPhoto: importPhoto) {
                posts.removeAll { $0.id == post.id }
                readings[post.id] = nil
                failedReads.remove(post.id)
                retry = UUID()
            }
            .privacyCover()
            .navigationTransition(.zoom(sourceID: post.id, in: photoTransition))
        }
    }

    private func reload() async {
        let request = UUID()
        revision = request
        loading = true
        failure = nil
        defer { if request == revision { loading = false } }
        do {
            let photos = try await store.posts(in: group)
            guard request == revision, !Task.isCancelled else { return }
            let ids = Set(photos.map(\.id))
            readings = readings.filter { ids.contains($0.key) }
            failedReads.removeAll()
            posts = photos
            retry = UUID()
            if let shown = selected, !photos.contains(where: { $0.id == shown.id }) { selected = nil }
        } catch {
            guard request == revision, !Task.isCancelled else { return }
            readings.removeAll()
            failedReads.removeAll()
            posts = []
            selected = nil
            failure = AlbumIssue.explain(error)
        }
    }
}

struct FamilyPreview: View {
    let date: Date
    let canDelete: Bool
    let readPhoto: @MainActor () async throws -> Data
    let deletePhoto: @MainActor () async throws -> Void
    let explain: (Error) -> String
    let importPhoto: FamilyImport?
    let withdrawn: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var bytes: Data?
    @State private var image: UIImage?
    @State private var failure: String?
    @State private var exporting = false
    @State private var confirming = false
    @State private var busy = false
    @State private var imported = false
    @State private var zoomed = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let image {
                    ZoomableImage(image: image, title: "共有された写真", zoomed: $zoomed)
                        .privacySensitive()
                    if let importPhoto, let bytes {
                        Button(imported ? "Obotokに保存しました" : "自分のObotokに保存") {
                            perform(failureMessage: HouseError.save.localizedDescription) {
                                _ = try await importPhoto(bytes)
                                imported = true
                            }
                        }
                        .disabled(busy || imported)
                        .buttonStyle(.borderedProminent)
                    }
                } else if failure == nil {
                    ProgressView()
                }
                if let failure {
                    Text(failure).foregroundStyle(.red)
                    if image == nil { Button("再読み込み") { Task { await read() } } }
                }
            }
            .font(.seed(.body))
            .padding(.vertical)
            .navigationTitle(date.formatted(date: .abbreviated, time: .shortened))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }.disabled(busy)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("写真を送る", systemImage: "square.and.arrow.up") { exporting = true }
                        .disabled(image == nil || busy)
                    if canDelete {
                        Button("共有した写真を削除", systemImage: "trash", role: .destructive) { confirming = true }
                            .disabled(busy)
                    }
                }
            }
            .sheet(isPresented: $exporting) {
                if let image { FamilyExport(photo: image) }
            }
            .alert("共有した写真を削除しますか？", isPresented: $confirming) {
                Button("共有した写真を削除", role: .destructive) {
                    perform {
                        try await deletePhoto()
                        withdrawn()
                        dismiss()
                    }
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("共有しているこの写真は全員の画面から消えます。各自のObotokに保存した写真は残ります。")
            }
        }
        .interactiveDismissDisabled(busy || zoomed)
        .swipeBack(enabled: !busy && !zoomed && !confirming && !exporting) { dismiss() }
        .task { await read() }
    }

    private func read() async {
        failure = nil
        do {
            let data = try await readPhoto()
            guard let photo = UIImage(data: data) else { throw AlbumIssue.image }
            bytes = data
            image = photo
        } catch AlbumIssue.image { failure = AlbumIssue.image.localizedDescription }
        catch { failure = explain(error) }
    }

    private func perform(failureMessage: String? = nil, _ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        failure = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch { failure = failureMessage ?? explain(error) }
        }
    }
}
