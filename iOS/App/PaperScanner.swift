import SwiftUI
import VisionKit

/// The default shutter stays single-tap. The optional scanner supplies cropped,
/// ordered pages. Keep the scan alive until the last page is safely stored.
struct PaperScanner: View {
    @EnvironmentObject private var sound: AppSound
    let store: ArchiveStore
    let destination: UUID?
    let finish: (UUID?) -> Void
    @State private var scan: VNDocumentCameraScan?
    @State private var target: UUID?
    @State private var saved = 0
    @State private var failed = false
    @State private var attempt = UUID()

    var body: some View {
        Group {
            if let scan {
                ProgressView("保存中  \(saved) / \(scan.pageCount)", value: Double(saved),
                             total: Double(scan.pageCount))
                    .padding(36)
                    .task(id: attempt) { await write(scan) }
            } else {
                DocumentCamera { result in
                    switch result {
                    case .success(let pages):
                        guard let pages, pages.pageCount > 0 else { finish(nil); return }
                        target = destination
                        scan = pages
                    case .failure: failed = true
                    }
                }.ignoresSafeArea()
            }
        }
        .alert(scan == nil ? "スキャンできませんでした" : "未保存のページがあります", isPresented: $failed) {
            if scan != nil {
                Button("続きから保存") { attempt = UUID() }
                Button("未保存のページを破棄", role: .destructive) { finish(saved == 0 ? nil : target) }
            } else {
                Button("閉じる") { finish(nil) }
            }
        } message: {
            if let scan {
                Text("\(scan.pageCount)ページのうち\(saved)ページを保存しました。空き容量を確認し、アプリを閉じる前に「続きから保存」を押してください。")
            } else {
                Text("「設定」でカメラの使用が許可されているか確認し、もう一度スキャンしてください。")
            }
        }
    }

    @MainActor
    private func write(_ scan: VNDocumentCameraScan) async {
        do {
            while saved < scan.pageCount {
                try Task.checkCancellation()
                let page = autoreleasepool { scan.imageOfPage(at: saved).jpegData(compressionQuality: 0.9) }
                guard let page else { throw ArchiveError.unsupportedImage }
                target = try await store.capture(page, addingTo: target)
                saved += 1
            }
            sound.play(.saved)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UIAccessibility.post(notification: .announcement, argument: "\(saved)ページを保存しました")
            finish(target)
        } catch {
            failed = true
        }
    }
}

private struct DocumentCamera: UIViewControllerRepresentable {
    typealias Handler = (Result<VNDocumentCameraScan?, Error>) -> Void
    let result: Handler

    func makeCoordinator() -> Coordinator { Coordinator(result) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, @preconcurrency VNDocumentCameraViewControllerDelegate {
        let result: Handler
        init(_ result: @escaping Handler) { self.result = result }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFinishWith scan: VNDocumentCameraScan) { result(.success(scan)) }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            result(.success(nil))
        }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFailWithError error: Error) { result(.failure(error)) }
    }
}
