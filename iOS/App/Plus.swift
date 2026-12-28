import SwiftUI
import StoreKit
import UniformTypeIdentifiers

@MainActor
final class PlusStore: ObservableObject {
    static let productID = "jp.nomuman.obotok.plus"
    @Published private(set) var unlocked = false
    @Published private(set) var product: Product?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    private var entitlementRevision = 0
    private var checkingRestore = false
    private static let pendingMessage = "購入は承認待ちです。承認されるとPlusが使えます。"
    private static let uncertainMessage = "購入が完了したか確認できません。再購入する前に「購入を復元」を押してください。"

    func observe() async {
        let updates = StoreKit.Transaction.updates
        await refresh()
        for await result in updates {
            guard !Task.isCancelled else { return }
            guard result.unsafePayloadValue.productID == Self.productID else { continue }
            await accept(result)
        }
    }

    func refresh(restoring: Bool = false) async {
        guard !checkingRestore else { return }
        if restoring { checkingRestore = true }
        defer { if restoring { checkingRestore = false } }
        if message == Self.pendingMessage { message = nil }
        entitlementRevision += 1
        let revision = entitlementRevision
        var active = false
        var verificationFailed = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Self.productID, transaction.revocationDate == nil {
                active = true
            } else if case .unverified(let transaction, _) = result, transaction.productID == Self.productID {
                verificationFailed = true
            }
        }
        if revision == entitlementRevision && !Task.isCancelled {
            unlocked = active
            if active {
                message = nil
            } else if restoring {
                message = verificationFailed ? "購入を確認できませんでした。インターネット接続を確認し、もう一度「購入を復元」を押してください。"
                    : "このApple Accountで使えるPlusが見つかりません。購入時と同じアカウントで「購入を復元」を押してください。"
            }
        }
    }

    func load() async {
        guard !busy, !unlocked else { return }
        busy = true
        message = nil
        defer { busy = false }
        product = try? await Product.products(for: [Self.productID]).first
        if product == nil { message = "価格を取得できません。インターネット接続を確認し、「価格を再読み込み」を押してください。" }
    }

    func purchase(using checkout: (Product) async throws -> Product.PurchaseResult = { try await $0.purchase() }) async {
        guard let product, !busy, !unlocked else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            switch try await checkout(product) {
            case .success(let result): await accept(result)
            case .pending: message = Self.pendingMessage
            case .userCancelled: break
            @unknown default: message = Self.uncertainMessage
            }
        } catch StoreKitError.userCancelled {
            return
        } catch StoreKitError.unknown {
            message = Self.uncertainMessage
        } catch { message = "購入を完了できませんでした。しばらく待ってからもう一度お試しください。" }
    }

    private func accept(_ result: VerificationResult<StoreKit.Transaction>) async {
        guard case .verified(let transaction) = result else {
            message = "購入を確認できませんでした。「購入を復元」を押してください。"
            return
        }
        guard transaction.productID == Self.productID else { return }
        entitlementRevision += 1
        unlocked = transaction.revocationDate == nil
        message = nil
        await transaction.finish()
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refresh(restoring: true)
        } catch StoreKitError.userCancelled {
            return
        } catch { message = "Plusの購入を復元できませんでした。Apple Accountとインターネット接続を確認してください。" }
    }
}

