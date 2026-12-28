import XCTest
@testable import ObotokLogic

final class ArchiveTests: XCTestCase {
    private var calendar: Calendar { ArchiveText.calendar }
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))!
    }

    func testUpdatingLabelsKeepsDocumentTextAndRestoresAutomaticCategory() {
        var record = sample("FN-5280K")
        let automatic = record.automaticCategory
        var index = record.searchIndex
        RecordEdit.alias("寝室の加湿器").apply(to: &record)
        RecordEdit.category(.manual).apply(to: &record)
        index.updateLabels(from: record)
        XCTAssertTrue(index.matches(ArchiveText.words("寝室 保証書 5280"), filter: .documents))
        RecordEdit.category(nil).apply(to: &record)
        RecordEdit.alias("").apply(to: &record)
        index.updateLabels(from: record)
        XCTAssertEqual(index.category, automatic)
        XCTAssertFalse(index.contains("寝室"))
        XCTAssertTrue(index.matches(ArchiveText.words("5280"), filter: .category(automatic)))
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

    func testFeaturedRecordUsesOneCurrentPageWithoutLosingUncertainRecords() {
        let plain = sample("卓上送風機\nFN-5028K")
        let later = sample("提出期限 2027年1月20日")
        let earlier = sample("冬の工作\n持参日 2027年1月8日\n牛乳パックを洗って乾かす")
        var pinned = sample("ピン留め")
        pinned.isPinned = true
        let uncertain = sample("持参日\n2027年1月5日")
        let records = [plain, later, earlier, uncertain]
        XCTAssertNil(CaptureRecord.featured(in: [], now: now, calendar: calendar))
        XCTAssertEqual(CaptureRecord.featured(in: [plain], now: now, calendar: calendar)?.id, plain.id)
        XCTAssertEqual(CaptureRecord.featured(in: records, now: now, calendar: calendar)?.id, earlier.id)
        XCTAssertEqual(CaptureRecord.featured(in: records + [pinned], now: now, calendar: calendar)?.id, pinned.id)
        pinned.isCompleted = true
        XCTAssertEqual(CaptureRecord.featured(in: [pinned] + records, now: now, calendar: calendar)?.id, earlier.id)
        XCTAssertEqual(DeadlineList(records, now: now, calendar: calendar).review.map(\.id), [uncertain.id])
        XCTAssertEqual(earlier.preparationLine, "牛乳パックを洗って乾かす")
        XCTAssertEqual(earlier.bringTitle, "牛乳パックを持っていく")
        XCTAssertNil(earlier.reminder)
    }

    func testHomeDeadlinesFollowCompletionReopeningAndNewPages() async throws {
        let root = temporaryDirectory()
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (id, added) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        let front = added.records[0].pages[0]
        let read = try await disk.finish(front, reading: reading("提出期限 2027/1/8"), now: now)
        let deadline = try XCTUnwrap(read.records[0].widgetDeadline)
        let (newer, both) = try await disk.insert(Data([2]), format: "jpg", addingTo: nil, sourceID: nil, at: now.addingTimeInterval(1))

        func check(_ state: ArchiveSnapshot, featured: UUID, dates: [Date]) {
            let selected = CaptureRecord.featured(in: state.records, now: now, calendar: calendar, index: state.index)
            XCTAssertEqual(selected?.id, featured)
            XCTAssertEqual(state.widgetDeadlines, dates)
            XCTAssertEqual(state.widgetDeadlines, state.records.compactMap(\.widgetDeadline))
        }

        check(both, featured: id, dates: [deadline])
        check(try await disk.change(id, .edit(.completed(true))), featured: newer, dates: [])
        let reopened = ArchiveDisk(root: root)
        check(try await reopened.load(), featured: newer, dates: [])
        check(try await reopened.change(id, .edit(.completed(false))), featured: id, dates: [deadline])
        let (_, pending) = try await reopened.insert(Data([3]), format: "jpg", addingTo: id, sourceID: nil, at: now)
        check(pending, featured: newer, dates: [])
        let back = try XCTUnwrap(pending.records.first { $0.id == id }?.pages.last)
        check(try await reopened.finish(back, reading: reading("補足のお知らせ")), featured: id, dates: [deadline])
    }

    func testReminderOpensTheDeadlinePageOnlyWhenTheDateIsClear() {
        var notice = sample("冬の工作")
        let text = "持参日 2027年1月8日\n牛乳パックを洗って乾かす"
        let page = CapturePage(id: UUID(), recordID: notice.id, format: "jpg", createdAt: now,
                               text: text, dates: reading(text).dates, pending: false)
        notice.pages.append(page)
        XCTAssertEqual(notice.reminderPage?.id, page.id)
        XCTAssertEqual(notice.matchingPage(for: "冬の工作")?.page.id, notice.pages.first?.id)
        notice.pages[0].dates = reading("提出期限 2027年1月5日").dates
        XCTAssertNil(notice.reminderPage)
        notice.pages[0].dates = []
        notice.pages[1].pending = true
        XCTAssertNil(notice.reminderPage)
        XCTAssertNil(sample("卓上送風機").reminderPage)
    }

    func testReminderStatusRequiresConfirmationForTheCurrentRecord() throws {
        var notice = sample("持参日 2027年1月8日\n牛乳パックを洗って乾かす")
        let proposal = try XCTUnwrap(notice.suggestion(now: now, calendar: calendar))
        let due = notice.widgetDeadline
        XCTAssertEqual(notice.reminderStatus(now: now, confirmed: true, issue: .notAllowed), .unbooked)
        notice.reminder = proposal
        XCTAssertEqual(notice.reminderStatus(now: now, confirmed: false, issue: nil), .checking)
        XCTAssertEqual(notice.reminderStatus(now: now, confirmed: false, issue: .unconfirmed), .unconfirmed)
        XCTAssertEqual(notice.reminderStatus(now: now, confirmed: false, issue: .notAllowed), .disabled)
        XCTAssertEqual(notice.reminderStatus(now: now, confirmed: false, issue: .limit(0)), .limited)
        XCTAssertEqual(notice.reminderStatus(now: now, confirmed: false, issue: .limit(60)), .limited)
        XCTAssertEqual(notice.reminderStatus(now: now, confirmed: true, issue: .limit(60)), .scheduled)
        XCTAssertEqual(notice.reminderStatus(now: proposal, confirmed: true, issue: .notAllowed), .elapsed)
        XCTAssertEqual(notice.widgetDeadline, due)
        XCTAssertNotEqual(notice.widgetDeadline, proposal)
    }

    func testReminderSummariesDistinguishSuggestionsFromConfirmedBookings() {
        let states = ReminderStatus.allCases
        XCTAssertEqual(Set(states.map(\.summary)).count, states.count)
        XCTAssertEqual(states.filter { $0.summary.contains("予約済み") }, [.scheduled])
        XCTAssertTrue(ReminderStatus.unbooked.summary.contains("未予約"))
        XCTAssertEqual(ReminderStatus.elapsed.summary, "通知時刻を過ぎました")
    }

    func testReminderTimingUsesTheSelectedDayAndOnlyOneReliableDeadline() throws {
        let notice = sample("工作\n持参日 2027年1月8日\n牛乳パックを洗って乾かす")
        let proposal = try XCTUnwrap(notice.suggestion(now: now, calendar: calendar))
        XCTAssertEqual(notice.reminderTiming(proposal), "持参日の2日前")
        let dayBefore = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: proposal))
        XCTAssertEqual(notice.reminderTiming(dayBefore), "持参日の前日")
        let sameDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: proposal))
        XCTAssertEqual(notice.reminderTiming(sameDay), "持参日当日")
        XCTAssertNil(notice.reminderTiming(sameDay.addingTimeInterval(86400)))
        XCTAssertNil(sample("持参日 1月8日").reminderTiming(proposal))
        XCTAssertNil(sample("持参日 2027年1月8日\n提出期限 2027年1月7日").reminderTiming(proposal))
        XCTAssertNil(sample("持参日 2027年1月8日", confidence: 0.1).reminderTiming(proposal))
        XCTAssertNil(sample("型番 FN-5028K").reminderTiming(proposal))
    }

    func testSavedPhotoHasDistinctReadingStatusAndKeepsItsName() {
        var record = sample("")
        record.pages[0].pending = true
        XCTAssertEqual(record.archiveHeading, "写真は保存済みです")
        XCTAssertEqual(record.reviewMessage, "文字を読み取っています")
        XCTAssertEqual(record.title, "読み取り中")
        record.pages[0].pending = false
        record.pages[0].failed = true
        XCTAssertEqual(record.archiveHeading, "写真は保存済みです")
        XCTAssertTrue(record.reviewMessage?.contains("文字を読み取れませんでした") == true)
        record.alias = "寝室の加湿器"
        XCTAssertEqual(record.archiveHeading, record.alias)
        record.pages[0].failed = false
        record.pages[0].text = "FN-5028K"
        XCTAssertNil(record.reviewMessage)
        XCTAssertEqual(record.archiveHeading, record.alias)
        record.alias = ""
        XCTAssertEqual(record.archiveHeading, "FN-5028K")
    }

    func testSearchGuidanceDistinguishesIncompleteReadingFromNoMatch() {
        var record = sample("型番 FN-5028K")
        XCTAssertEqual(SearchMiss(records: [record], filtered: false), .noMatch)
        record.pages[0].failed = true
        XCTAssertEqual(SearchMiss(records: [record], filtered: false), .unreadable)
        record.pages.append(sample("別紙").pages[0])
        record.pages[1].pending = true
        XCTAssertEqual(SearchMiss(records: [record], filtered: false), .reading)
        XCTAssertEqual(SearchMiss(records: [record], filtered: true), .filtered)
        XCTAssertEqual(SearchMiss(records: [], filtered: true), .empty)
    }

    func testWrongCodeExplainsWhereToUseItWithoutRepeatingInput() {
        for field in SharingCodeField.allCases {
            XCTAssertNil(field.correction(for: "123"))
            for other in SharingCodeField.allCases {
                let message = field.correction(for: " \(other.rawValue).sample\n")
                if field == other {
                    XCTAssertNil(message)
                } else {
                    XCTAssertTrue(message?.contains(other.destination) == true)
                    XCTAssertFalse(message?.contains("sample") == true)
                }
            }
        }
    }

    func testPreparationDoesNotOverrideExceptionsOrReadAnUnrelatedPage() {
        for title in ["持参日 2027年1月8日 延期", "持参日 1月8日", "持参日 2027年1月8日\n実施日 2027年1月9日"] {
            let item = sample(title + "\n牛乳パックを洗って乾かす")
            XCTAssertNil(item.preparationLine)
            XCTAssertNil(item.notificationProposal)
            XCTAssertNil(item.bringTitle)
        }
        let cancelled = sample("持参日 2027年1月8日\n牛乳パックを洗って乾かす必要はありません。持参は不要です。")
        XCTAssertNil(cancelled.bringTitle)
        var record = sample("持参日 2027年1月8日")
        record.pages.append(sample("牛乳パックを洗って乾かす").pages[0])
        XCTAssertNil(record.preparationLine)
        XCTAssertNil(record.bringTitle)
        record.isCompleted = true
        XCTAssertNil(record.preparationTitle)
        XCTAssertNil(record.nextEvent(after: now, calendar: calendar))
    }

    func testNumberHighlightKeepsTheCorrectPageAndNearbyLabel() throws {
        var record = sample("取扱説明書")
        var page = sample("型番\nFN-5028K\n製造番号").pages[0]
        let label = CGRect(x: 0.1, y: 0.29, width: 0.07, height: 0.05)
        let model = CGRect(x: 0.5, y: 0.30, width: 0.19, height: 0.05)
        let digits = CGRect(x: 0.56, y: 0.30, width: 0.1, height: 0.05)
        page.regions = [.init(bounds: label), .init(bounds: model, numbers: [.init(start: 3, length: 4, bounds: digits)]),
                        .init(bounds: CGRect(x: 0.1, y: 0.51, width: 0.5, height: 0.05))]
        record.pages.append(page)
        let query = "５０２８"
        let match = try XCTUnwrap(record.matchingPage(for: query))
        XCTAssertEqual(record.pagePosition(match.page), "2枚中2枚目")
        let line = try XCTUnwrap(match.line)
        let found = try XCTUnwrap(match.page.location(of: line, query: query))
        XCTAssertEqual(found.mark.minX, digits.minX, accuracy: 0.001)
        XCTAssertEqual(found.mark.width, digits.width, accuracy: 0.001)
        XCTAssertEqual(found.row.minX, label.minX, accuracy: 0.001)
        XCTAssertEqual(found.row.maxY, model.maxY, accuracy: 0.001)
        XCTAssertNil(record.pages[0].location(of: line, query: query))
        XCTAssertNil(page.location(of: "別の行", query: query))
        page.regions = []
        XCTAssertNil(page.location(of: line, query: query))
    }

    func testRegionsRoundTripAndOlderPagesRemainSearchable() async throws {
        let root = temporaryDirectory()
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (_, state) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        let page = state.records[0].pages[0]
        var scan = reading("FN-5028K")
        scan.regions = [.init(bounds: CGRect(x: 0.22, y: 0.41, width: 0.31, height: 0.15))]
        _ = try await disk.finish(page, reading: scan, now: now)
        let reloaded = try await ArchiveDisk(root: root).load()
        let saved = try XCTUnwrap(reloaded.records.first?.pages.first)
        XCTAssertEqual(saved.regions, scan.regions)
        var prior = saved
        prior.regions = nil
        let data = try JSONEncoder().encode(prior)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("regions"))
        let legacy = try JSONDecoder().decode(CapturePage.self, from: data)
        XCTAssertEqual(legacy.matchingLine("5028"), "FN-5028K")
        XCTAssertNil(legacy.location(of: "FN-5028K", query: "5028"))
    }

    func testClassifiesSchoolNoticesFromRecognizedText() {
        for text in ["遠足のお知らせ", "みどり学園　夏の行事予定\n保護者の皆さまへ", "さくら保育園\n３月の園だより"] {
            XCTAssertEqual(sample(text).category.label, "学校・園", text)
        }
    }

    func testClassifiesPaymentDocumentsWithoutTreatingAttachmentsAsReceipts() {
        for text in ["領 収 書\nお品代として", "診療費領収書\n外来診療分", "ご請求書 No.0123\nお支払期限", "レシート\nお買上明細",
                     "青葉商店\n合計 1,500円\n消費税 136円\nお預り 2,000円", "ご請求金額：8,000円\nお振込先"] {
            XCTAssertEqual(sample(text).category.label, "領収書・請求書", text)
        }
        XCTAssertEqual(sample("校外学習のお知らせ\n交通費の領収書を添付してください").category, .school)
        XCTAssertEqual(sample("領収書を添えて提出してください").category, .document)
        XCTAssertEqual(sample("会費のお知らせ\n合計 1,000円").category, .document)
    }

    func testClassifiesHouseholdDocumentsAndKeepsProductLabelsSeparate() {
        let examples: [String: [String]] = [
            "保証書・取扱説明書": ["エアコン 保 証 書\n型番 AC-20", "扇風機　取扱い説明書（保証書付）\n品番 F12",
                         "お買い上げ日\n保証期間 1年\n販売店", "ﾕｰｻﾞｰｽﾞｶﾞｲﾄﾞ\n型番 ABC"],
            "医療・健康": ["診療明細書\nさくら病院", "おくすり手帳", "処 方 箋", "健康診断の結果のお知らせ", "予防接種予診票"],
            "行政・手続き": ["あおば市　手続きのご案内\n受付窓口にて申請書と本人確認書類をご提示ください。",
                       "市民税 納税通知書", "住民票の写し", "区役所\n児童手当の申請について"],
            "契約・保険": ["建物賃貸借契約書", "自動車保険証券", "契約更新のお知らせ", "生命保険料控除証明書"],
            "学校・園": ["給食だより", "ひかり幼稚園　今月のおたより", "小学校 運動会のご案内", "１年３組　学級通信"],
            "その他の書類": ["近隣の皆様へ\n工事のお知らせ", "公園のお知らせ\n集合場所は市役所前"],
            "もの": ["卓上送風機　製品銘板\nご使用の前に取扱説明書をよくお読みください。\n型番 FN-5028K", "製造番号 01\n保証書をご確認ください"],
            "食品": ["原材料名 小麦粉\n栄養成分表示\n賞味期限 2027年1月15日", "内容量 500ml\n学校給食用牛乳"],
            "その他": ["", "ようこそ青葉公園へ", "青葉病院前駅"]
        ]
        for (label, texts) in examples {
            for text in texts { XCTAssertEqual(sample(text).category.label, label, text) }
        }
    }

    func testDocumentFilterCombinesWithWordsAndIncludesUnsortedPapers() {
        let school = sample("遠足のお知らせ\n持ち物　水筒")
        let bill = sample("領収証\n水筒代")
        let records = [school, bill, sample("お知らせ"), sample("型番 水筒-012"), sample("原材料名 小麦粉"), sample("")]
        func matches(_ filter: ArchiveFilter?, _ query: String = "") -> [CaptureRecord] {
            let words = ArchiveText.words(query)
            return records.filter { $0.searchIndex.matches(words, filter: filter) }
        }
        XCTAssertEqual(matches(nil), records)
        XCTAssertEqual(matches(.documents), Array(records.prefix(3)))
        XCTAssertEqual(matches(.documents, "水筒"), [school, bill])
        XCTAssertEqual(matches(.category(.school), "学校　水筒"), [school])
        XCTAssertEqual(matches(.category(.school), "水筒代"), [])
        XCTAssertEqual(matches(.category(.document)), [records[2]])
        XCTAssertEqual(matches(.category(.food)), [records[4]])
        XCTAssertEqual(matches(nil, "書類"), Array(records.prefix(3)))
        XCTAssertEqual(matches(nil, "食品"), [records[4]])
    }

    func testCategoryCorrectionSurvivesLateOCRAndRelaunchAndCanReturnToAutomatic() async throws {
        let root = temporaryDirectory()
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let bytes = Data([7, 8, 9])
        let (id, initial) = try await disk.insert(bytes, format: "jpg", addingTo: nil, sourceID: nil, at: now)
        let page = try XCTUnwrap(initial.records.first?.pages.first)
        _ = try await disk.change(id, .edit(.alias("夏の準備")))
        _ = try await disk.change(id, .edit(.pinned(true)))
        let alarm = now.addingTimeInterval(3600)
        _ = try await disk.change(id, .reminder(alarm, remember: false), now: now)
        _ = try await disk.change(id, .edit(.category(.health)))
        let processed = try await disk.finish(page, reading: reading("２組 遠足のお知らせ\n持参日 2027年1月8日\n持ち物 水筒"))
        XCTAssertEqual(processed.index[id]?.category, .health)
        let reopened = ArchiveDisk(root: root)
        let state = try await reopened.load()
        let item = try XCTUnwrap(state.records.first)
        XCTAssertEqual(item.category, .health)
        XCTAssertEqual(item.automaticCategory, .school)
        XCTAssertEqual(item.preparation, .bring)
        XCTAssertNotNil(item.noticeKey)
        XCTAssertEqual(item.reminder, alarm)
        XCTAssertTrue(item.isPinned)
        XCTAssertTrue(item.optedOut)
        XCTAssertEqual(state.index[id]?.matches(ArchiveText.words("医療 夏の準備"), filter: .category(.health)), true)
        let reset = try await reopened.change(id, .edit(.category(nil)))
        XCTAssertEqual(reset.index[id]?.category, .school)
        XCTAssertEqual(reset.index[id]?.contains("医療"), false)
        let again = try await ArchiveDisk(root: root).load()
        var expected = item
        expected.categoryOverride = nil
        XCTAssertEqual(again.records, [expected])
        XCTAssertEqual(again.index[id]?.category, .school)
        let photo = try await reopened.data(page)
        XCTAssertEqual(photo, bytes)
    }

    func testDocumentContextOutweighsIncidentalWords() {
        let cases: [(String, CaptureCategory)] = [
            ("学校からのお知らせ\n明日は午前授業です", .school),
            ("保育園 ほけんだより\n健康診断のお知らせ", .school),
            ("中央公園だより\n利用時間変更のお知らせ", .document),
            ("遠足のおやつ\n原材料名 小麦粉\n栄養成分表示", .food),
            ("領収書（再発行）\n青葉歯科", .billing),
            ("加湿器 取扱説明書 保証書別添\n型番 KM-820", .manual),
            ("医療保険 保険金請求書\n診断書を添付", .contract),
            ("火災保険のご案内", .contract),
            ("薬剤情報提供書\n一日三回", .health),
            ("青葉市役所からのお知らせ\n市民の皆様へ", .civic)
        ]
        for (text, expected) in cases {
            XCTAssertEqual(sample(text).category, expected, text)
        }
    }

    func testExistingRecordUsesNewPageWithoutRewritingStoredRecognition() async throws {
        let root = temporaryDirectory()
        let disk = ArchiveDisk(root: root)
        _ = try await disk.load()
        let (id, state) = try await disk.insert(Data([1]), format: "jpg", addingTo: nil, sourceID: nil, at: now)
        let cover = try XCTUnwrap(state.records.first?.pages.first)
        let first = try await disk.finish(cover, reading: reading("加湿器 型番 AC-200"))
        XCTAssertEqual(first.index[id]?.category, .object)
        let (_, added) = try await disk.insert(Data([2]), format: "jpg", addingTo: id, sourceID: nil, at: now)
        let back = try XCTUnwrap(added.records.first?.pages.last)
        let result = try await disk.finish(back, reading: reading("製品保証書\n販売店"))
        XCTAssertEqual(result.index[id]?.matches(ArchiveText.words("ac200"), filter: .category(.manual)), true)
        let url = root.appendingPathComponent(id.uuidString).appendingPathComponent("record.json")
        let original = try Data(contentsOf: url)
        XCTAssertNil(try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])["categoryOverride"])
        let loaded = try await ArchiveDisk(root: root).load()
        XCTAssertEqual(loaded.index[id]?.category, .manual)
        XCTAssertEqual(try Data(contentsOf: url), original)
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
        _ = try await second.change(id, .edit(.alias("寝室")))
        _ = try await second.change(id, .edit(.pinned(true)))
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
        XCTAssertTrue(reloaded.widgetDeadlines.isEmpty)
        XCTAssertEqual(CaptureRecord.featured(in: reloaded.records, now: now, calendar: calendar, index: reloaded.index)?.id, id)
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
