import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SealedExportButton: View {
    let record: CaptureRecord
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            PaperLabel(title: "暗号化して書き出す", icon: .pocketLock)
        }
        .sheet(isPresented: $showing) { BackupSelection(record: record).privacyCover() }
    }
}

struct RestoreButton: View {
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            PaperLabel(title: "暗号化ファイルを開く", icon: .pocketKeyFile, size: 32)
        }
        .sheet(isPresented: $showing) { BackupView(source: nil).privacyCover() }
    }
}

private struct ExportRange {
    let part: BackupPages.Part
    let images: [URL]
    let split: Bool
}

private struct BackupSelection: View {
    @State private var images: [URL]
    @Environment(\.dismiss) private var dismiss
    @State private var parts: [BackupPages.Part]?
    @State private var selected: BackupPages.Part?
    @State private var progress = BackupProgress()

    init(record: CaptureRecord) {
        _images = State(initialValue: record.pages.map { ArchiveStore.fileURL(for: $0) })
    }

    var body: some View {
        Group {
            if let parts {
                if parts.count == 1, let part = parts.first, part.kind == .standard || part.kind == .large {
                    BackupView(source: ExportRange(part: part, images: images, split: false))
                } else {
                    ranges(parts)
                }
            } else {
                ProgressView("写真を確認中")
            }
        }
        .task {
            guard parts == nil else { return }
            let urls = images
            parts = await Task.detached(priority: .userInitiated) { SealedBackup.parts(for: urls) }.value
        }
    }

    private func ranges(_ parts: [BackupPages.Part]) -> some View {
        NavigationStack {
            Form {
                Section {
                    if parts.contains(where: { $0.kind == .standard || $0.kind == .large }) {
                        Text("範囲ごとにファイルを保存します。ファイル名と復元キーを一緒に控え、ファイルとは別の場所に保管してください。復元するとファイルごとに別の記録になります。")
                    } else {
                        Text("この記録には暗号化できるページがありません。")
                    }
                    if parts.contains(where: { $0.kind == .original || $0.kind == .unavailable }) {
                        Text("Obotokの記録は削除しないでください。暗号化せずに保存した写真は、保存先で開けるか確認してください。")
                    }
                } footer: {
                    Text("1ファイルにつき40ページ、合計40 MBまでです。16 MBを超える写真は1枚ずつ、41,943,040バイトまで暗号化できます。")
                }
                Section {
                    ForEach(parts) { part in
                        switch part.kind {
                        case .original:
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(part.title)は写真の容量、画素数、形式のいずれかが原因で暗号化できません。")
                                OriginalCopyButton(image: images[part.id], number: part.id + 1) { progress.invalidate($0) }
                            }
                        case .unavailable:
                            Text("\(part.title)の写真を確認できません。iPhoneのロックを解除して、もう一度開いてください。")
                        case .standard, .large:
                            Button {
                                selected = part
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(part.title)
                                    Group {
                                        switch progress.entries[part.id] {
                                        case let .saved(url, verified):
                                            Text(verified ? "ファイルを確認済み" : "保存済み")
                                            Text(url.lastPathComponent).privacySensitive()
                                        case .replaced:
                                            Text("ほかの範囲と保存先が同じです。別の名前で保存し直してください。")
                                        case nil:
                                            Text("暗号化して書き出す")
                                        }
                                    }.font(.seed(.footnote))
                                }
                            }
                        }
                    }
                } footer: {
                    if !progress.entries.isEmpty {
                        Text("保存や確認の状況はこの画面を閉じるまで表示します。同じ範囲でも書き出すたびに復元キーが変わります。")
                    }
                }
            }
            .font(.seed(.body))
            .navigationTitle("範囲を選んで書き出す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .sheet(item: $selected) { part in
            let source = ExportRange(part: part, images: Array(images[part.pages]), split: true)
            BackupView(source: source,
                       onSave: { url, verified in progress.record(part.id, at: url, verified: verified) },
                       onCopy: { progress.invalidate($0) })
                .privacyCover()
        }
    }
}

private struct OriginalCopyButton: View {
    let image: URL
    let number: Int
    var onCopy: ((URL) -> Void)? = nil
    @State private var confirming = false
    @State private var choosing = false
    @State private var message: String?

