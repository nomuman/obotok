import CloudKit
import Combine
import SwiftUI
import UIKit

typealias FamilyImport = @MainActor (Data) async throws -> Void

// Capture the page and its file URL together at tap time. A camera callback or
// a change of the current page must not silently change the outgoing image.
fileprivate struct FamilySelection: Identifiable {
    let id: UUID
    let file: URL
    let position: String
}

private struct PreparedPhoto {
    let id: UUID
    let image: FamilyImage
    let photo: UIImage
    let thumbnail: UIImage
}

struct FamilyShareButton: View {
    @ObservedObject var store: FamilyStore
    let id: UUID
    var onPresentationChange: ((Bool) -> Void)? = nil
    let file: URL
    let position: String
    @State private var choosing: FamilySelection? = nil

    var body: some View {
        Button {
            onPresentationChange?(true)
            choosing = FamilySelection(id: id, file: file, position: position)
        } label: {
            Label("この写真を共有", systemImage: "square.and.arrow.up")
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .sheet(item: $choosing, onDismiss: { onPresentationChange?(false) }) { selection in
            FamilyView(store: store, selection: selection)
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
    private let selection: FamilySelection?
    private var outgoing: UUID? { selection?.id }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var groups = [FamilyGroup]()
    @State private var managing: FamilyGroup?
    @State private var selected: FamilyGroup?
    @State private var retired: FamilyGroup?
    @State private var busy = false
    @State private var loading = false
    @State private var failure: (message: String, retry: Bool)?
    @State private var operationFailure: String?
    @State private var postedTo: CKRecordZone.ID?
    @State private var export: UIImage?
    @State private var prepared: PreparedPhoto?
    @State private var previewFailed = false
    @State private var retryID = UUID()
    @State private var revision = UUID()

    init(store: FamilyStore, importPhoto: FamilyImport? = nil) {
        self.store = store
        self.importPhoto = importPhoto
        selection = nil
    }

    fileprivate init(store: FamilyStore, selection: FamilySelection) {
        self.store = store
        importPhoto = nil
        self.selection = selection
    }

    var body: some View {
        NavigationStack {
            List {
                if outgoing != nil { outgoingPreview }
                if outgoing == nil, let invitation = store.invitation {
                    inviteSection(invitation)
                }
                if let failure {
                    Section {
                        Label(failure.message, systemImage: "icloud.slash")
                        if failure.retry {
                            Button("もう一度試す", systemImage: "arrow.clockwise") { Task { await reload() } }
                        }
                    }
                } else if loading && groups.isEmpty {
                    ProgressView("家族を確認中")
                } else {
                    householdList
                }
                if let prepared, prepared.id == outgoing {
                    Button("ほかのアプリで送る", systemImage: "square.and.arrow.up") {
                        export = prepared.photo
                    }
                }
                if let operationFailure { Text(operationFailure).foregroundStyle(.red) }
            }
            .listSectionSpacing(16)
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
        .task(id: retryID) { await preparePreview() }
        .onChange(of: operationFailure) { _, message in
            if let message { UIAccessibility.post(notification: .announcement, argument: message) }
        }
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
            postedTo = nil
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
            Text("\(group.name)（\(group.status)）のアルバムに写真のコピーを追加します。参加者が閲覧・保存できます。招待中の人は参加後に見られます。")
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

    @ViewBuilder private var outgoingPreview: some View {
        Section {
            if let prepared, prepared.id == outgoing {
                NavigationLink {
                    FamilyInspection(photo: prepared.photo)
                } label: {
                    Image(uiImage: prepared.thumbnail)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 210)
                        .privacySensitive()
                        .accessibilityLabel("送る写真を拡大")
                }
            } else if previewFailed {
                Text(FamilyIssue.image.localizedDescription)
                Button("写真を読み直す") { retryID = UUID() }
            } else {
                ProgressView("写真を確認中")
            }
        } header: {
            if let position = selection?.position, !position.isEmpty { Text(position) }
        } footer: {
            Text("写真に写った名前や住所も相手に見えます。")
        }
    }

    private func preparePreview() async {
        guard let selection, prepared?.id != selection.id else { return }
        let outgoing = selection.id
        let file = selection.file
        previewFailed = false
        do {
            let image = try await FamilyImage.prepare { try Data(contentsOf: file) }
            guard !Task.isCancelled else { return }
            guard let photo = UIImage(data: image.data) else { throw FamilyIssue.image }
            let preview = await photo.byPreparingThumbnail(ofSize: CGSize(width: 1080, height: 1080))
            guard !Task.isCancelled else { return }
            guard let thumbnail = preview ?? UIImage(data: image.thumbnail) else { throw FamilyIssue.image }
            prepared = PreparedPhoto(id: outgoing, image: image, photo: photo, thumbnail: thumbnail)
        } catch {
            if !Task.isCancelled { previewFailed = true }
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
                        .disabled(!group.canSend || prepared?.id != outgoing || postedTo == group.id)
                    if postedTo == group.id {
                        Label("アルバムに追加しました", systemImage: "checkmark")
                            .font(.seed(.subheadline))
                    }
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
            Text(group.status).font(.seed(.footnote)).foregroundStyle(Color.supportingText)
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
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch { operationFailure = FamilyIssue.explain(error) }
        }
    }

    private func send(to group: FamilyGroup) {
        guard let prepared, prepared.id == outgoing else { return }
        perform {
            try await store.send(prepared.image, id: prepared.id, to: group)
            postedTo = group.id
            UIAccessibility.post(notification: .announcement, argument: "\(group.name)のアルバムに追加しました。")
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
            failure = (FamilyIssue.explain(error), (error as? FamilyIssue) != .unavailable)
        }
    }
}

private struct FamilyInspection: View {
    let photo: UIImage
    @State private var zoom: CGFloat = 1
    @GestureState private var magnification: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            let scale = min(5, max(1, zoom * magnification))
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFit()
                    .frame(width: geometry.size.width * scale, height: geometry.size.height * scale)
                    .onTapGesture(count: 2) { zoom = zoom > 1 ? 1 : 2.5 }
                    .privacySensitive()
                    .accessibilityLabel("送る写真")
            }
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($magnification) { value, state, _ in state = value.magnification }
                    .onEnded { zoom = min(5, max(1, zoom * $0.magnification)) }
            )
        }
        .navigationTitle("送る写真")
        .navigationBarTitleDisplayMode(.inline)
    }
}
