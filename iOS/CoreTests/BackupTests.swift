import XCTest
@testable import ObotokLogic

final class BackupTests: XCTestCase {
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
}
