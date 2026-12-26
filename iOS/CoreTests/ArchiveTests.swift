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

    func testDeadlinesKeepRemindersAndCalendarDaysDistinct() {
        var notice = sample("洗って乾かす牛乳パック\n持参日 2027年1月8日")
        notice.reminder = notice.suggestion(now: now, calendar: calendar)
        let other = sample("提出期限 2027年1月7日")
        let initial = DeadlineList([other, notice], now: now, calendar: calendar)
        XCTAssertEqual(initial.upcoming.map(\.id), [notice.id, other.id])
        let evening = calendar.date(from: DateComponents(year: 2027, month: 1, day: 7, hour: 22))!
        let afterAlarm = DeadlineList([notice, other], now: evening, calendar: calendar)
        XCTAssertEqual(afterAlarm.upcoming.map(\.id), [other.id, notice.id])
        XCTAssertTrue(afterAlarm.past.isEmpty)
    }

    func testDeadlineReviewDoesNotTurnUncertainDatesIntoPlans() {
        var multiple = sample("工作のお知らせ")
        let back = reading("持参日 2027年1月8日\n予備日 2027年1月9日")
        let page = CapturePage(id: UUID(), recordID: multiple.id, format: "jpg", createdAt: now,
                               text: back.text, dates: back.dates, pending: false)
        multiple.pages.append(page)
        let uncertain = [multiple, sample("締切 1月8日"), sample("提出期限 2027年1月8日", confidence: 0.5)]
        var done = sample("提出期限 2027年1月8日")
        done.isCompleted = true
        let others = [done, sample("発行日 2027年1月8日"), sample("製造日 2027年1月8日"), sample("型番 FN-5028K")]
        let list = DeadlineList(uncertain + others, now: now, calendar: calendar)
        XCTAssertEqual(list.review.map(\.id), uncertain.map(\.id))
        XCTAssertEqual(multiple.deadlineReference?.page.id, page.id)
        XCTAssertEqual(multiple.deadlineReference?.date.source, "持参日 2027年1月8日")
        XCTAssertTrue(list.upcoming.isEmpty && list.past.isEmpty)
        XCTAssertTrue(list.review.allSatisfy { $0.reminder == nil && $0.widgetDeadline == nil })
    }

    func testSeparatedDateHeadingIsOnlyASignalToCheckThePhoto() {
        let split = sample("工作の日\n持参日\n2027年1月15日（金）")
        let unrelated = [sample("製造日\n2027年1月15日"), sample("受付開始\n2027年1月15日")]
        let list = DeadlineList(unrelated + [split], now: now, calendar: calendar)
        XCTAssertEqual(list.review.map(\.id), [split.id])
        XCTAssertTrue(list.upcoming.isEmpty && list.past.isEmpty)
        XCTAssertEqual(split.deadlineReference?.date.source, "2027年1月15日（金）")
        XCTAssertNil(split.deadlineCandidate)
        XCTAssertNil(split.automaticDate(now: now, calendar: calendar))
        XCTAssertNil(split.widgetDeadline)
    }

    func testSplitHeadingCannotBorrowAnUnrelatedDate() {
        let mixed = sample("発行日\n2026年12月24日\n持参日：\n2027年1月8日（金）")
        XCTAssertEqual(mixed.deadlineReference?.date.source, "2027年1月8日（金）")
        let unrelated = [
            sample("持参日\n未定\n実施日 2027年1月8日"),
            sample("持ち物\n水筒\n発行日\n2026年12月24日"),
            sample("持参日\n実施日 2027年1月8日")
        ]
        XCTAssertTrue(DeadlineList(unrelated, now: now, calendar: calendar).isEmpty)
    }

    func testDeadlineReferencePrefersAnExplicitLabelOnTheRightPage() {
        var record = sample("持参日\n2027年1月9日")
        let back = reading("発行日 2026年12月25日\n提出期限 2027年1月5日")
        let page = CapturePage(id: UUID(), recordID: record.id, format: "jpg", createdAt: now,
                               text: back.text, dates: back.dates, pending: false)
        record.pages.append(page)
        XCTAssertEqual(record.deadlineReference?.page.id, page.id)
        XCTAssertEqual(record.deadlineReference?.date.source, "提出期限 2027年1月5日")
        XCTAssertNil(record.deadlineCandidate)
        XCTAssertNil(record.suggestion(now: now, calendar: calendar))
    }

    func testDeadlineListShowsOneEntryPerRecordAndKeepsManualAlarms() {
        var manual = sample("メモ")
        manual.reminder = now.addingTimeInterval(60)
        var changed = sample("提出期限 2027年1月8日")
        changed.superseded = true
        changed.reminder = now.addingTimeInterval(3600)
        let old = sample("持参日 2026年1月8日")
        let recent = sample("持参日 2026年12月25日")
        let list = DeadlineList([old, recent, changed, manual], now: now, calendar: calendar)
        XCTAssertEqual(list.upcoming.map(\.id), [manual.id, changed.id])
        XCTAssertTrue(list.review.isEmpty)
        XCTAssertEqual(list.past.map(\.id), [recent.id, old.id])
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
        let (copy, both) = try await disk.restore([(Data([2]), "jpg")], at: now)
        let second = try XCTUnwrap(both.records.first(where: { $0.id == copy })?.pages.first)
        let final = try await disk.finish(second, reading: reading(text + " 延期"), now: now)
        XCTAssertNil(final.records.first(where: { $0.id == copy })?.reminder)
        XCTAssertEqual(final.records.first(where: { $0.id == id })?.reminder, initial)
    }

    func testRestoreIsAtomicAndKeepsOrder() async throws {
        let root = temporaryDirectory()
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (original, _) = try await disk.insert(Data([8]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        do {
            _ = try await disk.restore([(Data([1]), "png"), (Data(), "jpg")], at: now)
            XCTFail("Partial restore was accepted")
        } catch ArchiveError.unsupportedImage {}
        let remaining = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(remaining, [original.uuidString])
        let pages = [(Data([1, 2]), "png"), (Data([3]), "jpg")]
        let (copy, _) = try await disk.restore(pages, at: now)
        let reopened = ArchiveDisk(root: root)
        let after = try await reopened.load()
        XCTAssertEqual(Set(after.records.map(\.id)), [original, copy])
        let record = try XCTUnwrap(after.records.first { $0.id == copy })
        XCTAssertEqual(record.pages.map(\.format), ["png", "jpg"])
        XCTAssertTrue(record.optedOut && record.restoredCopy == true && record.isProcessing)
        for (page, expected) in zip(record.pages, pages) {
            let actual = try await reopened.data(page)
            XCTAssertEqual(actual, expected.0)
        }
    }

    func testIncompleteRestoreIsNeverRecoveredAsANormalPhoto() async throws {
        let root = temporaryDirectory()
        let partial = root.appendingPathComponent(".restore-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        try Data([9]).write(to: partial.appendingPathComponent(UUID().uuidString + ".jpg"))
        let state = try await ArchiveDisk(root: root).load()
        XCTAssertTrue(state.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
    }

    func testDateSearchAcrossFormatsAndPages() {
        var record = sample("提出期限 2027年1月8日")
        for query in ["2027/1/8", "２０２７－０１－０８", "1/8", "01月08日", "2027年1月8日", "令和9年1月8日"] {
            XCTAssertTrue(ArchiveText.words(query).allSatisfy(record.searchIndex.contains), query)
        }
        record.pages.append(CapturePage(id: UUID(), recordID: record.id, format: "jpg",
                                        createdAt: now, text: "午後", pending: false))
        XCTAssertFalse(record.searchIndex.contains("8日午後"))
    }

    func testSplitTableCellsArePairedByRowAndNeverTriggerAnAlarm() {
        let food: [ArchiveText.Line] = [
            ("賞味期限", 1, CGRect(x: 0.17, y: 0.65, width: 0.07, height: 0.03)),
            ("2027.09.18", 1, CGRect(x: 0.45, y: 0.665, width: 0.14, height: 0.03)),
            ("2027.06.17", 1, CGRect(x: 0.45, y: 0.575, width: 0.14, height: 0.03)),
            ("製造日", 1, CGRect(x: 0.17, y: 0.56, width: 0.05, height: 0.03))
        ]
        let dates = ArchiveText.recognizedDates(in: food, takenAt: now, calendar: calendar)
        XCTAssertEqual(dates.map(\.label), ["賞味期限", "製造日"])
        XCTAssertEqual(dates.first?.source, "賞味期限 2027.09.18")
        XCTAssertTrue(dates.allSatisfy { !$0.confident })
        var record = sample("賞味期限\n2027.09.18")
        record.pages[0].dates = Array(dates.prefix(1))
        XCTAssertNil(record.widgetDeadline)
        XCTAssertNil(record.automaticDate(now: now, calendar: calendar))

        var ambiguous = food
        ambiguous.append(("消費期限", 1, CGRect(x: 0.26, y: 0.66, width: 0.07, height: 0.03)))
        XCTAssertEqual(ArchiveText.recognizedDates(in: ambiguous, takenAt: now, calendar: calendar).first?.label, "日付")
        let differentRows = [food[0], food[2]]
        XCTAssertEqual(ArchiveText.recognizedDates(in: differentRows, takenAt: now, calendar: calendar).first?.label, "日付")
        let sameLine: [ArchiveText.Line] = [("提出期限 2027/1/8", 1, .zero)]
        XCTAssertEqual(ArchiveText.recognizedDates(in: sameLine, takenAt: now, calendar: calendar).first?.confident, true)
    }

    func testMonthDaySearchDoesNotMatchNovemberForJanuary() {
        var record = sample("提出期限 2027年11月8日")
        let query = "1/8"
        XCTAssertFalse(ArchiveText.words(query).allSatisfy(record.searchIndex.contains))
        let back = reading("返送期限 2027-01-08")
        let page = CapturePage(id: UUID(), recordID: record.id, format: "png", createdAt: now,
                               text: back.text, dates: back.dates, pending: false)
        record.pages.append(page)
        XCTAssertEqual(record.matchingPage(for: query)?.page.id, page.id)
        XCTAssertEqual(record.matchingPage(for: query)?.line, back.text)
    }

    func testDeadlineLabelOverlapAndAmbiguity() {
        for label in ["提出締切", "提出〆切", "返送締切"] {
            let record = sample(label + " 2027年1月8日")
            XCTAssertNotNil(record.automaticDate(now: now, calendar: calendar), label)
        }
        for text in ["発行日・提出締切 2027年1月8日", "提出期限 2027年1月8日〜10日",
                     "提出期限 2027年1月8日～10日", "提出期限 2027年1月8日-10日",
                     "提出期限 2027年1月8日(金) ※中止", "提出期限 2027年1月8日 14時"] {
            XCTAssertNil(sample(text).automaticDate(now: now, calendar: calendar), text)
        }
    }

    func testSearchFindsTheRelevantPageAndLine() {
        var record = sample("お知らせ\nさくら組")
        let page = CapturePage(id: UUID(), recordID: record.id, format: "jpg", createdAt: now,
                               text: "さくら組\n水筒とタオルを用意", pending: false)
        record.pages.append(page)
        let match = record.matchingPage(for: "さくら組　たおる")
        XCTAssertEqual(match?.page.id, page.id)
        XCTAssertEqual(match?.line, "水筒とタオルを用意")
        XCTAssertNil(record.matchingPage(for: ""))
        XCTAssertNil(record.matchingPage(for: "歯ブラシ"))
    }

    func testManualAlarmSurvivesRevisionButWidgetDropsOldDeadline() async throws {
        let root = temporaryDirectory()
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (id, start) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        _ = try await disk.finish(start.records[0].pages[0], reading: reading("さくら組 遠足\n持参日 2027/1/8"), now: now)
        let manual = now.addingTimeInterval(3600)
        _ = try await disk.change(id, .reminder(manual, remember: false), now: now)
        let (other, added) = try await disk.insert(Data([2]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        let notice = try XCTUnwrap(added.records.first { $0.id == other }?.pages.first)
        _ = try await disk.finish(notice, reading: reading("さくら組 遠足 中止"), now: now)
        let reloaded = try await ArchiveDisk(root: root).load()
        let original = try XCTUnwrap(reloaded.records.first { $0.id == id })
        XCTAssertEqual(original.reminder, manual)
        XCTAssertNil(original.widgetDeadline)
        XCTAssertNil(original.deadlineCandidate)
        XCTAssertNil(original.suggestion(now: now, calendar: calendar))
    }

    func testPriorYearRevisionDoesNotSilenceTheNextEvent() async throws {
        let disk = ArchiveDisk(root: temporaryDirectory())
        _ = try await disk.load()
        _ = try await disk.setAuto(true, now: now)
        let (_, first) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        _ = try await disk.finish(first.records[0].pages[0], reading: reading("さくら組 遠足 延期\n持参日 2026/1/8"), now: now)
        let (id, second) = try await disk.insert(Data([2]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        let page = try XCTUnwrap(second.records.first { $0.id == id }?.pages.first)
        let state = try await disk.finish(page, reading: reading("さくら組 遠足\n持参日 2027/1/8"), now: now)
        XCTAssertNotNil(state.records.first { $0.id == id }?.reminder)
    }
}
