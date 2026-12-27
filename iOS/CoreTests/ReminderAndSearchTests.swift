import XCTest
@testable import ObotokLogic

final class ReminderAndSearchTests: XCTestCase {
    private let calendar = ArchiveText.calendar
    private var now: Date { calendar.date(from: DateComponents(year: 2030, month: 1, day: 2, hour: 10))! }
    private let bring = "持参日 2030年1月18日"
    private let submit = "提出期限 2030年1月18日"

    private func sample(_ pages: String..., confidence: Float = 1) -> CaptureRecord {
        let id = UUID()
        let photos = pages.map { text in
            let lines = text.components(separatedBy: "\n").map { (text: $0, confidence: confidence, box: CGRect.zero) }
            return CapturePage(id: UUID(), recordID: id, format: "jpg", createdAt: now, text: text,
                               dates: ArchiveText.recognizedDates(in: lines, takenAt: now, calendar: calendar),
                               pending: false)
        }
        return CaptureRecord(id: id, createdAt: now, pages: photos)
    }

    func testNegativeInstructionsBlockAutomaticActionsButKeepTheSource() {
        let records = [
            sample(bring + "\n牛乳パックは持参しないでください"),
            sample(bring, "注意事項\nお子様に持たせないでください"),
            sample(bring + "\n牛乳パックを洗って乾かす必要はありません"),
            sample(bring + "\n持ち込み禁止です"),
            sample(bring + "\n場合によっては持参"),
            sample(submit + "\n提出は任意です"),
            sample(submit + "\n提出しないでください"),
            sample(submit + "\nまたは翌週"),
            sample(submit + "\n必要ありません"),
            sample("返送期限 2030年1月18日\n返送しないでください"),
            sample("2030年1月18日 必着\n郵送を禁止します")
        ]
        for record in records {
            XCTAssertNil(record.automaticDate(now: now, calendar: calendar), record.text)
            XCTAssertNil(record.widgetDeadline, record.text)
            XCTAssertNil(record.bringTitle, record.text)
            XCTAssertNotNil(record.deadlineReference, record.text)
        }
    }

    func testSeparateAttendanceInstructionsDoNotCancelDeadlines() {
        for extra in ["欠席の場合はご連絡ください", "遅刻する場合は、担任までご連絡ください。",
                      "別紙を持参しないでください", "連絡は電話またはメールで"] {
            let record = sample(submit + "\n\n" + extra)
            XCTAssertNotNil(record.automaticDate(now: now, calendar: calendar), extra)
            XCTAssertNotNil(record.widgetDeadline, extra)
        }
        for extra in ["欠席の場合", "欠席の場合は提出しないでください", "不要です", "欠席の場合は連絡不要です",
                      "対象外の場合は不要", "雨天の場合はご連絡ください", "欠席の場合はご連絡ください。提出は任意です。"] {
            let record = sample(submit + "\n" + extra)
            XCTAssertNil(record.automaticDate(now: now, calendar: calendar), extra)
        }
    }

    func testLineBreaksCannotHideAConditionOrCancellation() {
        for body in ["持参は不\n要です", "持参する場\n合のみ", "持参しないで\nください", "水筒は持参\nしないでください"] {
            let item = sample(bring + "\n" + body)
            XCTAssertNil(item.automaticDate(now: now, calendar: calendar), body)
        }
    }

    func testWrappedInstructionsKeepTheirMeaning() {
        for (date, instruction) in [(bring, "牛乳パックは持参しないでください"), (bring, "持ち込み禁止です"),
                                    (submit, "提出は任意です"), (submit, "提出する必要はありません")] {
            for split in instruction.indices.dropFirst() {
                let item = sample("\(date)\n\(instruction[..<split])\n\(instruction[split...])")
                XCTAssertNil(item.automaticDate(now: now, calendar: calendar), item.text)
                XCTAssertNil(item.widgetDeadline, item.text)
                XCTAssertNotNil(item.deadlineReference, item.text)
            }
        }
    }

    func testLowConfidenceDoesNotScheduleEvenWhenTheDateWasReadCorrectly() {
        for confidence: Float in [0.3, 0.5, 0.89, 0.9, 1] {
            let item = sample(bring, confidence: confidence)
            XCTAssertEqual(item.automaticDate(now: now, calendar: calendar) != nil, confidence >= 0.9)
            XCTAssertEqual(item.widgetDeadline != nil, confidence >= 0.9)
            XCTAssertNotNil(item.deadlineReference)
        }
    }

    func testOnlyClearChangesLinkToTheSameActivity() throws {
        let original = sample("はるかぜ幼稚園 １年Ａ組 春の遠足\n" + bring)
        let key = try XCTUnwrap(original.noticeKey)
        for text in ["お知らせ\n1年A組 春の遠足を延期", "2030年1月18日 １年Ａ組 遠足 中止",
                     "1年A組 さよなら遠足を延期します", "1年A組 遠足 雨天のため中止",
                     "2030/01/18 1年A組 遠足 延期", "2030/1/8 1年A組 遠足 中止", "1年A組 遠足 延期\n欠席の場合はご連絡ください"] {
            let revision = sample(text)
            XCTAssertEqual(revision.noticeKey, key, text)
            XCTAssertTrue(original.sameNoticePeriod(as: revision), text)
        }
        for text in ["1年A組 遠足 延期なし", "1年A組 遠足 延期しません", "1年A組 遠足 中止ではありません",
                     "1年A組 遠足 雨天時は延期", "1年A組 遠足 雨天の場合は\n延期します",
                     "1年A組 遠足 雨天なら延期", "1年A組 遠足 中止の予定はありません",
                     "1年A組 遠足 雨天中止", "1年A組 遠足 雨天のときは中止", "1年A組 遠足 延期予定なし",
                     "1年A組 遠足 延期は\nありません", "1年A組 遠足 中止では\nありません",
                     "1年A組 遠足 雨天なら\n延期します", "1年A組 遠足 延期の可能\n性があります",
                     "1年A組 遠足 連絡先の変更", "1年A組 遠足 取消手続きの案内",
                     "1年A組 遠足 延期の可能性があります", "1年A組 遠足と運動会 延期",
                     "1年A組 1年B組 遠足 延期", "2年A組 遠足 延期", "1年B組 遠足 延期",
                     "1年A組 秋の遠足 延期", "あきかぜ幼稚園 1年A組 遠足 延期",
                     "1年A組 遠足 延期\n持参日 2029年1月18日"] {
            let other = sample(text)
            XCTAssertFalse(other.noticeKey == key && original.sameNoticePeriod(as: other), text)
        }
    }

