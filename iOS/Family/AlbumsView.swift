import CloudKit
import SwiftUI

struct AlbumsView: View {
    let importPhoto: FamilyImport
    let open: (Destination) -> Void
    @ObservedObject private var store = AlbumStore.shared
    @ObservedObject private var home = HouseStore.shared
    @State private var showICloud = AlbumStore.shared.enabled
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var managing: FamilyGroup?
    @State private var renaming: FamilyGroup?
    @State private var retired: FamilyGroup?
    @State private var title = ""
    @State private var busy = false
    @State private var message: String?

    private var familyAction: String {
        if home.canPost { return "家族の写真を見る・追加する" }
        if home.canExport { return "家族の写真を見る・保存する" }
        return home.member == nil ? "招待コード（OF1）で参加・グループ作成" : "メンバーや契約を確認する"
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    HouseView(importPhoto: importPhoto)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        PaperLabel(title: "家族プラン", icon: .pocketFamily, size: 38)
                            .font(.seed(.headline, weight: .bold))
                        Text(familyAction)
                            .font(.seed(.subheadline)).foregroundStyle(Paper.soft)
                    }.padding(.vertical, 3)
                }
            } footer: {
                Text("選んだ写真を家族で共有できます。1人が契約すると、6人まで合計2GBを使えます。")
            }
            if let invite = store.invitation {
                Section {
                    Text((invite.share[CKShare.SystemFieldKey.title] as? String) ?? "共有アルバム")
                        .font(.seed(.title3, weight: .bold))
                    Button("参加する") { perform { try await store.join(invite) } }
                    Button("見送る") { store.decline() }
                } header: {
                    Text(invite.ownerIdentity.nameComponents?.givenName.map { "\($0)さんからの招待" } ?? "アルバムへの招待")
                } footer: {
                    Text("iCloudの名前がほかの参加者に表示されることがあります。参加しても写真は送られません。")
                }
            }
            shortShare
            if !showICloud {
                Section {
                    Button("iCloudアルバムを開く", systemImage: "icloud") {
                        showICloud = true
                        Task { await store.refresh() }
                    }
                } footer: {
                    Text("家族プランを契約せずに、作成者のiCloudを使って共有できます。")
                }
            } else {
                iCloudAlbums
            }
        }
        .scrollContentBackground(.hidden)
        .background(Paper.page)
        .navigationTitle("共有")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("閉じる") { dismiss() } }
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .interactiveDismissDisabled(busy)
        .refreshable {
            await home.refresh()
            if showICloud { await store.refresh() }
        }
        .task { if showICloud { await store.refresh() } }
        .onChange(of: phase) { _, phase in
            if phase == .active && showICloud && managing == nil && !busy { Task { await store.refresh() } }
        }
        .sheet(item: $managing, onDismiss: { Task { await store.refresh() } }) { group in
            if let share = group.share, let container = try? store.container() {
                FamilyParticipants(share: share, container: container) { error in
                    if let error { message = AlbumIssue.explain(error) }
                    managing = nil
                }
            }
        }
        .alert("アルバムの名前", isPresented: presented($renaming), presenting: renaming) { group in
            TextField("名前", text: $title)
            Button("保存") {
                let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                perform { try await store.rename(group, to: name) }
            }.disabled(!AlbumName.valid(title))
            Button("キャンセル", role: .cancel) {}
        } message: { _ in Text("40文字以内で入力してください。参加者全員にこの名前が表示されます。") }
        .alert("共有を終了したアルバムを削除しますか？", isPresented: presented($retired), presenting: retired) { group in
            Button("アルバムを削除", role: .destructive) { perform { try await store.eraseRetiredGroup(group) } }
            Button("キャンセル", role: .cancel) {}
        } message: { group in Text("「\(group.name)」の写真をすべてiCloudから削除します。各自のObotokに保存した写真は残ります。") }
        .noticeAlert($message)
    }

    @ViewBuilder private var iCloudAlbums: some View {
        Section {
            Button {
                perform {
                    let created = try await store.createGroup()
                    managing = created
                }
            } label: {
                PaperLabel(title: "アルバムを作って招待", icon: .pocketInvite, size: 38)
            }
            .disabled(store.loading || store.failure != nil)
            if store.loading && store.albums.isEmpty {
                ProgressView("アルバムを確認中")
            } else if let failure = store.failure {
                Text(failure).font(.seed(.callout)).foregroundStyle(.secondary)
                Button { Task { await store.refresh() } } label: {
                    PaperLabel(title: "再読み込み", icon: .pocketRetry, size: 26)
                }
            }
            ForEach(store.albums) { group in
                HStack {
                    NavigationLink {
                        AlbumPhotos(store: store, group: group, importPhoto: importPhoto)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.name).font(.seed(.headline))
                            Text("\(group.status) ・\(group.id.zoneName.suffix(4))")
                                .font(.seed(.footnote)).foregroundStyle(.secondary)
                        }
                    }
                    Menu {
                        if group.share != nil {
                            Button(group.owned ? "招待・メンバー管理" : "共有の設定", systemImage: "person.2") {
                                managing = group
                            }
                            if group.owned {
                                Button("名前を変更", systemImage: "pencil") {
                                    title = group.name
                                    renaming = group
                                }
                            }
                        } else {
                            Button("アルバムを削除", systemImage: "trash", role: .destructive) { retired = group }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                    }.buttonStyle(.borderless).accessibilityLabel("\(group.name)の設定")
                }
            }
        } header: {
            Text("iCloudアルバム")
        } footer: {
            Text("選んだ写真だけを作成者のiCloudに保存します。あとから参加した人も写真を見たり保存したりできます。作成日が入ったアルバム名は変更できます。")
        }
    }

    @ViewBuilder private var shortShare: some View {
        Section {
            NavigationLink {
                FamilyReceiver(importPhoto: importPhoto, open: open)
            } label: {
                PaperLabel(title: "コードで写真を受け取る", icon: .pocketLetter, size: 36)
            }
            Button { open(.archive) } label: {
                PaperLabel(title: "撮ったものを見る", icon: .pocketTray, size: 36)
            }
        } header: {
            Text("写真1枚の共有コード（OB1）")
        } footer: {
            Text("コードは作成から24時間有効です。送るときは「撮ったもの」で写真を開き、「…」から共有します。")
        }
    }

    private func presented<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() } catch { message = AlbumIssue.explain(error) }
            await store.refresh()
        }
    }
}
