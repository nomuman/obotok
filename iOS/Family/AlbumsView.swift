import CloudKit
import SwiftUI

struct AlbumsView: View {
    let importPhoto: FamilyImport
    let open: (Destination) -> Void
    @ObservedObject private var store = AlbumStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var managing: FamilyGroup?
    @State private var renaming: FamilyGroup?
    @State private var retired: FamilyGroup?
    @State private var title = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        List {
            if let invite = store.invitation {
                Section {
                    Text((invite.share[CKShare.SystemFieldKey.title] as? String) ?? "共有アルバム")
                        .font(.seed(.title3, weight: .bold))
                    Button("参加する") { perform { try await store.join(invite) } }
                    Button("見送る") { store.decline() }
                } header: {
                    Text(invite.ownerIdentity.nameComponents?.givenName.map { "\($0)さんからの招待" } ?? "アルバムへの招待")
                } footer: {
                    Text("参加するとiCloudの名前が相手に伝わることがあります。手元の写真は送られません。")
                }
            }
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
                                Button("共有終了分を削除", systemImage: "trash", role: .destructive) { retired = group }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                        }.buttonStyle(.borderless).accessibilityLabel("\(group.name)の設定")
                    }
                }
            } header: {
                Text("共有アルバム")
            } footer: {
                Text("名前は日付から自動で付き、あとで変更できます。選んだ写真だけを作成者のiCloudに保存します。あとから参加した人も閲覧・保存できます。")
            }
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
                Text("1枚だけ共有")
            } footer: {
                Text("送るときは写真を開いて「共有」を選びます。コードは作成から24時間有効です。")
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
        .refreshable { await store.refresh() }
        .task { await store.refresh() }
        .onChange(of: phase) { _, phase in
            if phase == .active && managing == nil && !busy { Task { await store.refresh() } }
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
        } message: { _ in Text("参加者全員に表示されます。40文字まで入力できます。") }
        .alert("共有終了分を削除しますか？", isPresented: presented($retired), presenting: retired) { group in
            Button("削除", role: .destructive) { perform { try await store.eraseRetiredGroup(group) } }
            Button("キャンセル", role: .cancel) {}
        } message: { group in Text("\(group.name)の写真をiCloudから削除します。各自が保存したコピーは残ります。") }
        .alert("共有を確認してください", isPresented: presented($message)) {
            Button("閉じる") {}
        } message: { Text(message ?? "") }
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
