import SwiftUI
import CloudKit

struct QuickAlbums: View {
    let selection: FamilySelection
    @State private var message: String?
    @ObservedObject private var store = AlbumStore.shared
    @ObservedObject private var home = HouseStore.shared
    @State private var posted = Set<CKRecordZone.ID>()

    var body: some View {
        if let message {
            Text(message).font(.seed(.footnote)).padding(8)
        } else if store.sending {
            ProgressView("アルバムに追加中").tint(.white).padding(8)
        } else if !store.favorites.isEmpty || home.canPost {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    if home.canPost { HouseSendButton(selection: selection, compact: true) }
                    ForEach(store.favorites) { album in
                        let done = posted.contains(album.id)
                        Button {
                            Task {
                                do {
                                    try await store.add(selection, to: album)
                                    posted.insert(album.id)
                                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                                } catch {
                                    message = AlbumIssue.explain(error)
                                    await store.refresh()
                                }
                            }
                        } label: {
                            Label(done ? "\(store.destinationName(album))に追加済み" : "\(store.destinationName(album))に追加",
                                  systemImage: done ? "checkmark" : "plus")
                                .font(.seed(.callout, weight: .bold))
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .foregroundStyle(Paper.print)
                                .background(Paper.sun, in: Capsule())
                        }.disabled(done || store.sending)
                    }
                }.padding(.horizontal, 6)
            }
            .padding(.top, 6)
        }
    }
}

struct AlbumPicker: View {
    let group: FamilyGroup?
    let existing: Set<String>
    @ObservedObject private var home = HouseStore.shared
    @EnvironmentObject private var archive: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected = [FamilySelection]()
    @State private var progress: String?
    @State private var message: String?
    @State private var sent = Set<UUID>()
    @State private var query = ""

    private var pages: [(CapturePage, FamilySelection)] {
        archive.records.flatMap { record in
            record.pages.compactMap { page in
                guard let selection = FamilySelection(record: record, page: page),
                      query.isEmpty || record.title.localizedStandardContains(query) ||
                        page.text.localizedStandardContains(query) else { return nil }
                return (page, selection)
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 8)], spacing: 12) {
                    ForEach(pages, id: \.0.id) { page, item in
                        let index = selected.firstIndex(where: { $0.id == item.id })
                        let key = group != nil ? page.id.uuidString : home.identifier(page.id)
                        let shared = existing.contains(key ?? "") || sent.contains(page.id)
                        Button {
                            if let index { selected.remove(at: index) } else { selected.append(item) }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                PageThumbnail(page: page)
                                    .aspectRatio(1, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(alignment: .topTrailing) {
                                        Image(systemName: shared ? "checkmark.seal.fill" :
                                              index == nil ? "circle" : "checkmark.circle.fill")
                                            .font(.title2).foregroundStyle(Paper.badge, .white)
                                            .background(.white, in: Circle()).padding(5)
                                    }
                                    .opacity(shared ? 0.5 : 1)
                                Text(shared ? "追加済み" : "\(item.number)/\(item.count)　\(item.title)")
                                    .lineLimit(1).font(.seed(.caption))
                            }
                        }
                        .buttonStyle(.plain).disabled(shared)
                        .accessibilityLabel("\(item.title)の\(item.number)枚目")
                        .accessibilityValue(shared ? "追加済み" : index == nil ? "未選択" : "選択済み")
                    }
                }.padding()
                if pages.isEmpty {
                    Text(archive.records.isEmpty ? "Obotokにまだ写真がありません" : "検索した言葉が見つかりませんでした")
                        .foregroundStyle(.secondary)
                }
            }
            .searchable(text: $query, prompt: "自分のObotokから探す")
            .background(Paper.page)
            .navigationTitle(group?.name ?? "家族の写真").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("閉じる") { dismiss() } }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let message { Text(message).foregroundStyle(Paper.danger) }
                    Text(group == nil
                         ? "選んだ写真を縮小し、暗号化してCloudflareに保存します。写真に写った名前や住所は、あとから参加する人を含め家族全員に見えます。"
                         : "写真に写った名前や住所は、あとから参加する人を含め全員に見えます。")
                        .font(.seed(.footnote)).foregroundStyle(Paper.soft)
                    Button(progress ?? "\(selected.count)枚を追加", action: send)
                        .buttonStyle(PaperButton()).disabled(selected.isEmpty)
                }.padding().background(Paper.sheet)
            }
            .disabled(progress != nil)
        }.interactiveDismissDisabled(progress != nil)
    }

    private func send() {
        guard progress == nil, !selected.isEmpty else { return }
        let batch = selected
        progress = "準備中"
        message = nil
        Task {
            defer { progress = nil }
            for (i, item) in batch.enumerated() {
                progress = "追加中　\(i + 1) / \(batch.count)"
                do {
                    if let group {
                        try await AlbumStore.shared.add(item, to: group)
                    } else {
                        try await home.add(item)
                    }
                    sent.insert(item.id)
                    selected.removeAll { $0.id == item.id }
                } catch {
                    let detail = group == nil ? HouseError.explain(error) : AlbumIssue.explain(error)
                    message = i == 0 ? detail : "\(batch.count)枚のうち\(i)枚を追加しました。\(detail)"
                    return
                }
            }
            dismiss()
        }
    }
}
