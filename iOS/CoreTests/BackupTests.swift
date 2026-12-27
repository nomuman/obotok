import XCTest
@testable import ObotokLogic

final class BackupTests: XCTestCase {
    func testReplacingAnotherPartInvalidatesItsVerification() {
        var progress = BackupProgress()
        let first = URL(fileURLWithPath: "/one/Pages.obotok")
        let otherFolder = URL(fileURLWithPath: "/two/Pages.obotok")
        progress.record(0, at: first, verified: true)
        progress.record(40, at: otherFolder, verified: true)
        XCTAssertEqual(progress.entries[0], .saved(first, verified: true))
        let replacement = URL(fileURLWithPath: "/one/tmp/../pages.obotok")
        progress.record(80, at: replacement, verified: false)
        XCTAssertEqual(progress.entries[0], .replaced)
        XCTAssertEqual(progress.entries[40], .saved(otherFolder, verified: true))
        XCTAssertEqual(progress.entries[80], .saved(replacement, verified: false))
        progress.record(80, at: replacement, verified: true)
        progress.record(80, at: first, verified: false)
        XCTAssertEqual(progress.entries[80], .saved(first, verified: false))
        progress.invalidate(otherFolder)
        XCTAssertEqual(progress.entries[40], .replaced)
    }

    func testImageOrderAndBoundariesSurviveExport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pages = [Data([1, 2, 3]), Data(repeating: 44, count: 1_048_603), Data([5])]
        let urls = try pages.enumerated().map { index, data in
            let url = root.appendingPathComponent(String(index))
            try data.write(to: url)
            return url
        }
        var count = 0
        let payload = try BackupPages.pack(urls) { _ in count += 1 }
        XCTAssertEqual(count, 3)
        XCTAssertEqual(try BackupPages.unpack(payload), pages)
        XCTAssertThrowsError(try BackupPages.read(urls[1], limit: pages[1].count - 1))
        XCTAssertThrowsError(try BackupPages.pack(urls) { _ in throw BackupIssue.unreadable })
    }

    func testRejectPartialDocumentsAndTrailingBytes() {
        let page = Data([1,0,0,0,2,99,30])
        for end in 0..<page.count {
            XCTAssertThrowsError(try BackupPages.unpack(Data(page.prefix(end))))
        }
        XCTAssertThrowsError(try BackupPages.unpack(page + Data([0])))
        XCTAssertThrowsError(try BackupPages.unpack(Data([1,0,0,0,0])))
        XCTAssertThrowsError(try BackupPages.unpack(Data([1,255,255,255,255])))
    }

    func testEnforcePageCountBeforeOpeningFiles() {
        XCTAssertThrowsError(try BackupPages.pack([]) { _ in })
        XCTAssertThrowsError(try BackupPages.unpack(Data([0])))
        XCTAssertThrowsError(try BackupPages.pack(Array(repeating: URL(fileURLWithPath: "/"), count: 41)) { _ in }) {
            guard case BackupIssue.size = $0 else { return XCTFail("Expected page-count limit") }
        }
    }

    func testExportPartsKeepEveryPageAndRespectBothLimits() {
        let byCount = BackupPages.parts(sizes: Array(repeating: 1_000_000, count: 81))
        XCTAssertEqual(byCount.map(\.pages), [0..<40, 40..<80, 80..<81])
        XCTAssertTrue(byCount.allSatisfy { $0.kind == .standard })
        let total = BackupPages.parts(sizes: [16_000_000,16_000_000,8_000_000,1,16_000_000])
        XCTAssertEqual(total.map(\.pages), [0..<3, 3..<5])
        XCTAssertEqual(BackupPages.parts(sizes: [16_000_000,16_000_000,8_000_001]).map(\.pages), [0..<2, 2..<3])
        XCTAssertEqual(BackupPages.parts(sizes: [16_000_000]).first?.title, "1ページ目")
        XCTAssertEqual(total[0].title, "1〜3ページ目")
    }

    func testExportIsolatesLargeOrUnavailablePagesWithoutLosingNeighbors() {
        let sizes: [Int?] = [12,16_000_001,41_943_040,41_943_041,nil,0,42,13,9,77]
        let parts = BackupPages.parts(sizes: sizes) { $0 != 8 }
        XCTAssertEqual(parts.map(\.pages), [0..<1,1..<2,2..<3,3..<4,4..<5,5..<6,6..<8,8..<9,9..<10])
        XCTAssertEqual(parts.map(\.kind), [.standard,.large,.large,.original,.unavailable,.unavailable,
                                            .standard,.original,.standard])
        XCTAssertEqual(parts.flatMap(\.pages), Array(sizes.indices))
        XCTAssertTrue(BackupPages.parts(sizes: []).isEmpty)
    }

    func testVersionOneStillRefusesOversizePhotos() {
        var page = Data([1])
        var length = UInt32(16_000_001).bigEndian
        withUnsafeBytes(of: &length) { page.append(contentsOf: $0) }
        page.append(Data(repeating: 5, count: 16_000_001))
        XCTAssertThrowsError(try BackupPages.unpack(page))
        XCTAssertTrue(BackupPages.largeRange.contains(41_943_040))
        XCTAssertFalse(BackupPages.largeRange.contains(41_943_041))
    }

    func testSingleLargePhotoRestoreDoesNotRelaxMultiPageLimits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let large = Data(repeating: 42, count: 16_000_001)
        let (id, state) = try await disk.restore([(large, "jpg")], at: Date())
        let copy = try XCTUnwrap(state.records.first)
        XCTAssertTrue(copy.restoredCopy == true && copy.optedOut && copy.reminder == nil)
        let raw = try await disk.data(copy.pages[0])
        XCTAssertTrue(raw == large)
        do {
            _ = try await disk.restore([(Data([1]), "png"),(large, "jpg")], at: Date())
            XCTFail("A large page cannot be inserted into a multi-page backup")
        } catch BackupIssue.size {}
        do {
            _ = try await disk.restore([(Data(repeating: 11, count: 41_943_041), "jpg")], at: Date())
            XCTFail("Single image beyond the size limit")
        } catch BackupIssue.size {}
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(names, [id.uuidString])
    }
}
