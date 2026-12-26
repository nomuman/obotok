import CryptoKit
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct SealedBackup: FileDocument {
    static let type = UTType(filenameExtension: "obotok", conformingTo: .data) ?? .data
    static var readableContentTypes: [UTType] { [type] }
    private static let header = Data("Obotok/1\n".utf8)
    private let bytes: Data

    private init(bytes: Data) { self.bytes = bytes }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, data.count <= BackupPages.maxFile,
              data.starts(with: Self.header) else { throw BackupIssue.format }
        bytes = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }

    static func create(from pages: [URL]) async throws -> (document: Self, recovery: String) {
        try await Task.detached(priority: .userInitiated) {
            let payload = try BackupPages.pack(pages) { data in
                try autoreleasepool { _ = try thumbnail(data, maximum: 96) }
            }
            let key = SymmetricKey(size: .bits256)
            let box = try AES.GCM.seal(payload, using: key, authenticating: header)
            guard let packet = box.combined else { throw BackupIssue.format }
            let recovery = key.withUnsafeBytes { Data($0).base64EncodedString() }
            return (Self(bytes: header + packet), recovery)
        }.value
    }

    static func readFile(_ url: URL) async throws -> Self {
        try await Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let data = try BackupPages.read(url, limit: BackupPages.maxFile)
            guard data.starts(with: header) else { throw BackupIssue.format }
            return Self(bytes: data)
        }.value
    }

    private func open(_ code: String) throws -> Data {
        let value = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count == 44, let key = Data(base64Encoded: value), key.count == 32,
              key.base64EncodedString() == value else { throw BackupIssue.authentication }
        do {
            let box = try AES.GCM.SealedBox(combined: Data(bytes.dropFirst(Self.header.count)))
            return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: Self.header)
        } catch { throw BackupIssue.authentication }
    }

    func verify(_ recovery: String) async throws -> [Data] {
        let pages = try await Task.detached(priority: .userInitiated) {
            try BackupPages.unpack(open(recovery))
        }.value
        for data in pages {
            try Task.checkCancellation()
            _ = try await Task.detached(priority: .userInitiated) {
                try autoreleasepool { _ = try Self.thumbnail(data, maximum: 96) }
            }.value
            // Run the archive's exact format and decode checks before adding page 1.
            _ = try await PageReader.format(of: data)
        }
        return pages
    }

    static func thumbnail(_ data: Data, maximum: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...16_384).contains(width), (1...16_384).contains(height),
              width * height <= 64_000_000 else { throw BackupIssue.unreadable }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximum
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw BackupIssue.unreadable }
        return image
    }
}
