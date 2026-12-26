import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SealedExportButton: View {
    let record: CaptureRecord
    @State private var showing = false

    var body: some View {
        Button("暗号化して書き出す", systemImage: "lock.doc") { showing = true }
            .sheet(isPresented: $showing) { BackupView(record: record).privacyCover() }
    }
}

struct RestoreButton: View {
    @State private var showing = false

    var body: some View {
        Button("暗号化ファイルを開く", systemImage: "doc.badge.arrow.up") { showing = true }
            .sheet(isPresented: $showing) { BackupView(record: nil).privacyCover() }
    }
}

private struct BackupView: View {
    let record: CaptureRecord?
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var filename = "Obotok-" + String(UUID().uuidString.prefix(8)) + ".obotok"
    @State private var document: SealedBackup?
    @State private var key = ""
    @State private var reveal = false
    @State private var copied = false
    @State private var secured = false
    @State private var exporting = false
    @State private var exported = false
    @State private var choosing = false
    @State private var busy = false
    @State private var message: String?
    @State private var pages = [Data]()
    @State private var index = 0
    @State private var preview: UIImage?
    @State private var importedID: UUID?
    @State private var added = 0

    var body: some View {
        NavigationStack {
            Form {
                if !pages.isEmpty {
                    verification
                } else if let record {
                    export(record)
                } else {
                    restore
                }
                if busy { ProgressView() }
                if let message { Text(message).foregroundStyle(.red) }
            }
            .font(.seed(.body))
            .navigationTitle(record == nil ? "復元" : "暗号化して書き出す")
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
            if let record, document == nil, pages.isEmpty, !busy { prepare(record) }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: SealedBackup.type,
                      defaultFilename: filename) { result in
            switch result {
            case .success: exported = true
            case .failure: message = "保存先と空き容量を確認してください。"
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            switch result {
            case .failure: message = "ファイルを開けませんでした。"
            case .success(let url):
                if record == nil {
                    document = nil
                    key = ""
                }
                perform {
                    let selected = try await SealedBackup.readFile(url)
                    if record == nil {
                        document = selected
                    } else {
                        // Read the selected copy back from Files, never the in-memory export.
                        try await verify(selected)
                    }
                }
            }
        }
    }

    @ViewBuilder private func export(_ record: CaptureRecord) -> some View {
        Section {
            Text("この記録の元画像を全\(record.pages.count)枚、1つのファイルにまとめます。")
        } footer: {
            Text("画像内の撮影情報も含みます。通知や別名は含みません。")
        }
        if document != nil {
            Section {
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
                Text("コピーはこの端末で60秒間有効です。キーをなくすと復元できません。ファイルと分けて保管してください。")
            }
            if exported {
                Section {
                    Text("書き出しました。")
                    Button("保存したファイルを選んで確認") { choosing = true }
                } footer: {
                    Text("紙の原本が必要かは発行元に確認してください。")
                }
            } else {
                Button("ファイルに保存") { reveal = false; exporting = true }
                    .disabled(!secured)
            }
        } else if !busy {
            Button("もう一度試す") { prepare(record) }
        }
    }

    @ViewBuilder private var restore: some View {
        Section {
            Button(document == nil ? "ファイルを選ぶ" : "選び直す") { choosing = true }
            if let document {
                SecureField("復元キー", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
                Button("中身を確認") { perform { try await verify(document) } }
                    .disabled(key.isEmpty)
            }
        } footer: {
            Text("Obotokから書き出したファイルと、そのときの復元キーを使います。確認だけなら端末に追加されません。")
        }
    }

    @ViewBuilder private var verification: some View {
        Section {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit().accessibilityLabel("復元した写真")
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
            Text("復元の確認は、紙の原本を処分できることを意味しません。")
        }
        .task(id: index) { await showPage() }

        if record == nil {
            if added == pages.count {
                Text("新しい記録に\(added)枚を保存しました。")
            } else {
                Section {
                    Button(added == 0 ? "新しい記録に全\(pages.count)枚を保存" : "残り\(pages.count - added)枚を保存") {
                        perform { try await savePages() }
                    }
                    .disabled(preview == nil)
                } footer: {
                    Text("すでにある記録はそのままです。写真の文字をもう一度読み取ります。")
                }
            }
        }
    }

    private func prepare(_ record: CaptureRecord) {
        let urls = record.pages.map { ArchiveStore.fileURL(for: $0) }
        perform {
            let result = try await SealedBackup.create(from: urls)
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

    private func savePages() async throws {
        while added < pages.count {
            let id = try await store.capture(pages[added], addingTo: importedID, isRestored: true)
            importedID = id
            added += 1
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        message = nil
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch {
                if added > 0 { message = "\(added)枚目まで保存しました。空き容量を確認してください。" }
                else { message = (error as? BackupIssue)?.localizedDescription ?? "読み書きできませんでした。ファイルと空き容量を確認してください。" }
            }
        }
    }
}
