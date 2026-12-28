import Foundation
import LockedCameraCapture

enum LockedIntake {
    typealias Store = @MainActor (Data, UUID, Date) async throws -> Void

    /// Call from a scene-bound task while active. A newly opened app may
    /// receive the latest session *after* an initial, empty delivery.
    @MainActor
    static func observe(store: Store, onFailure: @MainActor (String) -> Void) async {
        let manager = LockedCameraCaptureManager.shared
        for await update in manager.sessionContentUpdates {
            guard !Task.isCancelled else { return }
            let directories: [URL]
            switch update {
            case .initial(let urls): directories = urls
            case .added(let url): directories = [url]
            case .removed: continue
            @unknown default: continue
            }
            for directory in directories {
                do {
                    try await drain(directory, store: store)
                    try Task.checkCancellation()
                    try await manager.invalidateSessionContent(at: directory)
                } catch {
                    guard !Task.isCancelled else { return }
                    onFailure("ロック画面で撮った写真の取り込みが終わっていません。次にObotokを開くと、取り込みを再開します。")
                }
            }
        }
    }

    @MainActor
    private static func drain(_ directory: URL, store: Store) async throws {
        let files = try await Task.detached {
            try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
            ).sorted { $0.lastPathComponent < $1.lastPathComponent }
        }.value
        // One unreadable capture must not prevent later shots from reaching
        // the archive. Keep the session until every source is safely retired.
        var firstFailure: Error?
        for file in files {
            try Task.checkCancellation()
            do {
                let name = file.deletingPathExtension().lastPathComponent.split(separator: "-", maxSplits: 1)
                guard file.pathExtension == "capture", name.count == 2,
                      let ms = Int64(name[0]), let id = UUID(uuidString: String(name[1])) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let data = try await Task.detached { try Data(contentsOf: file) }.value
                try Task.checkCancellation()
                try await store(data, id, Date(timeIntervalSince1970: Double(ms) / 1_000))
                // If interrupted between these calls, sourceID deduplicates the retry.
                try await Task.detached { try FileManager.default.removeItem(at: file) }.value
            } catch {
                try Task.checkCancellation()
                if firstFailure == nil { firstFailure = error }
            }
        }
        if let firstFailure { throw firstFailure }
    }
}
