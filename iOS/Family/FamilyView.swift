import CloudKit
import SwiftUI
import UIKit

typealias FamilyImport = @MainActor (Data) async throws -> UUID

// Capture the page and its file URL together at tap time. A camera callback or
// a change of the current page must not silently change the outgoing image.
struct FamilySelection: Identifiable {
    let id: UUID
    let file: URL
    let title: String
    let number: Int
    let count: Int

    init?(record: CaptureRecord, page: CapturePage) {
        guard let index = record.pages.firstIndex(where: { $0.id == page.id }) else { return nil }
        self.id = page.id
        self.file = ArchiveStore.fileURL(for: page)
        self.title = record.title
        self.number = index + 1
        self.count = record.pages.count
    }
}

private struct PreparedPhoto {
    let id: UUID
    let image: FamilyImage
    let photo: UIImage
    let thumbnail: UIImage
}

struct FamilyView: View {
    let selection: FamilySelection
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss
    @State private var prepared: PreparedPhoto?
    @State private var previewFailed = false
    @State private var retryID = UUID()
    @State private var operationFailure: String?
    @ObservedObject private var albums = AlbumStore.shared
    @State private var inviting: FamilyGroup?
    @State private var posted = Set<CKRecordZone.ID>()
    @State private var activity: String?
    @ObservedObject private var uploads = FamilyUploads.shared
    @State private var receipt: FamilyReceipt?
    @State private var replacingID: UUID?
    @State private var export = false
    @State private var confirm = false
    @State private var offeredExport = false

    private var working: Bool { activity != nil || uploads.working.contains(selection.id) }
    private var pendingID: UUID? { uploads.pendingID(for: selection.id) }

    var body: some View {
        NavigationStack {
            outgoingPreview
                .task { if albums.enabled { await albums.refresh() } }
                .task(id: retryID) { await preparePreview() }
                .task(id: receipt?.code.id) {
                    guard let expires = receipt?.expires else { return }
                    do { try await Task.sleep(for: .seconds(max(0, expires.timeIntervalSinceNow))) }
                    catch { return }
                    receipt = nil
                    operationFailure = FamilyIssue.expired.localizedDescription
                }
                .sheet(item: $inviting, onDismiss: { Task { await albums.refresh() } }) { group in
                    if let share = group.share, let container = try? albums.container() {
                        FamilyParticipants(share: share, container: container) { error in
                            if let error { operationFailure = AlbumIssue.explain(error) }
                            inviting = nil
                        }
                    }
                }
                .sheet(isPresented: $export) {
                    if let prepared, prepared.id == selection.id {
                        FamilyExport(photo: prepared.photo).privacyCover()
                    }
                }
        }
        .interactiveDismissDisabled(working)
    }

    @ViewBuilder private var sender: some View {
        if let receipt {
            PaperLabel(title: "コードを作成しました", icon: .pocketCheck)
                .font(.seed(.headline))
            Text("相手は「共有」から「コードで写真を受け取る」を開きます。作成から24時間は、コードを知る人なら誰でも受け取れます。")
                .font(.seed(.callout)).lineSpacing(3)
            Text("有効期限の目安は\(receipt.expires.formatted(date: .abbreviated, time: .shortened))です。画面を閉じると、このコードは再表示できません。")
                .font(.seed(.footnote))
            ShareLink(item: receipt.code.value) {
                PaperLabel(title: "受け取りコードを送る", icon: .pocketSend)
            }.buttonStyle(PaperButton())
        } else {
            if let pendingID {
                Text("暗号化した写真が最長24時間残る場合があります。再送せずに結果を確認できます。アプリを終了すると、確認できなくなります。")
                    .font(.seed(.callout)).lineSpacing(3)
                Button { submit(checking: pendingID) } label: {
                    PaperLabel(title: "送信結果を確認", icon: .pocketSearch)
                }.buttonStyle(PaperButton())
                    .disabled(prepared?.id != selection.id)
            } else {
                Text("写真は暗号化して24時間預けます。コードを知る人は誰でも受け取れるため、信頼できる相手にだけ送ってください。")
                    .font(.seed(.callout)).lineSpacing(3)
            }
            Button {
                replacingID = pendingID
                confirm = true
            } label: {
                PaperLabel(title: pendingID == nil ? "24時間の共有コードを作る" : "別の共有コードを作る",
                           icon: .pocketLock, size: 28)
            }.buttonStyle(PaperButton(outlined: pendingID != nil))
                .disabled(prepared?.id != selection.id)
                .confirmationDialog(replacingID == nil ? "この1枚を共有しますか？" : "同じ写真をもう一度送りますか？",
                                    isPresented: $confirm, titleVisibility: .visible) {
                    if replacingID != nil {
                        Button("重複の可能性に同意して再送信", role: .destructive) { submit() }
                    } else {
                        Button("同意してコードを作る") { submit() }
                    }
                    Button("キャンセル", role: .cancel) {}
                } message: {
                    if replacingID != nil {
                        Text("前の送信が成功していると、暗号化した写真がCloudflareに重複して保存されます。各送信から24時間は取り消せません。相手が保存したコピーは残ります。")
                    } else {
                        Text("暗号化した写真をCloudflareに送信します。24時間後に自動で失効します。途中での取り消しはできません。相手が保存したコピーは残ります。")
                    }
                }
            Link("共有とプライバシー", destination: ObotokPages.privacy)
                .font(.seed(.footnote)).underline().frame(minHeight: 44)
        }
    }

