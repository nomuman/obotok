import UIKit
import UserNotifications
import XCTest
@testable import Obotok

final class ArchiveStoreChecks: XCTestCase {
    @MainActor
    private func makeStore(at root: URL, center: TestReminderCenter) async throws -> (ArchiveStore, UUID) {
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (id, snapshot) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: .now)
        let page = try XCTUnwrap(snapshot.records.first?.pages.first)
        _ = try await disk.finish(page, reading: PageReading(text: "テスト", tags: [], dates: []))
        let store = ArchiveStore(disk: disk, center: center)
        await store.start()
        return (store, id)
    }

    @MainActor
    func testNewerReminderWinsWhileWaitingForPermission() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = TestReminderCenter()
        let (store, id) = try await makeStore(at: root, center: center)
        let earlier = Date.now.addingTimeInterval(3600)
        let replacement = earlier.addingTimeInterval(600)
        center.beforeAuthorization = { await store.setReminder(replacement, for: id) }
        await store.setReminder(earlier, for: id)
        XCTAssertEqual(store.record(id)?.reminder, replacement)
        let reopened = try await ArchiveDisk(root: root).load()
        XCTAssertEqual(reopened.records.first?.reminder, replacement)
        XCTAssertNil(store.errorMessage)
    }

    @MainActor
    func testCancellationAndCompletionSupersedePendingPermission() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = TestReminderCenter()
        let (store, id) = try await makeStore(at: root, center: center)
        let date = Date.now.addingTimeInterval(3600)
        await store.setReminder(date, for: id)
        center.beforeAuthorization = { await store.setReminder(nil, for: id) }
        await store.setReminder(date.addingTimeInterval(60), for: id)
        XCTAssertNil(store.record(id)?.reminder)
        XCTAssertFalse(store.scheduled.contains(id))

        center.beforeAuthorization = { store.toggleCompleted(id) }
        await store.setReminder(date, for: id)
        await store.finishEdits()
        XCTAssertNil(store.record(id)?.reminder)
        XCTAssertEqual(store.record(id)?.isCompleted, true)
        XCTAssertFalse(store.scheduled.contains(id))
        XCTAssertNil(store.errorMessage)
        let reopened = try await ArchiveDisk(root: root).load()
        XCTAssertEqual(reopened.records, store.records)
    }

    @MainActor
    func testDeletingWhileWaitingForPermissionDropsObsoleteResult() async throws {
        for granted in [true, false] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let center = TestReminderCenter()
            let (store, id) = try await makeStore(at: root, center: center)
            center.granted = granted
            center.beforeAuthorization = { await store.delete(id) }
            await store.setReminder(Date.now.addingTimeInterval(3600), for: id)
            XCTAssertNil(store.errorMessage)
            XCTAssertNil(store.record(id))
            XCTAssertTrue(center.requests.isEmpty)
            XCTAssertTrue(store.scheduled.isEmpty)
        }
    }

    @MainActor
    func testDeletionWhileAddingCancelsEvenBeforeNewRequestIsVisible() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = TestReminderCenter()
        let (store, id) = try await makeStore(at: root, center: center)
        let key = "obotok." + id.uuidString
        center.delivered = [key, "unrelated"]
        let checked = expectation(description: "The scheduler reconciles after a delayed add")
        center.beforeAdd = {
            await store.delete(id)
            center.staleRead = { checked.fulfill() }
        }
        await store.setReminder(Date.now.addingTimeInterval(3600), for: id)
        await fulfillment(of: [checked], timeout: 5)
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.record(id))
        XCTAssertNil(center.requests[key])
        XCTAssertEqual(center.delivered, ["unrelated"])
        XCTAssertFalse(store.scheduled.contains(id))
    }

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
        let store = ArchiveStore(disk: disk, center: TestReminderCenter())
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
        let store = ArchiveStore(disk: disk, center: TestReminderCenter())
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
        let store = ArchiveStore(disk: disk, center: TestReminderCenter())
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
        let store = ArchiveStore(disk: disk, center: TestReminderCenter())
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

    @MainActor
    private func waitForAlarms(_ store: ArchiveStore, ids: Set<UUID>) async throws {
        for _ in 0..<200 where store.scheduled != ids {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.scheduled, ids)
    }

    @MainActor
    func testPageTimersAndRepliesCoexistWithRecordReminderAndSurviveRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = TestReminderCenter()
        let (store, id) = try await makeStore(at: root, center: center)
        let page = try XCTUnwrap(store.record(id)?.pages.first)
        let timer = RecipeTimer(seconds: 120, step: "写真にある手順", next: nil, now: .now)
        let check = ReplyCheck(due: Date.now.addingTimeInterval(240))
        let regular = Date.now.addingTimeInterval(3600)
        await store.setReminder(regular, for: id)
        store.updateTools(page, notify: true) { $0.timer = timer }
        store.updateTools(page, notify: true) { $0.reply = check }
        await store.finishEdits()
        try await waitForAlarms(store, ids: [id, timer.id, check.id])
        XCTAssertEqual(center.requests.count, 3)
        let key = "obotok." + id.uuidString
        XCTAssertEqual(center.requests[key]?.content.body, "予約した時刻です。写真を確認してください。")
        XCTAssertEqual(center.requests[key + "." + timer.id.uuidString]?.content.body, "タイマーが終了しました。")
        XCTAssertEqual(center.requests[key + "." + check.id.uuidString]?.content.body, "返事が届いたか確認する時間です。")
        for request in center.requests.values {
            XCTAssertEqual(request.content.userInfo["id"] as? String, id.uuidString)
            XCTAssertFalse(request.content.body.contains(timer.step))
            let isMain = request.identifier == key
            XCTAssertEqual(request.content.userInfo["page"] as? String, isMain ? nil : page.id.uuidString)
        }
        let second = ArchiveStore(disk: ArchiveDisk(root: root), center: center)
        await second.start()
        try await waitForAlarms(second, ids: [id, timer.id, check.id])
        second.updateTools(page) { $0.timer?.toggle(at: .now) }
        await second.finishEdits()
        try await waitForAlarms(second, ids: [id, check.id])
        second.updateTools(page) { $0.reply?.answer = .received }
        await second.finishEdits()
        try await waitForAlarms(second, ids: [id])
        XCTAssertEqual(second.record(id)?.reminder, regular)
        second.updateTools(page, notify: true) { $0.timer?.toggle(at: .now) }
        await second.finishEdits()
        try await waitForAlarms(second, ids: [id, timer.id])
        second.toggleCompleted(id)
        await second.finishEdits()
        try await waitForAlarms(second, ids: [])
        XCTAssertTrue(center.requests.isEmpty)
        XCTAssertNil(second.record(id)?.pages.first?.tools?.timer)
        XCTAssertEqual(second.record(id)?.pages.first?.tools?.reply?.answer, .received)
    }

    @MainActor
    func testDeniedTimerContinuesInAppAndDeletionRemovesItsAlerts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = TestReminderCenter()
        center.granted = false
        let (store, id) = try await makeStore(at: root, center: center)
        let page = try XCTUnwrap(store.record(id)?.pages.first)
        let timer = RecipeTimer(seconds: 300, step: "加熱", next: nil, now: .now)
        store.updateTools(page, notify: true) { $0.timer = timer }
        await store.finishEdits()
        for _ in 0..<200 where store.schedulingIssue == nil { try await Task.sleep(for: .milliseconds(10)) }
        guard case .notAllowed = store.schedulingIssue else { return XCTFail("Missing notification status") }
        XCTAssertEqual(store.record(id)?.pages.first?.tools?.timer, timer)
        XCTAssertTrue(store.scheduled.isEmpty)
        XCTAssertTrue(center.requests.isEmpty)
        center.granted = true
        await store.start()
        try await waitForAlarms(store, ids: [timer.id])
        center.delivered = Set(center.requests.keys).union(["unrelated"])
        await store.delete(id)
        try await waitForAlarms(store, ids: [])
        XCTAssertTrue(center.requests.isEmpty)
        XCTAssertEqual(center.delivered, ["unrelated"])
    }
}

@MainActor
private final class TestReminderCenter: ReminderCenter {
    var requests = [String: UNNotificationRequest]()
    var delivered = Set<String>()
    var granted = true
    var beforeAuthorization: (@MainActor () async -> Void)?
    var beforeAdd: (@MainActor () async -> Void)?
    var staleRead: (@MainActor () -> Void)?

    func requestAccess() async throws -> Bool {
        let action = beforeAuthorization
        beforeAuthorization = nil
        await action?()
        return granted
    }

    func authorization() async -> UNAuthorizationStatus { granted ? .authorized : .denied }

    func pending() async -> [UNNotificationRequest] {
        if let staleRead {
            self.staleRead = nil
            staleRead()
            return []
        }
        return Array(requests.values)
    }

    func add(_ request: UNNotificationRequest) async throws {
        let action = beforeAdd
        beforeAdd = nil
        await action?()
        requests[request.identifier] = request
    }

    func removePending(_ identifiers: [String]) {
        for id in identifiers { requests[id] = nil }
    }

    func removeDelivered(_ identifiers: [String]) { delivered.subtract(identifiers) }
}
