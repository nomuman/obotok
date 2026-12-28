import Foundation

enum BackupIssue: LocalizedError {
    case size, format, authentication, unreadable

    var errorDescription: String? {
        switch self {
        case .size: return "通常は40ページ・合計40 MB・1枚16 MBまでです。16 MBを超える写真は1枚ずつ、41,943,040バイトまで書き出せます。"
        case .format: return "このファイルは開けません。Obotokで暗号化して書き出したファイルを選んでください。"
        case .authentication: return "復元キーが違うか、ファイルが破損しています。このファイルを書き出したときのキーか確認してください。"
        case .unreadable: return "開けない写真があります。元の記録は削除しないでください。"
        }
    }
}

struct BackupProgress {
    enum Status: Equatable {
        case saved(URL, verified: Bool)
        case replaced
    }

    private(set) var entries = [Int: Status]()

    mutating func invalidate(_ destination: URL) {
        let path = destination.standardizedFileURL.path
        for (id, entry) in entries {
            if case let .saved(previous, _) = entry,
               previous.standardizedFileURL.path.caseInsensitiveCompare(path) == .orderedSame {
                entries[id] = .replaced
            }
        }
    }

    mutating func record(_ id: Int, at destination: URL, verified: Bool) {
        invalidate(destination)
        entries[id] = .saved(destination, verified: verified)
    }
}

/// Bounded payload inside the sealed box. No paths or IDs to resolve on import.
/// Version 1 stores one byte for page count, then a big-endian UInt32 byte
/// length and the original image bytes for each page in order.
enum BackupPages {
    static let maxPage = 16_000_000
    static let maxTotal = 40_000_000
    static let maxFile = maxTotal + 1_024
    static let maxSingle = 40 * 1_024 * 1_024
    static let largeRange = (maxPage + 1)...maxSingle
    static let countRange = 1...40

    private static func fileSize(_ url: URL) throws -> Int? {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw BackupIssue.format }
        return values.fileSize
    }

    static func byteCount(_ url: URL) throws -> Int {
        guard let size = try fileSize(url), size > 0 else { throw BackupIssue.format }
        return size
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        let reportedSize = try fileSize(url) ?? 0
        guard reportedSize >= 0, reportedSize <= limit else { throw BackupIssue.size }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var bytes = Data()
        while let part = try handle.read(upToCount: min(1_048_576, limit - bytes.count + 1)), !part.isEmpty {
            try Task.checkCancellation()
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

    struct Part: Identifiable, Sendable {
        enum Kind: Sendable { case standard, large, original, unavailable }
        let pages: Range<Int>
        let kind: Kind
        var id: Int { pages.lowerBound }
        var title: String {
            pages.count == 1 ? "\(id + 1)ページ目" : "\(id + 1)〜\(pages.upperBound)ページ目"
        }
    }

    static func parts(for urls: [URL], supported: (URL) -> Bool) -> [Part] {
        let sizes = urls.map { try? byteCount($0) }
        return parts(sizes: sizes) { supported(urls[$0]) }
    }

    static func parts(sizes: [Int?], supported: (Int) -> Bool = { _ in true }) -> [Part] {
        var result = [Part]()
        var start = 0
        var room = maxTotal
        func finish(at end: Int) {
            if start < end { result.append(Part(pages: start..<end, kind: .standard)) }
            start = end
            room = maxTotal
        }
        for (index, size) in sizes.enumerated() {
            let kind: Part.Kind
            if let size, size > 0 {
                if size > maxSingle || !supported(index) { kind = .original }
                else if size > maxPage { kind = .large }
                else {
                    if index - start == countRange.upperBound || size > room { finish(at: index) }
                    room -= size
                    continue
                }
            } else {
                kind = .unavailable
            }
            finish(at: index)
            result.append(Part(pages: index..<(index + 1), kind: kind))
            start = index + 1
        }
        finish(at: sizes.count)
        return result
    }
}