    var body: some View {
        Button("\(number)ページ目の写真を暗号化せずに保存") { confirming = true }
            .buttonStyle(.borderless)
            .confirmationDialog("この写真を暗号化せずに保存しますか？", isPresented: $confirming, titleVisibility: .visible) {
                Button("保存先を選ぶ") {
                    message = nil
                    if (try? BackupPages.byteCount(image)) != nil { choosing = true }
                    else { message = "写真を開けませんでした。iPhoneのロックを解除して、もう一度開いてください。" }
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("「ファイル」で選んだ場所に写真を保存します。復元キーなしで開けます。位置情報や撮影日時が含まれる場合があります。")
            }
            .sheet(isPresented: $choosing) {
                OriginalCopyPicker(image: image) { destination in
                    choosing = false
                    if let destination {
                        onCopy?(destination)
                        message = "\(number)ページ目の写真を暗号化せずに保存しました。Obotokの記録は削除せず、保存先で写真を開けるか確認してください。"
                    }
                }
                .privacyCover()
            }
        if let message { Text(message).font(.seed(.footnote)) }
    }
}

private struct OriginalCopyPicker: UIViewControllerRepresentable {
    let image: URL
    let finished: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [image], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finished: (URL?) -> Void
        init(_ finished: @escaping (URL?) -> Void) { self.finished = finished }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finished(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finished(nil)
        }
    }
}

private struct BackupView: View {
    let source: ExportRange?
    var onSave: ((URL, Bool) -> Void)? = nil
    var onCopy: ((URL) -> Void)? = nil
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var filename = "Obotok-" + String(UUID().uuidString.prefix(8)) + ".obotok"
    @State private var document: SealedBackup?
    @State private var key = ""
    @State private var reveal = false
    @State private var copied = false
    @State private var secured = false
    @State private var exporting = false
    @State private var savedFile: URL?
    @State private var choosing = false
    @State private var busy = false
    @State private var message: String?
    @State private var pages = [Data]()
    @State private var index = 0
    @State private var preview: UIImage?
    @State private var restored = false

