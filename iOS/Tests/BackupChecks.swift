import CryptoKit
import Foundation
import ImageIO

enum BackupChecks {
    private enum Failure: Error { case grouping, changed, accepted, version }

    static func run() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = URL(fileURLWithPath: "webptest/fixtures/school.jpg")
        let last = URL(fileURLWithPath: "webptest/fixtures/food.jpg")
        let sample = try Data(contentsOf: first)
        try await readLegacy(sample, in: root)
        try await checkLegacyFormats(sample, in: root)
        let fortyOne = Array(repeating: first, count: 40) + [last]
        let split = SealedBackup.parts(for: fortyOne)
        guard split.map(\.pages) == [0..<40,40..<41] else { throw Failure.grouping }
        for part in split {
            try await roundTrip(Array(fortyOne[part.pages]), version: 1, in: root)
        }

        let standard = try image(sample, size: 16_000_000, in: root)
        let remainder = try image(sample, size: 8_000_000, in: root)
        let excess = try image(sample, size: 8_000_001, in: root)
        let large = try image(sample, size: 16_000_001, in: root)
        let maximum = try image(sample, size: 41_943_040, in: root)
        let oversized = try image(sample, size: 41_943_041, in: root)
        let broken = root.appendingPathComponent("broken.jpg")
        let missing = root.appendingPathComponent("missing.jpg")
        try Data([1,2,3]).write(to: broken)
        let mixed = [standard,standard,standard,large,maximum,oversized,broken,missing,last]
        let parts = SealedBackup.parts(for: mixed)
        guard parts.map(\.kind) == [.standard,.standard,.large,.large,.original,.original,.unavailable,.standard],
              parts.map(\.pages) == [0..<2,2..<3,3..<4,4..<5,5..<6,6..<7,7..<8,8..<9] else {
            throw Failure.grouping
        }
        try await roundTrip([standard], version: 1, in: root)
        try await roundTrip([standard,standard,remainder], version: 1, in: root)
        try await roundTrip([large], version: 2, in: root)
        try await roundTrip([maximum], version: 2, in: root)
        for batch in [[standard,large], [oversized], [standard,standard,excess]] {
            do {
                _ = try await SealedBackup.create(from: batch)
                throw Failure.accepted
            } catch BackupIssue.size {}
        }
        try await rejectInvalidFiles(in: root)
        print("Legacy, split and single-photo backups preserved original bytes through 40 MiB.")
    }

    private static func checkLegacyFormats(_ jpeg: Data, in root: URL) async throws {
        let supported = root.appendingPathComponent("supported.image")
        let unsupported = root.appendingPathComponent("unsupported.image")
        let bmp = Data([
            0x42,0x4d, 58,0,0,0, 0,0,0,0, 54,0,0,0,
            40,0,0,0, 1,0,0,0, 1,0,0,0, 1,0, 24,0,
            0,0,0,0, 4,0,0,0, 0,0,0,0, 0,0,0,0,
            0,0,0,0, 0,0,0,0, 0,0,255,0
        ])
        try jpeg.write(to: supported)
        try bmp.write(to: unsupported)
        guard let source = CGImageSourceCreateWithURL(unsupported as CFURL, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { throw Failure.changed }
        let parts = SealedBackup.parts(for: [supported, unsupported, supported])
        guard parts.map(\.kind) == [.standard, .original, .standard],
              parts.map(\.pages) == [0..<1, 1..<2, 2..<3] else { throw Failure.grouping }
        try await roundTrip([supported], version: 1, in: root)
        do {
            _ = try await SealedBackup.create(from: [unsupported])
            throw Failure.accepted
        } catch BackupIssue.unreadable {}
        do {
            try await readLegacy(bmp, in: root)
            throw Failure.accepted
        } catch BackupIssue.unreadable {}
        guard try Data(contentsOf: unsupported) == bmp else { throw Failure.changed }
    }

    private static func image(_ sample: Data, size: Int, in directory: URL) throws -> URL {
        guard sample.starts(with: [0xff,0xd8]), size >= sample.count + 4 else { throw Failure.changed }
        var data = Data(sample.prefix(2))
        var left = size - sample.count
        while left > 0 {
            let length = left > 60_004 ? 60_000 : left
            data.append(contentsOf: [0xff,0xef,UInt8((length - 2) >> 8),UInt8((length - 2) & 255)])
            data.append(Data(repeating: 0, count: length - 4))
            left -= length
        }
        data.append(sample.dropFirst(2))
        let url = directory.appendingPathComponent("\(size).jpg")
        try data.write(to: url)
        return url
    }

    private static func readLegacy(_ image: Data, in root: URL) async throws {
        let header = Data("Obotok/1\n".utf8)
        var payload = Data([1])
        var size = UInt32(image.count).bigEndian
        withUnsafeBytes(of: &size) { payload.append(contentsOf: $0) }
        payload.append(image)
        let key = SymmetricKey(size: .bits256)
        let box = try AES.GCM.seal(payload, using: key, authenticating: header)
        guard let packet = box.combined else { throw Failure.version }
        let file = root.appendingPathComponent("legacy.obotok")
        try (header + packet).write(to: file)
        let backup = try await SealedBackup.readFile(file)
        let recovery = key.withUnsafeBytes { Data($0).base64EncodedString() }
        guard try await backup.verify(recovery) == [image] else { throw Failure.changed }
    }

    private static func save(_ urls: [URL], version: Int, to url: URL) async throws -> String {
        let export = try await SealedBackup.create(from: urls)
        guard export.document.fileData.starts(with: Data("Obotok/\(version)\n".utf8)) else {
            throw Failure.version
        }
        try export.document.fileData.write(to: url)
        return export.recovery
    }

    private static func roundTrip(_ urls: [URL], version: Int, in root: URL) async throws {
        let file = root.appendingPathComponent(UUID().uuidString + ".obotok")
        let recovery = try await save(urls, version: version, to: file)
        let document = try await SealedBackup.readFile(file)
        if version == 2 {
            let unrelated = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
            do {
                _ = try await document.verify(unrelated)
                throw Failure.accepted
            } catch BackupIssue.authentication {}
        }
        let pages = try await document.verify(recovery)
        var photos = [(Data,String)]()
        for page in pages { photos.append((page, try await PageReader.format(of: page))) }
        let folder = root.appendingPathComponent(UUID().uuidString)
        let disk = ArchiveDisk(root: folder)
        _ = try await disk.load()
        _ = try await disk.restore(photos, at: .now)
        let reopened = try await ArchiveDisk(root: folder).load()
        guard reopened.records.count == 1, let record = reopened.records.first,
              record.pages.count == urls.count, record.restoredCopy == true,
              record.optedOut, record.reminder == nil else { throw Failure.changed }
        for (page, original) in zip(record.pages, urls) {
            let expected = try Data(contentsOf: original, options: .mappedIfSafe)
            let actual = try Data(contentsOf: ArchiveDisk.url(page, in: folder), options: .mappedIfSafe)
            guard expected == actual else { throw Failure.changed }
        }
    }

    private static func rejectInvalidFiles(in root: URL) async throws {
        for header in ["Obotok/1\n", "Obotok/2\n", "Other/1\n"] {
            let invalid = root.appendingPathComponent(UUID().uuidString + ".obotok")
            try Data(header.utf8).write(to: invalid)
            do {
                _ = try await SealedBackup.readFile(invalid)
                throw Failure.accepted
            } catch BackupIssue.format {}
        }
        let tooBig = root.appendingPathComponent("too-big.obotok")
        try Data(repeating: 0, count: 41_943_078).write(to: tooBig)
        do {
            _ = try await SealedBackup.readFile(tooBig)
            throw Failure.accepted
        } catch BackupIssue.size {}
    }
}