struct PlusView: View {
    var record: CaptureRecord?
    @EnvironmentObject private var plus: PlusStore
    @ObservedObject private var family = HouseStore.shared
    private var canExport: Bool { plus.unlocked || family.canExport }
    private var accessLabel: String {
        if plus.unlocked { return "購入済み" }
        return family.paid ? "家族プランで利用中" : "家族プランの保存期間中です"
    }
    @State private var file: PlusFile?
    @State private var exporting = false
    @State private var preparing = false
    @State private var notice: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PaperLabel(title: "Obotok Plus", icon: .pocketPlus, size: 36)
                    .font(.seed(.headline, weight: .bold)).foregroundStyle(Paper.soft)
                Text("PDFかテキストで\n保存する")
                    .font(.seed(.largeTitle, weight: .bold)).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 16) {
                    benefit(.pocketBook, "写真を1つのPDFに", "写真1枚が1ページになります。追加した順に並ぶので、両面の書類もまとめて印刷できます。")
                    Divider()
                    benefit(.pocketText, "読み取った文字を保存", "全ページの文字を1つのテキストファイルにまとめます。メモなどのアプリで開けます。")
                }
                .padding(20).background(Paper.sheet, in: RoundedRectangle(cornerRadius: 17))
                if canExport {
                    Label(accessLabel, systemImage: "checkmark.circle.fill").font(.seed(.headline))
                    if let record {
                        Text("全\(record.pages.count)ページを書き出します。ファイルは暗号化されません。読み取った文字に間違いがないか、写真と見比べてください。")
                        Button("PDFを保存") { prepare(record, type: .pdf) }.buttonStyle(PaperButton())
                        Button("テキストを保存") { prepare(record, type: .plainText) }
                            .buttonStyle(PaperButton(outlined: true))
                            .disabled(record.pages.contains(where: \.pending) || record.pages.allSatisfy { $0.text.isEmpty })
                        if record.pages.contains(where: \.pending) {
                            Text("文字を読み取り中です。写真は先にPDFで保存できます。")
                        } else if record.pages.allSatisfy({ $0.text.isEmpty }) {
                            Text("保存できる文字がありません。写真を残すには「PDFを保存」を選んでください。")
                        } else if record.pages.contains(where: { $0.text.isEmpty }) {
                            Text("文字を読み取れなかったページには「読み取り結果なし」と記載します。")
                        }
                    } else {
                        Text("一覧から記録を開き、右上の「…」から「PDF・テキスト書き出し」を選びます。")
                    }
                    if preparing { ProgressView("ファイルを作成中") }
                    if let notice { Text(notice) }
                } else {
                    Text("撮影、検索、期限の通知、24時間有効な共有コード、暗号化したバックアップの作成は無料です。")
                        .font(.seed(.callout)).foregroundStyle(Paper.soft)
                    Text("Plusは個人用で、購入は1回だけです。クラウドへの保存は含まれません。家族プランでもPDFとテキストを書き出せます。").font(.seed(.subheadline))
                    if let product = plus.product {
                        Button("\(product.displayPrice) で購入する") { Task { await plus.purchase() } }.buttonStyle(PaperButton())
                    } else if !plus.busy {
                        Button("価格を再読み込み") { Task { await plus.load() } }.buttonStyle(PaperButton())
                    }
                    if plus.busy { ProgressView("App Storeに確認中") }
                    if let message = plus.message { Text(message).foregroundStyle(Paper.danger) }
                    Button("購入を復元") { Task { await plus.restore() } }.frame(maxWidth: .infinity, minHeight: 44)
                    Text("購入済みのPlusをこのiPhoneで使えます。写真や記録は戻りません。")
                        .font(.seed(.footnote)).foregroundStyle(Paper.soft)
                }
                Link("プライバシーポリシー", destination: ObotokPages.privacy)
                    .font(.seed(.footnote)).underline()
            }.padding(24).lineSpacing(4).disabled(plus.busy || preparing)
        }
        .background(Paper.page).foregroundStyle(Paper.ink).tint(Paper.ink)
        .navigationTitle("Obotok Plus").navigationBarTitleDisplayMode(.inline)
        .task { await plus.load() }
        .fileExporter(isPresented: $exporting, document: file, contentTypes: [file?.type ?? .pdf],
                      defaultFilename: "Obotok") { result in
            file = nil
            switch result {
            case .success: notice = "ファイルを保存しました。"
            case .failure: notice = "保存できませんでした。保存先を確認してください。"
            }
        } onCancellation: {
            file = nil
        }
    }

    private func benefit(_ icon: PocketIcon, _ title: LocalizedStringKey, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            PaperLabel(title: title, icon: icon, size: 34).font(.seed(.headline, weight: .bold))
            Text(detail).font(.seed(.subheadline)).foregroundStyle(Paper.soft)
        }
    }

    private func prepare(_ record: CaptureRecord, type: UTType) {
        guard canExport, !preparing else { return }
        preparing = true
        notice = nil
        Task {
            defer { preparing = false }
            do {
                let document = try await PlusFile.make(record.pages, type: type)
                guard canExport else { return }
                file = document
                exporting = true
            } catch { notice = "ファイルを作れませんでした。すべてのページの写真が開けるか確認してください。" }
        }
    }
}

struct PlusFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf, .plainText] }
    let data: Data
    let type: UTType

    init(data: Data, type: UTType) { self.data = data; self.type = type }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.init(data: bytes, type: configuration.contentType)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }

    static func make(_ pages: [CapturePage], type: UTType) async throws -> Self {
        guard !pages.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        if type == .plainText {
            let text = pages.enumerated().map { index, page in
                "【\(index + 1)ページ】\n" + (page.text.isEmpty ? "（読み取り結果なし）" : page.text)
            }.joined(separator: "\n\n")
            return Self(data: Data(text.utf8), type: type)
        }
        let paper = CGRect(x: 0, y: 0, width: 595, height: 842)
        var complete = true
        let data = UIGraphicsPDFRenderer(bounds: paper).pdfData { context in
            for page in pages {
                autoreleasepool {
                    guard let source = CGImageSourceCreateWithURL(ArchiveStore.fileURL(for: page) as CFURL, nil),
                          let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                              kCGImageSourceCreateThumbnailFromImageAlways: true,
                              kCGImageSourceCreateThumbnailWithTransform: true,
                              kCGImageSourceThumbnailMaxPixelSize: 2400
                          ] as CFDictionary) else { complete = false; return }
                    let image = UIImage(cgImage: pixels)
                    let scale = min((paper.width - 36) / image.size.width, (paper.height - 36) / image.size.height)
                    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                    context.beginPage()
                    image.draw(in: CGRect(x: (paper.width - size.width) / 2, y: (paper.height - size.height) / 2,
                                          width: size.width, height: size.height))
                }
                if !complete { break }
            }
        }
        guard complete else { throw CocoaError(.fileReadCorruptFile) }
        return Self(data: data, type: type)
    }
}
