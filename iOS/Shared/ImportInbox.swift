import Foundation

/// The app and Share extension share only this transient inbox, never the
/// archive, OCR results or family data. An image becomes visible in one rename.
enum ImportInbox {
    struct Entry: Sendable {
        let id: UUID
        let capturedAt: Date
        fileprivate let file: URL

        func read() throws -> Data { try Data(contentsOf: file) }
        func remove() throws { try FileManager.default.removeItem(at: file) }
    }

    private static func directory() throws -> URL {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "ObotokGroup") as? String,
              let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw CocoaError(.fileNoSuchFile)
        }
        var directory = base.appendingPathComponent("PhotoInbox", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory
    }

    static func enqueue(_ data: Data) throws {
        let milliseconds = Int64(Date().timeIntervalSince1970 * 1_000)
        let name = "\(milliseconds)-\(UUID().uuidString).photo"
        let destination = try directory().appendingPathComponent(name)
        try data.write(to: destination, options: [.atomic, .completeFileProtection])
    }

    static func pending() throws -> [Entry] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )
        return urls.compactMap { file -> Entry? in
            let name = file.deletingPathExtension().lastPathComponent.split(separator: "-", maxSplits: 1)
            guard file.pathExtension == "photo", name.count == 2,
                  let ms = Int64(name[0]), let id = UUID(uuidString: String(name[1])) else { return nil }
            return Entry(id: id, capturedAt: Date(timeIntervalSince1970: Double(ms) / 1_000), file: file)
        }.sorted { $0.capturedAt < $1.capturedAt }
    }
}
