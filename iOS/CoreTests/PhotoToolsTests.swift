import XCTest
@testable import ObotokLogic

final class PhotoToolsTests: XCTestCase {
    private let calendar = ArchiveText.calendar
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 8, day: 22, hour: 16, minute: 24))!
    }

    private func page(_ text: String, at date: Date? = nil, record: UUID = UUID()) -> CapturePage {
        let taken = date ?? now
        let dates = text.components(separatedBy: .newlines).flatMap {
            ArchiveText.candidates(line: $0, confidence: 1, takenAt: taken, calendar: calendar)
        }
        return CapturePage(id: UUID(), recordID: record, format: "jpg", createdAt: taken,
                           text: text, dates: dates, pending: false)
    }

    func testMatchingNotesRequiresANewerPhotoAndConsistentEvent() {
        let old = page("ひなた園\nさくら組\n秋のうんどう会", at: now.addingTimeInterval(-86400))
        let note = ReturnNote(topic: "運動会", message: "東門から入る")
        XCTAssertTrue(note.matches(old, to: page("ひなた園\nさくら組\n秋の運動会"), title: ""))
        XCTAssertFalse(note.matches(old, to: old, title: ""))
        for photo in ["ひなた園\nさくら組\n春の運動会", "あおぞら園\nさくら組\n秋の運動会",
                      "ひなた園\nひまわり組\n秋の運動会", "ひなた園\nさくら組\n遠足", "秋の運動会"] {
            XCTAssertFalse(note.matches(old, to: page(photo), title: ""))
        }
        XCTAssertEqual(ReturnNote.event(in: old.text), "運動会")
        let withPlace = page("ひなた園\n秋の運動会\n午前9時から園庭", at: now.addingTimeInterval(-86400))
        XCTAssertTrue(note.matches(withPlace, to: page("ひなた園\n秋の運動会\n会場は園庭です"), title: ""))
    }

    func testRecipeTimeRequiresCookingAndAnUnambiguousDuration() {
        let source = page("トマトのパスタ 2人分\n① パスタを７分ゆでる\n② ソースとよく和える\nレンジで1分30秒加熱\n冷やす 30秒")
        let steps = PhotoHints(page: source).steps
        XCTAssertEqual(steps.map(\.seconds), [420, 90, 30])
        XCTAssertEqual(steps.first?.next, "② ソースとよく和える")
        XCTAssertEqual(PhotoHints(page: page("水から7分ゆでる")).steps.first?.seconds, 420)
        XCTAssertTrue(PhotoHints(page: page("7分から8分ゆでる")).steps.isEmpty)
        for line in ["2人分", "バス 7分後", "徒歩7分", "12時30分", "ゆでる 3〜5分", "煮る 7分以上",
                     "レンジ 1.5分", "焼く 30秒後", "1時間20分煮る", "煮る 0秒"] {
            XCTAssertTrue(PhotoHints(page: page(line)).steps.isEmpty, line)
        }
    }

    func testTimerPausesSurvivesRelaunchAndStopsAtZero() throws {
        var timer = RecipeTimer(seconds: 420, step: "ゆでる", next: "和える", now: now)
        timer.toggle(at: now.addingTimeInterval(10.5))
        let saved = try JSONEncoder().encode(timer)
        timer = try JSONDecoder().decode(RecipeTimer.self, from: saved)
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(900)), 410)
        XCTAssertNil(timer.end)
        timer.toggle(at: now.addingTimeInterval(910))
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(1319)), 1)
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(1320)), 0)
        timer.toggle(at: now.addingTimeInterval(1400))
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(1500)), 0)
    }

    func testPackingUsesPreviousPhotoButStartsUnchecked() {
        let names = PhotoHints(page: page("お泊まり会　明日の持ち物\n体操着、歯みがきセット、水筒\n集合 8時")).items
        XCTAssertEqual(names, ["体操着", "歯みがきセット", "水筒"])
        var old = page("持ち物　体操着")
        let id = UUID()
        old.tools = PhotoTools(packing: [PackingItem(name: "体操着", nickname: "青い袋", photo: id, checked: true)])
        let list = PackingItem.suggested(names, from: [old])
        XCTAssertEqual(list.first?.photo, id)
        XCTAssertEqual(list.first?.label, "青い袋")
        XCTAssertEqual(list.last?.label, "水筒")
        XCTAssertFalse(list.contains(where: \.checked))
        var newer = page("体操着", at: now.addingTimeInterval(5))
        newer.tools = PhotoTools(packing: [PackingItem(name: "体操着", nickname: "赤い袋")])
        XCTAssertEqual(PackingItem.suggested(names, from: [old, newer]).first?.label, "赤い袋")
        XCTAssertEqual(PhotoHints(page: page("持ち物：上着・水筒・水筒\n注意　名前を記入")).items, ["上着", "水筒"])
        XCTAssertTrue(PhotoHints(page: page("持ち物は不要です\n教育活動のお知らせ")).items.isEmpty)
        XCTAssertEqual(PhotoHints(page: page("持ち物　体操着 歯みがきセット 水筒")).items, names)
    }

    func testTimetableSeparatesDaysAndMovesPastDepartedBuses() throws {
        let source = page("駅前行き　平日\n15時 06 31 48\n16時　10　28\n17時 04 32 54\n土日祝\n16:30 17:22")
        let tables = DepartureTable.read(source)
        let weekdays = try XCTUnwrap(tables.first)
        XCTAssertEqual(tables.map(\.title), ["平日", "土日祝"])
        XCTAssertEqual(weekdays.next(at: now).map(\.time), ["16:28", "17:04"])
        XCTAssertEqual(weekdays.next(at: now).map(\.wait), [4, 40])
        XCTAssertEqual(weekdays.next(at: now.addingTimeInterval(300)).map(\.wait), [35, 63])
        XCTAssertEqual(weekdays.next(at: now.addingTimeInterval(240)).first?.interval, "発車時刻")
        XCTAssertTrue(weekdays.next(at: now.addingTimeInterval(7200)).isEmpty)
        XCTAssertEqual(tables.last?.next(at: now).first?.time, "16:30")
        XCTAssertTrue(DepartureTable.read(page("開演 14:00 終演 15:00")).isEmpty)
        XCTAssertTrue(DepartureTable.read(page("平日　休日\n16:28 17:04")).isEmpty)
        XCTAssertTrue(DepartureTable.times(in: "24:00 12:60 123:45").isEmpty)
    }

    func testTimetableReassemblesSeparatedOCRBoxes() {
        var photo = page("時刻表\n28\n17時\n16時\n04\n32")
        photo.regions = [(0.2, 0.1), (0.4, 0.4), (0.1, 0.6), (0.1, 0.4), (0.4, 0.6), (0.6, 0.6)].map {
            TextRegion(bounds: CGRect(x: $0.0, y: $0.1, width: 0.08, height: 0.06))
        }
        XCTAssertEqual(DepartureTable.read(photo).first?.text, "16:28　17:04　17:32")
    }

    func testRouteCountsFromTheLastPhoto() {
        let pages = [page("地下駐車場"), page("柱"), page("エレベーター")]
        XCTAssertEqual(pages.map { PhotoRoute(page: $0.id).position(in: pages) }, [2, 1, 0])
        XCTAssertTrue(PhotoHints(page: pages[0]).parking)
    }

    func testReferenceCandidatesRequireEvidenceAndCanBeRejected() {
        var start = page("親子遠足\n10月17日\n別紙参照\n持ち物　お弁当・水筒")
        let hints = PhotoHints(page: start)
        XCTAssertEqual(hints.choices(for: start, previous: false, hasRoute: false), [.reference, .packing, .note])
        let candidate = page("遠足　10月17日\n公園 東門")
        let others = [candidate, page("案内図\n10月18日"), page("10月17日\n買い物"), page("大ホール 座席表")]
        let archive = others.map { CaptureRecord(id: $0.recordID, createdAt: now, pages: [$0]) }
        XCTAssertEqual(start.relatedPages(in: archive, seating: false), [candidate])
        XCTAssertEqual(start.relatedPages(in: archive, seating: true), [others[3]])
        start.tools = PhotoTools(rejected: [candidate.id])
        XCTAssertTrue(start.relatedPages(in: archive, seating: false).isEmpty)
    }

    func testSeatNeedsUniqueRowAndColumn() throws {
        let number = try XCTUnwrap(SeatNumber.read(["Ｅ列　１２番"]))
        XCTAssertEqual(number.label, "E列 12番")
        var chart = page("舞台\nE\n12")
        chart.regions = [TextRegion(bounds: .zero),
                         TextRegion(bounds: CGRect(x: 0, y: 0.45, width: 0.1, height: 0.1)),
                         TextRegion(bounds: CGRect(x: 0.7, y: 0, width: 0.1, height: 0.1))]
        let point = try XCTUnwrap(number.location(in: chart))
        XCTAssertEqual(point.x, 0.75, accuracy: 0.001)
        XCTAssertEqual(point.y, 0.5, accuracy: 0.001)
        chart.text += "\n12"
        chart.regions?.append(TextRegion(bounds: CGRect(x: 0.2, y: 0.2, width: 0.1, height: 0.1)))
        XCTAssertNil(number.location(in: chart))
        XCTAssertNil(SeatNumber.read(["E列12番、E列13番"]))
    }

    func testFullSeatLabelWithLocatedDigitsIsOneSeat() throws {
        let seat = try XCTUnwrap(SeatNumber.read(["E列12番"]))
        var plan = page("E列 12番")
        let region = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        plan.regions = [TextRegion(bounds: region, numbers: [.init(start: 3, length: 2, bounds: region)])]
        XCTAssertEqual(seat.location(in: plan), CGPoint(x: 0.5, y: 0.5))
    }

    func testReplySuggestsEveningAndUsesOriginalContactOnly() {
        let source = page("当落を10月9日（金）17時までにメールでお知らせします。\nお問い合わせ　公民館 2階 受付")
        let hints = PhotoHints(page: source)
        let due = hints.checkDate(on: source, now: now)
        XCTAssertEqual(calendar.component(.day, from: due), 9)
        XCTAssertEqual(calendar.component(.hour, from: due), 19)
        XCTAssertEqual(hints.contact, "お問い合わせ　公民館 2階 受付")
        XCTAssertNil(PhotoHints(page: page("申込み")).reply)
    }

    func testPlanDistributesTheExactRemainderAcrossInclusiveDays() throws {
        var plan = try XCTUnwrap(PhotoHints(page: page("夏休みのドリル\n8月21日 10ページまで完了\n全部で40ページ\n8月31日まで")).plan)
        XCTAssertEqual(plan.remaining, 30)
        plan.rest = 2
        let schedule = try XCTUnwrap(plan.schedule(from: now))
        XCTAssertEqual(schedule.days, 10)
        XCTAssertEqual(schedule.rate, "3〜4")
        XCTAssertEqual((0..<10).map { schedule.count(on: $0) }, [nil, nil, 4, 4, 4, 4, 4, 4, 3, 3])
        for rest in 0...11 {
            plan.rest = rest
            let days = try XCTUnwrap(plan.schedule(from: now))
            XCTAssertEqual((0..<days.days).compactMap { days.count(on: $0) }.reduce(0, +), 30)
        }
        XCTAssertEqual(plan.schedule(from: plan.deadline)?.active, 1)
        XCTAssertNil(plan.schedule(from: calendar.date(byAdding: .day, value: 1, to: plan.deadline)!))
    }

    func testLegacyRecordAndIndependentPageEditsSurviveOCRAndReload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (id, original) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        let first = try XCTUnwrap(original.records.first?.pages.first)
        XCTAssertNil(first.tools)
        let value = PhotoTools(note: ReturnNote(topic: "遠足", message: "西門"))
        _ = try await disk.change(id, .edit(.tools(first.id, value)))
        _ = try await disk.finish(first, reading: PageReading(text: "遠足", tags: [], dates: []))
        _ = try await disk.insert(Data([2]), format: "jpg", addingTo: id, sourceID: nil, at: now)
        let loaded = try await ArchiveDisk(root: root).load()
        XCTAssertEqual(loaded.records.first?.pages.first?.tools, value)
        XCTAssertEqual(loaded.records.first?.pages.first?.text, "遠足")
        XCTAssertNil(loaded.records.first?.pages.last?.tools)
    }
}
