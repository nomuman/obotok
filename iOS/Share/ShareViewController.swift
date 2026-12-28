import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Choosing Obotok in the system share sheet is the entire interaction.
/// No upload, Photos authorization or access to previous captures is needed.
final class ShareViewController: UIViewController {
    private let message = UILabel()
    private let activity = UIActivityIndicatorView(style: .medium)
    private let done = UIButton(type: .system)
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        preferredContentSize = CGSize(width: 340, height: 230)
        let font = UIFont(name: "LINESeedJPApp_TTF-Regular", size: 17)
        message.font = font.map { UIFontMetrics.default.scaledFont(for: $0) } ?? .preferredFont(forTextStyle: .body)
        message.adjustsFontForContentSizeCategory = true
        message.numberOfLines = 0
        message.textAlignment = .center
        message.text = "Obotokに保存中"
        done.setTitle("閉じる", for: .normal)
        done.titleLabel?.font = message.font
        done.addTarget(self, action: #selector(finish), for: .touchUpInside)
        done.isHidden = true
        let stack = UIStackView(arrangedSubviews: [activity, message, done])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            done.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        activity.startAnimating()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        let inputs = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let images = inputs.flatMap { $0.attachments ?? [] }.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        }
        guard (1...10).contains(images.count) else {
            showError("写真を1〜10枚選んでください。")
            return
        }

        Task {
            var failed: [String] = []
            for (index, provider) in images.enumerated() {
                if images.count > 1 { message.text = "保存中　\(index + 1) / \(images.count)" }
                do {
                    try await ImageReceiver.accept(provider)
                } catch {
                    failed.append(String(index + 1))
                }
            }
            if failed.isEmpty {
                finish()
            } else if failed.count == images.count {
                showError("写真を保存できませんでした。写真の形式とサイズ、iPhoneの空き容量を確認してください。")
            } else {
                showError("\(images.count)枚のうち\(images.count - failed.count)枚を保存しました。\(failed.joined(separator: "、"))枚目は保存できませんでした。")
            }
        }
    }

    private func showError(_ text: String) {
        activity.stopAnimating()
        message.text = text
        done.isHidden = false
    }

    @objc private func finish() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}

private enum ImageReceiver {
    // Match PageReader.format. For example, accepting a RAW preview here
    // would leave an unsupported format stranded in the inbox on every launch.
    private static let acceptedTypes: Set<String> = [
        "public.jpeg", "public.heic", "public.heif", "public.png", "public.tiff",
        "public.avif", "com.compuserve.gif", "org.webmproject.webp"
    ]

    /// Decode a tiny preview and bound incoming data before the app's OCR pass.
    /// Keep the full original for small type. Providers own their temporary URLs
    /// until their completion callback returns, so finish the copy inside it.
    static func accept(_ provider: NSItemProvider) async throws {
        let type = provider.registeredTypeIdentifiers.first(where: acceptedTypes.contains)
            ?? UTType.image.identifier
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { file, error in
                do {
                    if let error { throw error }
                    guard let file else { throw CocoaError(.fileReadUnknown) }
                    let values = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    guard values.isRegularFile == true, let size = values.fileSize,
                          (1...40 * 1_024 * 1_024).contains(size) else {
                        throw CocoaError(.fileReadTooLarge)
                    }
                    let data = try Data(contentsOf: file, options: .mappedIfSafe)
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                          CGImageSourceGetCount(source) > 0,
                          let actual = CGImageSourceGetType(source) as String?,
                          acceptedTypes.contains(actual),
                          let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                          let width = info[kCGImagePropertyPixelWidth] as? Int,
                          let height = info[kCGImagePropertyPixelHeight] as? Int,
                          width > 0, height > 0, width <= 80_000_000 / height,
                          CGImageSourceCreateThumbnailAtIndex(source, 0, [
                              kCGImageSourceCreateThumbnailFromImageAlways: true,
                              kCGImageSourceCreateThumbnailWithTransform: true,
                              kCGImageSourceThumbnailMaxPixelSize: 48,
                              kCGImageSourceShouldCacheImmediately: true
                          ] as CFDictionary) != nil else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    try ImportInbox.enqueue(data)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
