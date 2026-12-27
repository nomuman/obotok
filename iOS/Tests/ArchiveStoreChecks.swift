import UIKit
import XCTest
@testable import Obotok

final class ArchiveStoreChecks: XCTestCase {
    @MainActor
    func testPagePreviewsRespectSizeAndDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 160)).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 240, height: 160))
        }
        let (id, state) = try await disk.insert(image, format: "png", addingTo: nil, sourceID: nil, at: .now)
        let page = try XCTUnwrap(state.records.first?.pages.first)
        _ = try await disk.finish(page, reading: PageReading(text: "", tags: [], dates: []))
        let store = ArchiveStore(disk: disk)
        await store.start()
        let small = await store.thumbnail(for: page, pixels: 60)
        let large = await store.thumbnail(for: page, pixels: 144)
        XCTAssertEqual(small?.cgImage?.width, 60)
        XCTAssertEqual(large?.cgImage?.width, 144)
        let revisited = await store.thumbnail(for: page, pixels: 60)
        XCTAssertEqual(revisited?.cgImage?.width, 60)
        await store.delete(id)
        let afterDeletion = await store.thumbnail(for: page, pixels: 60)
        XCTAssertNil(afterDeletion)
    }

    @MainActor
    func testFailedWriteRestoresOnlyFailedRecordAndItsSearchIndex() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let unavailable = UUID()
        let other = UUID()
        for id in [unavailable, other] {
            let (_, snapshot) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: id, at: .now)
            let page = try XCTUnwrap(snapshot.records.first(where: { $0.id == id })?.pages.first)
            _ = try await disk.finish(page, reading: PageReading(text: "型番 CD-321", tags: [], dates: []))
        }
        let store = ArchiveStore(disk: disk)
        await store.start()
        var confirmations = [ArchiveStore.Confirmation]()
        let observer = store.confirmations.sink { confirmations.append($0) }
        defer { observer.cancel() }
        let folder = root.appendingPathComponent(unavailable.uuidString)
        let held = root.appendingPathComponent("held")
        try FileManager.default.moveItem(at: folder, to: held)
        store.setAlias("書斎", for: unavailable)
        store.toggleCompleted(unavailable)
        store.togglePin(other)
        XCTAssertEqual(store.search("書斎").first?.isCompleted, true)
        XCTAssertEqual(store.record(other)?.isPinned, true)
        await store.finishEdits()
        XCTAssertEqual(confirmations, [.pinned])
        XCTAssertNotNil(store.errorMessage)
        XCTAssertTrue(store.search("書斎").isEmpty)
        XCTAssertEqual(store.record(unavailable)?.isCompleted, false)
        XCTAssertEqual(store.record(other)?.isPinned, true)
        try FileManager.default.moveItem(at: held, to: folder)
        store.errorMessage = nil
        store.setAlias("居間", for: unavailable)
        await store.finishEdits()
        let reopened = try await ArchiveDisk(root: root).load()
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(reopened.records, store.records)
        XCTAssertEqual(store.search("居間").map(\.id), [unavailable])
    }

    @MainActor
    func testDeletingAfterRapidEditsLeavesNoRecordOrSearchResult() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (id, snapshot) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: .now)
        let page = try XCTUnwrap(snapshot.records.first?.pages.first)
        _ = try await disk.finish(page, reading: PageReading(text: "取扱説明書", tags: [], dates: []))
        let store = ArchiveStore(disk: disk)
        await store.start()
        store.setAlias("空調", for: id)
        store.togglePin(id)
        store.toggleCompleted(id)
        XCTAssertTrue(store.search("空調").first?.isCompleted == true)
        await store.delete(id)
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.record(id))
        XCTAssertTrue(store.search("空調").isEmpty)
        let reopened = try await ArchiveDisk(root: root).load()
        XCTAssertTrue(reopened.records.isEmpty)
        XCTAssertNil(reopened.index[id])
    }

    @MainActor
    func testEditsAreImmediatelySearchableAndLastTapWins() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (id, snapshot) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: .now)
        let page = try XCTUnwrap(snapshot.records.first?.pages.first)
        _ = try await disk.finish(page, reading: PageReading(text: "型番 AB-100", tags: [], dates: []))
        let store = ArchiveStore(disk: disk)
        await store.start()
        var confirmations = [ArchiveStore.Confirmation]()
        let observer = store.confirmations.sink { confirmations.append($0) }
        defer { observer.cancel() }

        store.togglePin(id)
        XCTAssertEqual(store.record(id)?.isPinned, true)
        store.setAlias("  冬の準備  ", for: id)
        store.setCategory(.school, for: id)
        XCTAssertEqual(store.search("冬の準備", filter: .category(.school)).first?.title, "冬の準備")
        store.togglePin(id)
        store.toggleCompleted(id)
        XCTAssertEqual(store.record(id)?.isCompleted, true)
        XCTAssertEqual(store.record(id)?.isPinned, false)
        XCTAssertEqual(store.savedRecords.first?.alias, "")
        store.setAlias("寝室", for: id)
        store.setCategory(nil, for: id)
        XCTAssertTrue(store.search("冬の準備").isEmpty)
        XCTAssertEqual(store.search("寝室", filter: .category(.object)).map(\.id), [id])

        XCTAssertTrue(confirmations.isEmpty)
        await store.finishEdits()
        XCTAssertEqual(confirmations, [.completed])
        let reopened = try await ArchiveDisk(root: root).load()
        XCTAssertEqual(reopened.records, store.records)
        XCTAssertEqual(reopened.records.first?.alias, "寝室")
        XCTAssertEqual(reopened.records.first?.isPinned, false)
        XCTAssertEqual(reopened.records.first?.isCompleted, true)
        XCTAssertNil(store.errorMessage)
    }
}