    var body: some View {
        NavigationStack {
            Form {
                if !pages.isEmpty {
                    verification
                } else if let source {
                    export(source)
                } else {
                    restore
                }
                if busy { ProgressView() }
                if let message { Text(message).foregroundStyle(.red) }
            }
            .font(.seed(.body))
            .navigationTitle(source == nil ? "復元" : "暗号化して書き出す")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }.disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .onAppear {
            if let source, document == nil, pages.isEmpty, !busy, savedFile == nil { prepare(source) }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: SealedBackup.type,
                      defaultFilename: exportName) { result in
            switch result {
            case .success(let url):
                message = nil
                savedFile = url
                document = nil
                onSave?(url, false)
            case .failure: message = "ファイルを保存できませんでした。保存先と空き容量を確認してください。"
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            switch result {
            case .failure: message = "ファイルを開けませんでした。もう一度ファイルを選んでください。"
            case .success(let url):
                if source == nil {
                    document = nil
                    key = ""
                }
                perform(failure: "ファイルを読み込めません。保存先で開けるか確認してください。") {
                    let selected = try await SealedBackup.readFile(url)
                    if source == nil {
                        document = selected
                    } else {
                        try await verify(selected)
                        onSave?(url, true)
                    }
                }
            }
        }
    }

    private var exportName: String {
        guard let source, source.split else { return filename }
        return source.part.title + "-" + filename
    }

    @ViewBuilder private func export(_ source: ExportRange) -> some View {
        Section {
            if source.split {
                Text("\(source.part.title)の写真を1つのファイルにまとめます。")
            } else {
                Text("この記録の写真\(source.images.count)枚を1つのファイルにまとめます。")
            }
            if source.part.kind == .large {
                Text("16 MBを超える写真のため、新しい形式で1枚だけ保存します。復元先のObotokもこのバージョン以降に更新してください。")
            }
        } footer: {
            Text("撮影情報も書き出します。通知と呼び名は含まれません。")
        }
        if document != nil || savedFile != nil {
            Section {
                if let savedFile {
                    Text("保存したファイル　\(savedFile.lastPathComponent)").font(.seed(.footnote)).privacySensitive()
                } else if source.split {
                    Text("ファイル名の候補　\(exportName)").font(.seed(.footnote))
                }
                if reveal {
                    Text(key).font(.seed(.callout)).privacySensitive()
                }
                Button(reveal ? "復元キーを隠す" : "復元キーを表示") { reveal.toggle() }
                Button(copied ? "もう一度コピー" : "復元キーをコピー") {
                    UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: key]], options: [
                        .localOnly: true, .expirationDate: Date().addingTimeInterval(60)
                    ])
                    copied = true
                }
                Toggle("キーを別の場所に保管した", isOn: $secured)
            } footer: {
                Text("復元キーをなくすと写真を復元できません。ファイルとは別の場所に保管してください。コピーしたキーはこのiPhoneで60秒間だけ貼り付けられます。")
            }
            if savedFile != nil {
                Section {
                    Text("ファイルを保存しました。")
                    Button("保存したファイルを選んで確認") { message = nil; choosing = true }
                } footer: {
                    Text("紙の書類を残す必要があるか、発行元に確認してください。")
                }
            } else {
                Button("ファイルに保存") { message = nil; reveal = false; exporting = true }
                    .disabled(!secured)
            }
        } else if !busy {
            Button("もう一度暗号化する") { prepare(source) }
            Section("暗号化せずに1枚ずつ保存") {
                ForEach(source.images.indices, id: \.self) { index in
                    OriginalCopyButton(image: source.images[index], number: source.part.id + index + 1, onCopy: onCopy)
                }
            }
        }
    }

    @ViewBuilder private var restore: some View {
        Section {
            Button { choosing = true } label: {
                PaperLabel(title: document == nil ? "ファイルを選ぶ" : "選び直す", icon: .pocketKeyFile, size: 32)
            }
            if let document {
                SecureField("復元キー", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
                Button("中身を確認") {
                    perform(failure: "写真を取り出せません。ファイルと復元キーの組み合わせを確認してください。") {
                        try await verify(document)
                    }
                }
                    .disabled(key.isEmpty)
            }
        } footer: {
            Text("書き出したときの復元キーを入力してください。中身を確認するだけなら記録は増えません。保存するとファイルごとに別の記録ができます。")
        }
    }

    @ViewBuilder private var verification: some View {
        Section {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit().accessibilityLabel("ファイル内の写真、\(pages.count)枚中\(index + 1)枚目")
            } else if message == nil {
                ProgressView()
            }
            HStack {
                Button("前へ") { index -= 1 }.disabled(index == 0)
                Spacer()
                Text("\(index + 1) / \(pages.count)")
                Spacer()
                Button("次へ") { index += 1 }.disabled(index + 1 >= pages.count)
            }
            .buttonStyle(.borderless)
        } header: {
            Text("ファイルから開いた写真")
        } footer: {
            Text("すべてのページが読めるか確認してください。紙の書類を捨てる前に、写真だけでよいか発行元に確かめてください。")
        }
        .task(id: index) { await showPage() }

        if source == nil {
            if restored {
                Text("新しい記録に\(pages.count)枚を保存しました。")
            } else {
                Section {
                    Button("新しい記録に全\(pages.count)枚を保存") {
                        perform(failure: "写真を保存できませんでした。iPhoneの空き容量を確認してください。") {
                            try await store.restore(pages)
                            restored = true
                        }
                    }
                    .disabled(preview == nil)
                } footer: {
                    Text("ほかの記録は上書きされません。保存した写真の文字はもう一度読み取ります。")
                }
            }
        }
    }

    private func prepare(_ source: ExportRange) {
        perform(failure: "暗号化できませんでした。Obotokでこの記録の写真が開けるか確認してください。") {
            let result = try await SealedBackup.create(from: source.images)
            key = result.recovery
            document = result.document
        }
    }

    private func verify(_ file: SealedBackup) async throws {
        pages = try await file.verify(key)
        key = ""
        document = nil
    }

    private func showPage() async {
        guard pages.indices.contains(index) else { return }
        preview = nil
        let data = pages[index]
        do {
            let rendered = try await Task.detached(priority: .userInitiated) {
                try SealedBackup.thumbnail(data, maximum: 1800)
            }.value
            if !Task.isCancelled { preview = UIImage(cgImage: rendered) }
        } catch {
            if !Task.isCancelled { message = BackupIssue.unreadable.localizedDescription }
        }
    }

    private func perform(failure: String, _ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        message = nil
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch {
                message = (error as? BackupIssue)?.localizedDescription ?? failure
            }
        }
    }
}
