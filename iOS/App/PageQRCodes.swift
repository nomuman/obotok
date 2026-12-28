import SafariServices
import SwiftUI

struct PageQRCodes: View {
    let page: CapturePage
    @State private var scanned: [QRCode]?
    @State private var link: URL?

    var body: some View {
        let codes = page.qrCodes ?? scanned ?? []
        VStack(alignment: .leading, spacing: 8) {
            if !codes.isEmpty {
                Label("QRコード", systemImage: "qrcode")
                    .font(.seed(.subheadline, weight: .bold))
                    .foregroundStyle(Paper.soft)
                    .accessibilityAddTraits(.isHeader)
                ForEach(codes, id: \.self) { code in
                    if let url = code.webURL {
                        Button { link = url } label: {
                            HStack(spacing: 12) {
                                Text(verbatim: code.text).underline().lineLimit(3)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "safari").accessibilityHidden(true)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityAddTraits(.isLink)
                        .accessibilityHint("アプリ内ブラウザで開きます")
                        .contextMenu {
                            Button("リンクをコピー", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = code.text
                            }
                        } preview: {
                            Text(verbatim: code.text).font(.seed(.callout)).padding()
                        }
                    } else {
                        Text(verbatim: code.text).textSelection(.enabled)
                    }
                }
                Rectangle().fill(Paper.rule).frame(height: 1).padding(.top, 8).padding(.bottom, 16)
            }
        }
        .font(.seed(.body))
        .privacySensitive()
        .background {
            if !codes.isEmpty { QRBrowserPresenter(link: $link) }
        }
        .task(id: page.pending) {
            guard !page.pending, page.qrCodes == nil, scanned == nil else { return }
            let codes = try? await PageReader.readQRCodes(at: ArchiveStore.fileURL(for: page))
            if !Task.isCancelled { scanned = codes }
        }
    }
}

private struct QRBrowserPresenter: UIViewControllerRepresentable {
    @Binding var link: URL?

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ presenter: UIViewController, context: Context) {
        guard let link, presenter.presentedViewController == nil else { return }
        presenter.present(SFSafariViewController(url: link), animated: true) { self.link = nil }
    }
}