    @ViewBuilder private var sharingOptions: some View {
        if working {
            ProgressView(activity ?? "共有の処理中")
                .frame(maxWidth: .infinity, minHeight: 58)
                .accessibilityAddTraits(.updatesFrequently)
        } else {
            if let operationFailure { Text(operationFailure).foregroundStyle(Paper.danger) }
            ForEach(albums.destinations) { album in
                let done = posted.contains(album.id)
                Button { add(to: album) } label: {
                    VStack(alignment: .leading) {
                        PaperLabel(title: done ? "\(album.name)に追加済み" : "\(album.name)に追加", icon: done ? .pocketCheck : .pocketInvite)
                        Text("\(album.status) ・\(album.id.zoneName.suffix(4))").font(.seed(.footnote))
                    }
                }
                .buttonStyle(PaperButton())
                .disabled(albums.sending || done || prepared?.id != selection.id)
            }
            Button {
                add(to: nil)
            } label: {
                PaperLabel(title: "新しいiCloudアルバムに追加して招待", icon: .pocketInvite, size: 32)
            }
            .disabled(albums.sending || prepared?.id != selection.id)
            .frame(minHeight: 44)
            Divider()
            sender
        }
    }

    private func add(to existing: FamilyGroup?) {
        guard prepared?.id == selection.id, !working, !albums.sending else { return }
        if let existing, posted.contains(existing.id) { return }
        activity = "アルバムに追加中"
        operationFailure = nil
        Task {
            defer { activity = nil }
            do {
                let album: FamilyGroup
                if let existing {
                    album = existing
                } else {
                    await albums.refresh()
                    if let failure = albums.failure {
                        operationFailure = failure
                        return
                    }
                    album = try await albums.createGroup()
                }
                try await albums.add(selection, to: album)
                posted.insert(album.id)
                if existing == nil { inviting = album }
            } catch {
                operationFailure = AlbumIssue.explain(error)
                await albums.refresh()
            }
        }
    }

    private func submit(checking id: UUID? = nil) {
        guard let prepared, prepared.id == selection.id, !working, receipt == nil else { return }
        let previous = replacingID
        activity = id == nil ? "コードを作成中" : "送信結果を確認中"
        operationFailure = nil
        Task {
            defer { activity = nil }
            do {
                if let id {
                    receipt = try await uploads.confirm(page: selection.id, id: id, image: prepared.image.data)
                } else {
                    receipt = try await uploads.send(prepared.image.data, page: selection.id, replacing: previous)
                }
            } catch FamilyIssue.busy where id == nil {
                operationFailure = "一時的に共有できません。時間をおいて試すか、ほかのアプリで送ってください。"
            } catch FamilyIssue.unconfirmed {
                operationFailure = "コードを取得できませんでした。"
            } catch {
                operationFailure = (error as? FamilyIssue ?? .network).localizedDescription
            }
        }
    }

    private var outgoingPreview: some View {
        VStack(spacing: 0) {
            PageHeader(close: true) { Text("共有する写真") } actions: { Color.clear }
                .disabled(working)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(selection.count == 1 ? "この1枚だけ" : "\(selection.number)枚目だけ")
                        .font(.seed(.largeTitle, weight: .bold)).tracking(-0.7)
                        .marked(Paper.highlight, height: 14, offset: -4)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(selection.title)　全\(selection.count)枚")
                        .font(.seed(.subheadline)).foregroundStyle(Paper.soft)
                        .padding(.bottom, 16)
                    Group {
                        if let prepared, prepared.id == selection.id {
                            PhotoPreviewButton(photo: prepared.photo, title: "送る写真") {
                                Image(uiImage: prepared.thumbnail).resizable().scaledToFit()
                                    .frame(maxHeight: typeSize.isAccessibilitySize ? 210 : 270)
                                    .expandBadge().photoCorners(border: 6)
                                    .privacySensitive()
                            }
                            .accessibilityValue("\(selection.count)枚中\(selection.number)枚目")
                            .disabled(working)
                        } else if previewFailed {
                            VStack(spacing: 12) {
                                Text(FamilyIssue.image.localizedDescription)
                                Button("写真を読み直す") { retryID = UUID() }.frame(minHeight: 44)
                            }
                        } else {
                            ProgressView("写真を確認中").frame(minHeight: 195)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    HStack(alignment: .top, spacing: 10) {
                        Ribbon().fill(Paper.gold).frame(width: 13, height: 19).padding(.top, 3)
                        Text("写真に写った名前や住所も相手に見えます。")
                            .font(.seed(.callout)).lineSpacing(5)
                    }.padding(.top, 22).padding(.bottom, 16)
                    Rectangle().fill(Paper.rule).frame(height: 1)
                    VStack(alignment: .leading, spacing: 10) {
                        sharingOptions
                    }
                    .foregroundStyle(Paper.soft).padding(.top, 16)
                    if !working {
                        if let prepared, prepared.id == selection.id {
                            Button {
                                offeredExport = true
                                export = true
                            } label: {
                                PaperLabel(title: "ほかのアプリで送る", icon: .pocketSend, size: 28)
                            }.buttonStyle(PaperButton(outlined: true))
                            .padding(.top, 12)
                        }
                        let canBackOut = receipt == nil && pendingID == nil && posted.isEmpty
                            && operationFailure == nil && !offeredExport
                        Button(canBackOut ? "送らずに戻る" : "閉じる") { dismiss() }
                            .font(.seed(.callout, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 48).padding(.top, 9)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 16)
            }
        }
        .foregroundStyle(Paper.ink).tint(Paper.ink)
        .background(Paper.page)
        .toolbar(.hidden, for: .navigationBar)
        .swipeBack(enabled: !working && !confirm && !export && inviting == nil && receipt == nil && pendingID == nil && posted.isEmpty) {
            dismiss()
        }
    }

    private func preparePreview() async {
        guard prepared?.id != selection.id else { return }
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
}
