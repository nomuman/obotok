import XCTest
@testable import ObotokLogic

final class QRCodeTests: XCTestCase {
    func testWebLinksKeepTheirPathQueryAndFragment() throws {
        let address = "https://example.org/form?name=A%20B&step=2#entry"
        let code = try XCTUnwrap(QRCode(" \n" + address + "\r\n"))
        XCTAssertEqual(code.text, address)
        XCTAssertEqual(code.webURL?.absoluteString, address)
        XCTAssertEqual(QRCode("HTTP://example.org:8080")?.webURL?.port, 8080)
        XCTAssertEqual(QRCode("https://example.org/予定")?.webURL?.path, "/予定")
    }

    func testOtherPayloadsAreTextOnly() {
        XCTAssertNil(QRCode(" \n　"))
        for value in ["案内\n2階の受付へ", "案内 https://example.org", "https://example.org/\n別の行",
                      "mailto:info@example.org", "obotok://capture", "javascript:void(0)", "file:///tmp/",
                      "https:///path", "https://", "https://example.org@other.example", "https://%20/",
                      "https://example.org\\path", "https://example.org:99999", "https://example.org/a b"] {
            XCTAssertEqual(QRCode(value)?.text, value)
            XCTAssertNil(QRCode(value)?.webURL, value)
        }
    }

    func testCodesStayWithTheirPageAndOutOfRemindersAndOCR() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (id, first) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: .now)
        let front = try XCTUnwrap(first.records.first?.pages.first)
        _ = try await disk.finish(front, reading: PageReading(text: "表面", tags: [], dates: [], qrCodes: []))
        let (_, both) = try await disk.insert(Data([2]), format: "jpg", addingTo: id, sourceID: nil, at: .now)
        let back = try XCTUnwrap(both.records.first?.pages.last)
        let codes = ["https://example.org/form", "提出期限 2030年1月15日"].compactMap(QRCode.init)
        _ = try await disk.finish(back, reading: PageReading(text: "", tags: [], dates: [], qrCodes: codes))
        let reopened = try await ArchiveDisk(root: root).load()
        let record = try XCTUnwrap(reopened.records.first)
        XCTAssertEqual(record.pages.map(\.qrCodes), [[], codes])
        XCTAssertEqual(record.text, "表面\n")
        XCTAssertNil(record.deadlineCandidate)
        XCTAssertNil(record.reminder)
        XCTAssertFalse(record.searchIndex.contains("example"))
    }

    func testPageSavedBeforeQRSupportRemainsReadable() throws {
        let page = CapturePage(id: UUID(), recordID: UUID(), format: "jpg", createdAt: .now,
                               text: "お知らせ", pending: false)
        let data = try JSONEncoder().encode(page)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("qrCodes"))
        XCTAssertEqual(try JSONDecoder().decode(CapturePage.self, from: data), page)
    }
}
