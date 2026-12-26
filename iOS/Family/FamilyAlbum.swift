import SwiftUI
import UIKit

struct FamilyAlbum: View {
    let store: FamilyStore
    let group: FamilyGroup
    let importPhoto: FamilyImport?
    @Environment(\.scenePhase) private var phase
    @State private var posts = [FamilyPost]()
    @State private var selected: FamilyPost?
    @State private var failure: String?
    @State private var loading = true
    @State private var revision = UUID()

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 18) {
                ForEach(posts) { post in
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
                            Text(post.date, format: .dateTime.month().day().hour().minute())
                                .font(.seed(.caption))
                            Text(post.mine ? "自分" : "家族")
                                .font(.seed(.caption)).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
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
                Text("共有した写真がここに並びます。").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(group.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .refreshable { await reload() }
        .onChange(of: phase) { _, current in
            if current == .active { Task { await reload() } }
        }
        .sheet(item: $selected) { post in
            FamilyPreview(store: store, group: group, post: post, importPhoto: importPhoto) {
                posts.removeAll { $0.id == post.id }
            }
            .privacyCover()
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
            posts = photos
            if let shown = selected, !photos.contains(where: { $0.id == shown.id }) { selected = nil }
        } catch {
            guard request == revision, !Task.isCancelled else { return }
            posts = []
            selected = nil
            failure = FamilyIssue.explain(error)
        }
    }
}

private struct FamilyPreview: View {
    let store: FamilyStore
    let group: FamilyGroup
    let post: FamilyPost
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
    @State private var zoom: CGFloat = 1
    @GestureState private var magnification: CGFloat = 1

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let image {
                    GeometryReader { geometry in
                        let scale = min(5, max(1, zoom * magnification))
                        ScrollView([.horizontal, .vertical]) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geometry.size.width * scale, height: geometry.size.height * scale)
                                .onTapGesture(count: 2) { zoom = zoom > 1 ? 1 : 2.5 }
                                .accessibilityLabel("共有された写真")
                        }
                        .simultaneousGesture(
                            MagnifyGesture()
                                .updating($magnification) { value, state, _ in state = value.magnification }
                                .onEnded { zoom = min(5, max(1, zoom * $0.magnification)) }
                        )
                    }
                    if let importPhoto, let bytes {
                        Button(imported ? "手元に保存しました" : "自分のObotokに保存") {
                            perform {
                                try await importPhoto(bytes)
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
            .navigationTitle(post.date.formatted(date: .abbreviated, time: .shortened))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }.disabled(busy)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("写真を送る", systemImage: "square.and.arrow.up") { exporting = true }
                        .disabled(image == nil || busy)
                    if group.owned || (post.mine && group.canSend) {
                        Button("共有分を削除", systemImage: "trash", role: .destructive) { confirming = true }
                            .disabled(busy)
                    }
                }
            }
            .sheet(isPresented: $exporting) {
                if let image { FamilyExport(photo: image) }
            }
            .alert("共有分を削除しますか？", isPresented: $confirming) {
                Button("削除", role: .destructive) {
                    perform {
                        try await store.withdraw(post, in: group)
                        withdrawn()
                        dismiss()
                    }
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("家族の一覧から消えます。すでに各自が保存したコピーは残ります。")
            }
        }
        .interactiveDismissDisabled(busy)
        .task { await read() }
    }

    private func read() async {
        failure = nil
        do {
            let data = try await store.read(post, in: group)
            guard let photo = UIImage(data: data) else { throw FamilyIssue.image }
            bytes = data
            image = photo
        } catch { failure = FamilyIssue.explain(error) }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        failure = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch { failure = FamilyIssue.explain(error) }
        }
    }
}
