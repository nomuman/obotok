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
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var selected = [(page: CapturePage, item: FamilySelection)]()
    @State private var progress: String?
    @State private var message: String?
    @State private var sent = Set<UUID>()
    @State private var query = ""
    @State private var confirmingSelection = false
    @State private var inspecting: CapturePage?

    private var compactFooter: Bool { typeSize >= .xxLarge || verticalSize == .compact }

    private var visibility: String {
        group == nil
            ? "写真を縮小し、暗号化してCloudflareに保存します。写真に写った名前や住所は、あとから参加する人を含め家族全員に見えます。"
            : "写真に写った名前や住所は、あとから参加する人を含め全員に見えます。"
    }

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
        let matches = pages
        let hidden = query.isEmpty || selected.isEmpty ? Set<UUID>() :
            Set(selected.map(\.page.id)).subtracting(matches.lazy.map { $0.0.id })
        let columns = typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 102), spacing: 8)]
        let layout = typeSize.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 12)) :
            AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(matches, id: \.0.id) { page, item in
                        let index = selected.firstIndex(where: { $0.page.id == item.id })
                        let key = group != nil ? page.id.uuidString : home.identifier(page.id)
                        let shared = existing.contains(key ?? "") || sent.contains(page.id)
                        Button {
                            if let index { selected.remove(at: index) } else { selected.append((page, item)) }
                        } label: {
                            layout {
                                PageThumbnail(page: page)
                                    .aspectRatio(1, contentMode: .fit)
                                    .frame(width: typeSize.isAccessibilitySize ? 112 : nil)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(alignment: .topTrailing) {
                                        Image(systemName: shared ? "checkmark.seal.fill" :
                                              index == nil ? "circle" : "checkmark.circle.fill")
                                            .font(.title2).foregroundStyle(Paper.badge, .white)
                                            .background(.white, in: Circle()).padding(5)
                                    }
                                    .opacity(shared ? 0.5 : 1)
                                Text(shared ? "追加済み" : "\(item.number)/\(item.count)　\(item.title)")
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1).font(.seed(.caption))
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(shared)
                        .accessibilityLabel("\(item.title)、\(item.count)枚中\(item.number)枚目")
                        .accessibilityValue(shared ? "追加済み" : index == nil ? "未選択" : "選択済み")
                    }
                }.padding()
                if matches.isEmpty {
                    Text(archive.records.isEmpty ? "「撮ったもの」に写真を保存すると、ここで選べます。" : "一致する写真がありません。呼び名や型番の一部でも探せます。")
                        .padding(.horizontal)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .searchable(text: $query, prompt: "自分のObotokから探す")
            .background(Paper.page)
            .navigationTitle(group?.name ?? "家族の写真").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("閉じる") { dismiss() } }
            .safeAreaInset(edge: .bottom) { footer(hidden: hidden.count) }
            .sheet(isPresented: $confirmingSelection) { review(hidden: hidden) }
            .alert("追加できなかった写真があります", isPresented: Binding(
                get: { message != nil }, set: { if !$0 { message = nil } }
            )) {
                Button("閉じる", role: .cancel) {}
            } message: { Text(message ?? "") }
            .disabled(progress != nil)
        }.interactiveDismissDisabled(progress != nil)
    }

    @ViewBuilder private func footer(hidden: Int) -> some View {
        if !compactFooter || !selected.isEmpty || progress != nil {
            let needsReview = compactFooter || hidden > 0
            VStack(spacing: 8) {
                if !compactFooter {
                    if hidden > 0 {
                        Text("検索結果にない\(hidden)枚も選択中です。")
                            .font(.seed(.subheadline, weight: .bold))
                    } else {
                        Text(visibility).font(.seed(.footnote)).foregroundStyle(Paper.soft)
                    }
                }
                let action = needsReview ? "\(selected.count)枚を確認" : "\(selected.count)枚を追加"
                Button(progress ?? (selected.isEmpty ? "写真を追加" : action)) {
                    if needsReview { confirmingSelection = true } else { send() }
                }
                .buttonStyle(PaperButton()).disabled(selected.isEmpty)
                .accessibilityHint(hidden > 0 ? "検索結果にない\(hidden)枚を含みます" : "")
            }.padding(compactFooter ? 8 : 16).background(Paper.sheet)
        }
    }

    private func review(hidden: Set<UUID>) -> some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    Text("「\(group?.name ?? "家族の写真")」に追加する\(selected.count)枚")
                        .font(.seed(.headline, weight: .bold))
                    if !hidden.isEmpty {
                        Text("検索結果にない\(hidden.count)枚も含まれます。選び直すには「キャンセル」を押し、検索語を消してください。")
                    }
                    ForEach(selected, id: \.page.id) { page, item in
                        Divider()
                        if hidden.contains(page.id) {
                            Text("検索結果の外").font(.seed(.subheadline, weight: .bold))
                        }
                        Button { inspecting = page } label: {
                            PageThumbnail(page: page, mode: .fit)
                                .aspectRatio(1, contentMode: .fit)
                                .frame(maxWidth: 230)
                                .expandBadge()
                                .privacySensitive()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("選んだ写真を拡大")
                        .accessibilityValue("\(item.title)、\(item.count)枚中\(item.number)枚目")
                        Text(item.count == 1 ? item.title : "\(item.title)　\(item.count)枚中\(item.number)枚目")
                    }
                    Text(visibility).font(.seed(.callout))
                    Button("\(selected.count)枚を追加") {
                        confirmingSelection = false
                        send()
                    }.buttonStyle(PaperButton())
                }.padding()
            }
            .background(Paper.page)
            .navigationTitle("選んだ写真").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { confirmingSelection = false }
                }
            }
        }
        .fullScreenCover(item: $inspecting, onDismiss: PictureInspector.didClose) { page in
            PictureInspector(title: "選んだ写真", preview: archive.cachedThumbnail(for: page)) {
                await archive.originalPhoto(for: page)
            }
            .privacyCover()
        }
    }

    private func send() {
        guard progress == nil, !selected.isEmpty else { return }
        let batch = selected.map(\.item)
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
                    selected.removeAll { $0.page.id == item.id }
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