    func testUnconfirmedPostponementPreservesOriginalReminderAfterReload() async throws {
        let original = "1年A組 遠足\n" + bring
        for notice in ["1年A組 遠足 雨天なら延期", "1年A組 遠足 延期は\nありません"] {
            for order in [[original, notice], [notice, original]] {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: root) }
                let disk = ArchiveDisk(root: root)
                _ = try await disk.load()
                _ = try await disk.setAuto(true, now: now)
                for text in order {
                    let (id, shot) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
                    let photo = try XCTUnwrap(shot.records.first { $0.id == id }?.pages.first)
                    let reading = PageReading(text: text, tags: [], dates: sample(text).dates)
                    _ = try await disk.finish(photo, reading: reading, now: now)
                }
                let state = try await ArchiveDisk(root: root).load()
                let alarms = state.records.filter { $0.automatic && $0.reminder != nil }
                XCTAssertEqual(alarms.map(\.text), [original], order.joined(separator: " / "))
            }
        }
    }

    func testWrappedModelIsLocatedWithoutJoiningUnrelatedLines() throws {
        for lines in ["型番 ＦＮ－\n５０２８Ｋ", "FN\n-5028K", "品番\nFN\n5028K", "MODEL: FN\n5028K", "型番 FN50\n28K"] {
            let record = sample("説明書", lines)
            XCTAssertTrue(record.searchIndex.matches(ArchiveText.words("ＦＮ－５０２８Ｋ"), filter: nil), lines)
            let match = try XCTUnwrap(record.matchingPage(for: "fn5028k"), lines)
            XCTAssertEqual(match.page.id, record.pages[1].id)
            XCTAssertEqual(match.line, lines.components(separatedBy: "\n").last)
            XCTAssertFalse(record.searchIndex.contains("fn5o28k"))
        }
        for (text, word) in [("型番 AB-075\n水筒", "075水筒"), ("AB\n075", "ab075"),
                             ("型番 AB-075\n500円", "075500"), ("AB-075\nAB-076", "075ab"),
                             ("型番 FN-\n\n5028K", "fn5028k"), ("型番 AB-075\n500", "075500")] {
            let item = sample(text)
            XCTAssertFalse(item.searchIndex.matches(ArchiveText.words(word), filter: nil), text)
            XCTAssertNil(item.matchingPage(for: word), text)
        }
    }

    func testLegacyAutomaticReminderAndManualOverrideSurviveReloadAsIntended() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let upcoming = Date().addingTimeInterval(86400)
        let past = Date().addingTimeInterval(-3600)
        let negative = bring + "\n牛乳パックは持参しないでください"
        var cases: [(CaptureRecord, Bool, Date, Date?)] = [
            (sample(negative), true, upcoming, nil),
            (sample("お知らせ\n" + negative), true, upcoming, nil),
            (sample("水筒持参のお知らせ\n" + negative), true, upcoming, upcoming),
            (sample("水筒の" + negative), true, upcoming, upcoming),
            (sample(negative, confidence: 0.5), true, upcoming, upcoming),
            (sample(negative), false, upcoming, upcoming),
            (sample(negative), true, past, past),
            (sample(bring, confidence: 0.3), true, upcoming, upcoming),
            (sample(bring + "\n牛乳パックを洗って乾かす"), true, upcoming, upcoming),
            (sample(bring + "\n持参は任意です"), true, upcoming, upcoming),
            (sample(bring + "\n水筒を持参\n牛乳パックは持参しないでください"), true, upcoming, upcoming)
        ]
        var originals = [UUID: Data]()
        let files = FileManager.default
        for index in cases.indices {
            var record = cases[index].0
            record.automatic = cases[index].1
            record.optedOut = !record.automatic
            record.reminder = cases[index].2
            let folder = root.appendingPathComponent(record.id.uuidString)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: ArchiveDisk.url(record.pages[0], in: root))
            let manifest = try JSONEncoder().encode(record)
            try manifest.write(to: folder.appendingPathComponent("record.json"))
            originals[record.id] = manifest
            cases[index].0 = record
        }
        let store = ArchiveDisk(root: root)
        let state = try await store.load()
        for (expected, _, _, time) in cases {
            let record = try XCTUnwrap(state.records.first { $0.id == expected.id })
            XCTAssertEqual(record.reminder, time, expected.text)
            let saved = root.appendingPathComponent(expected.id.uuidString).appendingPathComponent("record.json")
            XCTAssertEqual(try Data(contentsOf: saved), originals[expected.id])
        }
        let id = cases[0].0.id
        _ = try await store.change(id, .reminder(upcoming, remember: false))
        let fresh = try await ArchiveDisk(root: root).load()
        let changed = try XCTUnwrap(fresh.records.first { $0.id == id })
        XCTAssertEqual(changed.reminder, upcoming)
        XCTAssertFalse(changed.automatic)
    }
}
