import CloudKit
import Combine
import SwiftUI
import UIKit

typealias FamilyImport = @MainActor (Data) async throws -> Void

struct FamilyShareButton: View {
    @ObservedObject var store: FamilyStore
    let id: UUID
    var onPresentationChange: ((Bool) -> Void)? = nil
    let load: @Sendable () throws -> Data
    @State private var choosing = false

    var body: some View {
        Button("この写真を共有", systemImage: "square.and.arrow.up") {
            onPresentationChange?(true)
            choosing = true
        }
        .sheet(isPresented: $choosing, onDismiss: { onPresentationChange?(false) }) {
            FamilyView(store: store, id: id, load: load)
                .labelStyle(.automatic)
                .foregroundStyle(.primary)
                .font(.seed(.body))
                .tint(Color("Ink"))
                .privacyCover()
        }
    }
}

struct FamilyView: View {
    @ObservedObject var store: FamilyStore
    private let importPhoto: FamilyImport?
    private let outgoing: UUID?
    private let load: (@Sendable () throws -> Data)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var groups = [FamilyGroup]()
    @State private var managing: FamilyGroup?
    @State private var selected: FamilyGroup?
    @State private var retired: FamilyGroup?
    @State private var busy = false
    @State private var loading = false
    @State private var failure: String?
    @State private var operationFailure: String?
    @State private var notice: String?
    @State private var export: UIImage?
    @State private var revision = UUID()

    init(store: FamilyStore, importPhoto: FamilyImport? = nil) {
        self.store = store
        self.importPhoto = importPhoto
        outgoing = nil
        load = nil
    }

    fileprivate init(store: FamilyStore, id: UUID, load: @escaping @Sendable () throws -> Data) {
        self.store = store
        importPhoto = nil
        outgoing = id
        self.load = load
    }

    var body: some View {
        NavigationStack {
            List {
                if outgoing == nil, let invitation = store.invitation {
                    inviteSection(invitation)
                }
                if let failure {
                    Section {
                        Text(failure)
                        Button("もう一度試す") { Task { await reload() } }
                    }
                } else if loading && groups.isEmpty {
                    ProgressView("家族を確認中")
                } else {
                    householdList
                }
                if let load {
                    Button("ほかのアプリで送る", systemImage: "square.and.arrow.up") {
                        perform {
                            let image = try await FamilyImage.prepare(load)
                            guard let photo = UIImage(data: image.data) else { throw FamilyIssue.image }
                            export = photo
                        }
                    }
                }
                if let operationFailure { Text(operationFailure).foregroundStyle(.red) }
                if let notice { Text(notice).accessibilityAddTraits(.isStaticText) }
            }
            .font(.seed(.body))
            .disabled(busy)
            .overlay { if busy { ProgressView() } }
            .navigationTitle(outgoing == nil ? "家族" : "写真を1枚送る")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }.disabled(busy)
                }
            }
            .refreshable { await reload() }
        }
        .id(store.version)
        .interactiveDismissDisabled(busy)
        .task(id: store.version) { await reload() }
        .onChange(of: phase) { _, active in
            if active == .active && managing == nil && !busy && !loading {
                Task { await reload() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged).receive(on: RunLoop.main)) { _ in
            groups = []
            managing = nil
            selected = nil
            retired = nil
            export = nil
            store.resetAccount()
        }
        .sheet(item: $managing, onDismiss: { Task { await reload() } }) { group in
            if let share = group.share, let container = try? store.container() {
                FamilyParticipants(share: share, container: container) { error in
                    if let error { operationFailure = FamilyIssue.explain(error) }
                    managing = nil
                }
            }
        }
        .sheet(isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } })) {
            if let export { FamilyExport(photo: export) }
        }
        .alert("この家族に1枚送りますか？", isPresented: hasSelection, presenting: selected) { group in
            Button("送る") { send(to: group) }
            Button("キャンセル", role: .cancel) {}
        } message: { group in
            Text("\(group.name)（\(group.status)）の全員が閲覧・保存できます。写真のコピーをiCloudに送ります。")
        }
        .alert("共有を終えた写真を削除しますか？", isPresented: hasRetired, presenting: retired) { group in
            Button("削除", role: .destructive) {
                perform {
                    try await store.eraseRetiredGroup(group)
                    await reload()
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: { group in
            Text("\(group.name)の写真をiCloudからすべて削除します。手元に保存した写真は残ります。")
        }
    }

    private func inviteSection(_ invitation: CKShare.Metadata) -> some View {
        let owner = invitation.ownerIdentity.nameComponents?.givenName
        return Section {
            Button("参加する") {
                perform {
                    try await store.join(invitation)
                    await reload()
                }
            }
            Button("見送る") { store.decline() }
        } header: {
            Text(owner.map { "\($0)さんからの招待" } ?? "家族への招待")
        } footer: {
            Text("参加するとiCloudの名前が相手に伝わることがあります。手元の写真は送られません。")
        }
    }

    @ViewBuilder private var householdList: some View {
        Section {
            ForEach(groups) { group in
                if outgoing == nil {
                    NavigationLink {
                        FamilyAlbum(store: store, group: group, importPhoto: importPhoto)
                    } label: { householdLabel(group) }
                } else if group.share != nil {
                    Button { selected = group } label: { householdLabel(group) }
                        .disabled(!group.canSend)
                }
                if group.share != nil {
                    Button(group.owned ? "招待・メンバー管理" : "共有の設定") {
                        operationFailure = nil
                        managing = group
                    }
                } else if outgoing == nil {
                    Button("共有終了分を削除", role: .destructive) { retired = group }
                }
            }
            if !groups.contains(where: { $0.owned && $0.share != nil }) {
                Button("家族を招待する", systemImage: "person.badge.plus") {
                    perform {
                        let created = try await store.createGroup()
                        groups.append(created)
                        managing = created
                    }
                }
            }
        } footer: {
            Text("自分で選んだ写真だけをiCloudで共有します。あとから招待した人も、これまでの共有分を見られます。")
        }
    }

    private func householdLabel(_ group: FamilyGroup) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(group.name)
            Text(group.status).font(.seed(.footnote)).foregroundStyle(.secondary)
        }
    }

    private var hasSelection: Binding<Bool> {
        Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })
    }

    private var hasRetired: Binding<Bool> {
        Binding(get: { retired != nil }, set: { if !$0 { retired = nil } })
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        operationFailure = nil
        notice = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch { operationFailure = FamilyIssue.explain(error) }
        }
    }

    private func send(to group: FamilyGroup) {
        guard let outgoing, let load else { return }
        perform {
            let photo = try await FamilyImage.prepare(load)
            try await store.send(photo, id: outgoing, to: group)
            notice = "\(group.name)に送りました。"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    private func reload() async {
        let request = UUID()
        revision = request
        failure = nil
        loading = true
        defer { if request == revision { loading = false } }
        do {
            let result = try await store.groups()
            guard request == revision, !Task.isCancelled else { return }
            groups = result
        } catch {
            guard request == revision, !Task.isCancelled else { return }
            groups = []
            failure = FamilyIssue.explain(error)
        }
    }
}
