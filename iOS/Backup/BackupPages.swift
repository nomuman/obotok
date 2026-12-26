import Foundation

enum BackupIssue: LocalizedError {
    case size, format, authentication, unreadable

    var errorDescription: String? {
        switch self {
        case .size: return "書き出せるのは40ページ、合計40 MB、1枚16 MBまでです。"
        case .format: return "この形式のファイルは開けません。"
        case .authentication: return "復元キーが違うか、ファイルが破損しています。"
        case .unreadable: return "読み取れない写真があります。"
        }
    }
}

/// Bounded payload inside the sealed box. No paths or IDs to resolve on import.
/// Version 1 stores one byte for page count, then a big-endian UInt32 byte
/// length and the original image bytes for each page in order.
enum BackupPages {
    static let maxPage = 16_000_000
    static let maxTotal = 40_000_000
    static let maxFile = maxTotal + 1_024
    static let countRange = 1...40

    static func read(_ url: URL, limit: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw BackupIssue.format }
        if let size = values.fileSize, size > limit { throw BackupIssue.size }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var bytes = Data()
        while let part = try handle.read(upToCount: min(1_048_576, limit - bytes.count + 1)), !part.isEmpty {
            guard part.count <= limit - bytes.count else { throw BackupIssue.size }
            bytes.append(part)
        }
        guard !bytes.isEmpty else { throw BackupIssue.format }
        return bytes
    }

    static func pack(_ urls: [URL], validate: (Data) throws -> Void) throws -> Data {
        guard countRange.contains(urls.count) else { throw BackupIssue.size }
        var bytes = Data([UInt8(urls.count)])
        var room = maxTotal
        for url in urls {
            try Task.checkCancellation()
            let page = try read(url, limit: min(room, maxPage))
            try validate(page)
            room -= page.count
            var length = UInt32(page.count).bigEndian
            withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
            bytes.append(page)
        }
        return bytes
    }

    static func unpack(_ payload: Data) throws -> [Data] {
        guard let count = payload.first, countRange.contains(Int(count)),
              payload.count <= maxTotal + 1 + 4 * Int(count) else { throw BackupIssue.format }
        var bytes = payload.dropFirst()
        var room = maxTotal
        var result: [Data] = []
        for _ in 0..<Int(count) {
            guard bytes.count >= 4 else { throw BackupIssue.format }
            let length = bytes.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            bytes = bytes.dropFirst(4)
            guard length > 0, length <= min(maxPage, room), length <= bytes.count else {
                throw BackupIssue.format
            }
            result.append(Data(bytes.prefix(length)))
            bytes = bytes.dropFirst(length)
            room -= length
        }
        guard bytes.isEmpty else { throw BackupIssue.format }
        return result
    }
}
