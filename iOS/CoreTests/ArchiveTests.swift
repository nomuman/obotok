import XCTest
@testable import ObotokLogic

final class ArchiveTests: XCTestCase {
    private var calendar: Calendar { ArchiveText.calendar }
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))!
    }

    private func reading(_ text: String, confidence: Float = 1) -> PageReading {
        let dates = text.components(separatedBy: .newlines).flatMap {
            ArchiveText.candidates(line: $0, confidence: confidence, takenAt: now, calendar: calendar)
        }
        return PageReading(text: text, tags: [], dates: dates)
    }

    private func sample(_ text: String, confidence: Float = 1) -> CaptureRecord {
        let parsed = reading(text, confidence: confidence)
        let id = UUID()
        let page = CapturePage(id: UUID(), recordID: id, format: "jpg", createdAt: now, text: text,
                               dates: parsed.dates, pending: false)
        return CaptureRecord(id: id, createdAt: now, pages: [page])
    }

    func testFullWidthJapaneseDateAndModelNumber() {
        let notice = sample("提出期限：２０２７年１月８日（金）")
        XCTAssertEqual(notice.dates.first?.source, notice.text)
        XCTAssertEqual(notice.dates.first?.label, "提出期限")
        XCTAssertNotNil(notice.automaticDate(now: now, calendar: calendar))
        XCTAssertTrue(sample("型番 A2027-01-08X").dates.isEmpty)
        XCTAssertTrue(sample("賞味期限 2027.02.29").dates.isEmpty)
        XCTAssertTrue(sample("製造日 令和元年3月4日").dates.isEmpty)
        XCTAssertEqual(sample("賞味期限 令和10年2月29日").dates.count, 1)
        let jan = sample("提出期限 1月8日")
        XCTAssertEqual(jan.dates.first.map { calendar.component(.year, from: $0.date) }, 2027)
        XCTAssertNil(jan.automaticDate(now: now, calendar: calendar))
    }

    func testDoNotInventSafetyOrReminder() {
        for text in ["消費期限 2027-01-31", "製造日 2027-01-31", "賞味期限 2027-01-31\n製造日 2026-12-20",
                     "賞味期限・消費期限 2027-01-31", "持参日 2027/01/04 雨天中止", "延期\n持参日 2027/01/04",
                     "提出期限 2027年1月5日 15:00", "裏面も参照\n提出期限 2027/01/04",
                     "提出期限 2026/11/30", "2027/02/02", "締切 2027/01/04 または 2027/01/05"] {
            XCTAssertNil(sample(text).automaticDate(now: now, calendar: calendar), text)
        }
        XCTAssertNil(sample("提出期限 2027.03.11", confidence: 0.5).automaticDate(now: now, calendar: calendar))
        XCTAssertEqual(sample("賞味期限 2027.03.11").category, .food)
        XCTAssertNotNil(sample("賞味期限 2027.03.11").automaticDate(now: now, calendar: calendar))
    }

    func testLearnOnlyForSamePreparation() {
        let dry = sample("洗って乾かす牛乳パック\n持参日 2027年1月8日")
        let freeze = sample("保冷剤\n持参日 2027年1月8日")
        XCTAssertEqual(dry.preparation, .dry)
        XCTAssertEqual(freeze.preparation, .freeze)
        XCTAssertNil(sample("牛乳パックを乾かす、保冷剤\n持参日 2027年1月8日").preparation)
        let lead = dry.suggestion(now: now, calendar: calendar)!
        XCTAssertEqual(calendar.component(.day, from: lead), 6)
        XCTAssertEqual(dry.remember(lead, calendar: calendar), LeadTime(days: 2, hour: 19, minute: 0))
        XCTAssertNil(dry.remember(now.addingTimeInterval(-86400 * 20), calendar: calendar))
    }

    func testNormalizationKeepsSimilarDigitsDistinct() {
        var item = sample("型番 ＡＢ－０７５")
        item.alias = "しんしつのやつ"
        let index = item.searchIndex
        XCTAssertTrue(ArchiveText.words("シンシツ　ab075").allSatisfy { index.contains($0) })
        XCTAssertFalse(index.contains("abo75"))
        XCTAssertEqual(item.category, .object)
    }

    private func temporaryDirectory() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testCrashResumeIdempotentImportAndLateOCR() async throws {
        let root = temporaryDirectory()
        let first = ArchiveDisk(root: root)
        _ = try await first.load()
        let id = UUID(), bytes = Data([1,2,3])
        let (_, before) = try await first.insert(bytes, format: "jpg", addingTo: nil, sourceID: id, at: now)
        let page = try XCTUnwrap(before.records.first?.pages.first)
        let second = ArchiveDisk(root: root)
        let restored = try await second.load()
        XCTAssertEqual(restored.records.first?.isProcessing, true)
        let original = try await second.data(page)
        XCTAssertEqual(original, bytes)
        let (_, repeated) = try await second.insert(bytes, format: "jpg", addingTo: nil, sourceID: id, at: now)
        XCTAssertEqual(repeated.records.count, 1)
        XCTAssertEqual(repeated.records.first?.pages.count, 1)
        _ = try await second.change(id, .alias("寝室"))
        _ = try await second.change(id, .pin)
        let processed = try await second.finish(page, reading: reading("型番 ABC"))
        XCTAssertEqual(processed.records.first?.title, "寝室")
        XCTAssertEqual(processed.records.first?.isPinned, true)
        let (_, added) = try await second.insert(Data([4]), format: "png", addingTo: id, sourceID: nil, at: now)
        XCTAssertEqual(added.records.count, 1)
        XCTAssertEqual(added.records.first?.pages.count, 2)
        _ = try await second.change(id, .delete)
        let stale = try await second.finish(added.records[0].pages[1], reading: reading("追加"))
        XCTAssertTrue(stale.records.isEmpty)
        let after = try await ArchiveDisk(root: root).load()
        XCTAssertTrue(after.records.isEmpty)
    }

    func testCorruptManifestDoesNotEraseNeighbors() async throws {
        let root = temporaryDirectory()
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (damaged, _) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        let (safe, _) = try await disk.insert(Data([2]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        let dir = root.appendingPathComponent(damaged.uuidString)
        try Data([0]).write(to: dir.appendingPathComponent("record.json"))
        let restored = try await ArchiveDisk(root: root).load()
        XCTAssertEqual(restored.records.map(\.id), [safe])
        XCTAssertEqual(restored.unreadableCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
    }

    func testInterruptedAppendIsRecoveredAndRetried() async throws {
        let root = temporaryDirectory()
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (id, _) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        let extra = UUID()
        try Data([2]).write(to: root.appendingPathComponent(id.uuidString).appendingPathComponent(extra.uuidString + ".jpg"))
        let reopened = ArchiveDisk(root: root)
        let state = try await reopened.load()
        let page = try XCTUnwrap(state.records.first?.pages.first { $0.id == extra })
        let failed = try await reopened.finish(page, reading: nil)
        XCTAssertTrue(failed.records.first?.pages.last?.failed == true)
        let retry = try await reopened.change(id, .retry)
        XCTAssertTrue(retry.records.first?.pages.last?.pending == true)
    }

    func testAutomaticNotificationIsOptInAndReevaluatedAfterNewPage() async throws {
        let root = temporaryDirectory()
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let initial = now
        let future = calendar.date(byAdding: .day, value: 14, to: initial)!
        let line = String(format: "持参日 %04d-%02d-%02d", calendar.component(.year, from: future),
                          calendar.component(.month, from: future), calendar.component(.day, from: future))
        let ordinary = reading("牛乳パックを洗う\n" + line)
        let (first, state) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: initial)
        let inactive = try await disk.finish(state.records[0].pages[0], reading: ordinary, now: now)
        XCTAssertNil(inactive.records[0].reminder)
        let manual = calendar.date(byAdding: .day, value: -3, to: future)!
        _ = try await disk.change(first, .reminder(manual, remember: true), now: now)
        _ = try await disk.setAuto(true, now: now)
        let (id, new) = try await disk.insert(Data([2]), format: "jpg", addingTo: nil, sourceID: nil, at: now.addingTimeInterval(1))
        let page = try XCTUnwrap(new.records.first { $0.id == id }?.pages.first)
        let learned = try await disk.finish(page, reading: ordinary, now: now)
        XCTAssertEqual(learned.records.first { $0.id == id }?.learnedLeadDays, 3)
        XCTAssertTrue(learned.records.first { $0.id == id }?.automatic == true)
        let (_, revised) = try await disk.insert(Data([3]), format: "jpg", addingTo: id, sourceID: nil, at: now.addingTimeInterval(1))
        XCTAssertNil(revised.records.first { $0.id == id }?.reminder)
        let reset = try await disk.change(first, .forget)
        XCTAssertNil(reset.records.first { $0.id == first }?.learnedLeadDays)
        let disabled = try await disk.setAuto(false)
        XCTAssertEqual(disabled.records.first { $0.id == first }?.reminder, manual)
    }

    func testRevisedNoticeBlocksOnlyMatchingClassInEitherOrder() async throws {
        for reversed in [false, true] {
            let disk = ArchiveDisk(root: temporaryDirectory())
            _ = try await disk.load()
            _ = try await disk.setAuto(true, now: now)
            let future = calendar.date(byAdding: .day, value: 20, to: now)!
            let line = String(format: "持参日 %04d-%02d-%02d", calendar.component(.year, from: future),
                              calendar.component(.month, from: future), calendar.component(.day, from: future))
            let pair = ["さくら組 遠足", "さくら組 遠足 延期"]
            let notices = ["すみれ組 遠足"] + (reversed ? Array(pair.reversed()) : pair)
            var latest: ArchiveSnapshot?
            for title in notices {
                let (id, shot) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: now.addingTimeInterval(1))
                let photo = try XCTUnwrap(shot.records.first { $0.id == id }?.pages.first)
                latest = try await disk.finish(photo, reading: reading(title + "\n" + line), now: now)
            }
            XCTAssertEqual(latest?.records.filter { $0.reminder != nil }.map(\.title), ["すみれ組 遠足"])
        }
    }

    func testDuplicateKeyMustNotDiscardDifferentPhoto() async throws {
        let disk = ArchiveDisk(root: temporaryDirectory())
        _ = try await disk.load()
        let id = UUID()
        _ = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: id, at: now)
        do {
            _ = try await disk.insert(Data([2]), format: "jpg", addingTo: nil, sourceID: id, at: now)
            XCTFail("must not retire mismatched incoming bytes")
        } catch ArchiveError.notReady {}
    }

    func testWidgetDatesRepresentDeadlinesNotEarlierAlerts() {
        let issued = sample("発行日 2026年12月26日")
        let made = sample("製造日 2026年12月26日")
        var action = sample("提出期限 2026年12月27日")
        action.reminder = now
        let dates = [issued, made, action].compactMap(\.widgetDeadline)
        XCTAssertEqual(dates.count, 1)
        XCTAssertEqual(dates.map { calendar.component(.day, from: $0) }, [27])
        action.isCompleted = true
        XCTAssertNil(action.widgetDeadline)
        XCTAssertNil(sample("提出期限 12月27日").widgetDeadline)
    }

    func testBadSettingsStillAllowCapture() async throws {
        let root = temporaryDirectory()
        let old = ArchiveDisk(root: root)
        _ = try await old.load()
        _ = try await old.insert(Data([5]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        try Data("bad preferences".utf8).write(to: root.appendingPathComponent("settings.json"))
        let disk = ArchiveDisk(root: root)
        let state = try await disk.load()
        XCTAssertTrue(state.settingsRecovered)
        XCTAssertNil(state.options.autoSince)
        let (_, fresh) = try await disk.insert(Data([8]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        XCTAssertEqual(fresh.records.count, 2)
    }

    func testRestoringPriorRevisionDoesNotChangeNotifications() async throws {
        let disk = ArchiveDisk(root: temporaryDirectory())
        _ = try await disk.load()
        _ = try await disk.setAuto(true, now: now)
        let (id, base) = try await disk.insert(Data([9]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        let page = try XCTUnwrap(base.records.first?.pages.first)
        let text = "さくら組 遠足\n持参日 2027年1月8日"
        let current = try await disk.finish(page, reading: reading(text), now: now)
        let initial = try XCTUnwrap(current.records.first?.reminder)
        let (copy, both) = try await disk.insert(Data([2]), format: "jpg", addingTo: nil,
                                                  sourceID: nil, at: now, isRestored: true)
        let second = try XCTUnwrap(both.records.first(where: { $0.id == copy })?.pages.first)
        let final = try await disk.finish(second, reading: reading(text + " 延期"), now: now)
        XCTAssertNil(final.records.first(where: { $0.id == copy })?.reminder)
        XCTAssertEqual(final.records.first(where: { $0.id == id })?.reminder, initial)
    }
}
