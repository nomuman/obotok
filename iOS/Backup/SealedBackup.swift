import CryptoKit
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct SealedBackup: FileDocument {
    static let type = UTType(filenameExtension: "obotok", conformingTo: .data) ?? .data
    static var readableContentTypes: [UTType] { [type] }

    private enum Format: String {
        case pages = "Obotok/1\n"
        case single = "Obotok/2\n"

        var header: Data { Data(rawValue.utf8) }
        var overhead: Int { header.count + 28 }
    }

    private static let maxFile = BackupPages.maxSingle + Format.single.overhead
    private let format: Format
    let fileData: Data

    private init(bytes: Data) throws {
        if bytes.starts(with: Format.pages.header) {
            guard bytes.count >= Format.pages.overhead + 6 else { throw BackupIssue.format }
            guard bytes.count <= BackupPages.maxFile else { throw BackupIssue.size }
            format = .pages
        } else if bytes.starts(with: Format.single.header) {
            guard BackupPages.largeRange.contains(bytes.count - Format.single.overhead) else { throw BackupIssue.format }
            format = .single
        } else {
            throw BackupIssue.format
        }
        fileData = bytes
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw BackupIssue.format }
        try self.init(bytes: data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: fileData)
    }

    static func create(from pages: [URL]) async throws -> (document: Self, recovery: String) {
        try await Task.detached(priority: .userInitiated) {
            let format: Format
            let payload: Data
            if pages.count == 1, let page = pages.first, try BackupPages.byteCount(page) > BackupPages.maxPage {
                format = .single
                payload = try BackupPages.read(page, limit: BackupPages.maxSingle)
                guard BackupPages.largeRange.contains(payload.count) else { throw BackupIssue.size }
                try autoreleasepool { _ = try thumbnail(payload, maximum: 96) }
            } else {
                format = .pages
                payload = try BackupPages.pack(pages) { data in
                    try autoreleasepool { _ = try thumbnail(data, maximum: 96) }
                }
            }
            let key = SymmetricKey(size: .bits256)
            let box = try AES.GCM.seal(payload, using: key, authenticating: format.header)
            guard let packet = box.combined else { throw BackupIssue.format }
            let recovery = key.withUnsafeBytes { Data($0).base64EncodedString() }
            return (try Self(bytes: format.header + packet), recovery)
        }.value
    }

    static func readFile(_ url: URL) async throws -> Self {
        try await Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            return try Self(bytes: BackupPages.read(url, limit: maxFile))
        }.value
    }

    private func open(_ code: String) throws -> Data {
        let value = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count == 44, let key = Data(base64Encoded: value), key.count == 32,
              key.base64EncodedString() == value else { throw BackupIssue.authentication }
        do {
            let header = format.header
            let box = try AES.GCM.SealedBox(combined: fileData.dropFirst(header.count))
            return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: header)
        } catch { throw BackupIssue.authentication }
    }

    func verify(_ recovery: String) async throws -> [Data] {
        let pages = try await Task.detached(priority: .userInitiated) {
            let payload = try open(recovery)
            switch format {
            case .pages: return try BackupPages.unpack(payload)
            case .single:
                guard BackupPages.largeRange.contains(payload.count) else { throw BackupIssue.format }
                return [payload]
            }
        }.value
        for data in pages {
            try Task.checkCancellation()
            _ = try await Task.detached(priority: .userInitiated) {
                try autoreleasepool { _ = try Self.thumbnail(data, maximum: 96) }
            }.value
            _ = try await PageReader.format(of: data)
        }
        return pages
    }

    static func parts(for urls: [URL]) -> [BackupPages.Part] {
        BackupPages.parts(for: urls) { url in
            autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
                return supported(source)
            }
        }
    }

    private static func supported(_ source: CGImageSource) -> Bool {
        guard CGImageSourceGetStatus(source) == .statusComplete,
              PageReader.supportedExtension(for: source) != nil,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...16_384).contains(width), (1...16_384).contains(height) else { return false }
        return width * height <= 64_000_000
    }

    static func thumbnail(_ data: Data, maximum: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), supported(source)
        else { throw BackupIssue.unreadable }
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
