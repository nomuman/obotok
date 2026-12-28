import XCTest

final class ReminderProbe: XCTestCase {
    @MainActor
    func testThemeSelectionPersists() {
        continueAfterFailure = false
        let app = launch(entry: "archive")
        defer { app.terminate() }

        func openThemes() {
            let menu = app.buttons["取り込みと設定"]
            XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 15))
            menu.tap()
            app.buttons["設定"].tap()
            let link = app.buttons["themeSettings"]
            XCTAssertTrue(link.wait(for: \.isHittable, toEqual: true, timeout: 10))
            link.tap()
        }

        openThemes()
        let classic = app.buttons["theme.classic"]
        XCTAssertTrue(classic.wait(for: \.isSelected, toEqual: true, timeout: 5))
        let apply = app.buttons["theme.apply"]
        XCTAssertFalse(apply.isEnabled)
        let lavender = app.buttons["theme.lavender"]
        lavender.tap()
        XCTAssertTrue(lavender.isSelected)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["themeSettings"].tap()
        XCTAssertTrue(classic.wait(for: \.isSelected, toEqual: true, timeout: 5))
        let sync = app.switches["theme.syncIcon"].firstMatch
        if sync.exists && sync.value as? String == "1" {
            sync.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        for name in ["lavender", "strawberry", "soda", "classic"] {
            let option = app.buttons["theme." + name]
            option.tap()
            XCTAssertTrue(option.isSelected)
            XCTAssertTrue(apply.isEnabled)
            apply.tap()
            XCTAssertTrue(app.buttons["themeSettings"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            app.terminate()
            app.launch()
            openThemes()
            XCTAssertTrue(option.wait(for: \.isSelected, toEqual: true, timeout: 5))
            XCTAssertFalse(apply.isEnabled)
        }
    }

    @MainActor
    func testDocumentHome() {
        continueAfterFailure = false
        let app = launch(entry: nil)
        let matches = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "みどり学園"))
        let row = matches.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        XCTAssertEqual(matches.count, 1)
        XCTAssertFalse(app.buttons["capture"].exists)
        row.tap()
        XCTAssertTrue(app.buttons["写真を拡大"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 15))
        app.activate()
        XCTAssertTrue(app.buttons["写真を拡大"].waitForExistence(timeout: 5))
        app.buttons["戻る"].tap()
        app.buttons["撮る"].tap()
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 5))
        app.buttons["archive"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.terminate()
    }

    @MainActor
    func testFirstTapAfterClosingCameraReachesHome() {
        continueAfterFailure = false
        let app = launch(entry: "archive")
        defer { app.terminate() }
        let capture = app.buttons["撮る"]
        XCTAssertTrue(capture.wait(for: \.isHittable, toEqual: true, timeout: 15))
        for swipe in [false, true] {
            capture.tap()
            XCTAssertTrue(app.buttons["戻る"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            if swipe { app.swipeLeft() } else { app.buttons["戻る"].tap() }
            app.buttons["期限"].tap()
            XCTAssertTrue(app.staticTexts["期限"].waitForExistence(timeout: 3))
            XCTAssertFalse(app.textFields["searchQuery"].exists)
            app.buttons["戻る"].tap()
            XCTAssertTrue(capture.wait(for: \.isHittable, toEqual: true, timeout: 3))
        }
    }

    @MainActor
    func testSearchAndCancelShare() {
        continueAfterFailure = false
        let app = launch(entry: "search")
        let query = app.textFields["searchQuery"]
        XCTAssertTrue(query.waitForExistence(timeout: 15))
        XCTAssertEqual(query.label, "写真の文字・型番・呼び名で検索")
        query.tap()
        query.typeText("2026")
        XCTAssertEqual(query.label, "写真の文字・型番・呼び名で検索")
        let match = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "みどり学園")).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        match.tap()
        let share = app.buttons["この写真を共有"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        if !share.isHittable { app.swipeUp() }
        share.tap()
        let preview = app.buttons["送る写真を拡大"]
        XCTAssertTrue(preview.wait(for: \.isHittable, toEqual: true, timeout: 15))
        preview.tap()
        XCTAssertTrue(app.buttons["closePhoto"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.swipeDown()
        XCTAssertTrue(preview.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["ほかのアプリで送る"].waitForExistence(timeout: 15))
        let create = app.buttons["24時間の共有コードを作る"]
        XCTAssertTrue(create.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        if !create.isHittable { app.swipeUp() }
        create.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["同意してコードを作る"].exists)
        let warning = alert.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "コードを知る人なら誰でも", "取り消せません")).firstMatch
        XCTAssertTrue(warning.exists)
        alert.buttons["キャンセル"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        app.buttons["送らずに戻る"].tap()
        XCTAssertTrue(app.buttons["写真を拡大"].waitForExistence(timeout: 10))
        app.buttons["戻る"].tap()
        XCTAssertTrue(query.waitForExistence(timeout: 10))
        XCTAssertEqual(query.value as? String, "2026")
        app.buttons["検索語を消す"].tap()
        XCTAssertNotEqual(query.value as? String, "2026")
        query.typeText("99999999")
        XCTAssertTrue(app.staticTexts["見つかりませんでした"].waitForExistence(timeout: 5))
        let actions = app.buttons.matching(NSPredicate(format: "label == %@", "検索語を消す"))
        let retry = actions.element(boundBy: 1)
        XCTAssertTrue(retry.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThan(retry.frame.minY, query.frame.maxY)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "型番の一部")).firstMatch.exists)
        if let keyboard = app.keyboards.allElementsBoundByIndex.first {
            XCTAssertLessThanOrEqual(retry.frame.maxY, keyboard.frame.minY)
        }
        retry.tap()
        XCTAssertNotEqual(query.value as? String, "99999999")
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        app.terminate()
    }

    @MainActor
    func testCancellingDeletionKeepsTheRecord() {
        continueAfterFailure = false
        let app = launch(entry: "record/CC707670-1859-43CC-AB82-2D414DD871B5")
        defer { app.terminate() }
        let menu = app.buttons["記録の操作"]
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 15))
        menu.tap()
        app.buttons["記録を削除"].firstMatch.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["記録を削除"].exists)
        let scope = alert.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "全ページと通知", "相手が保存した写真は残ります")).firstMatch
        XCTAssertTrue(scope.exists)
        alert.buttons["キャンセル"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["写真を拡大"].isHittable)
    }

    @MainActor
    func testFamilyPlanInvitationAndRecovery() {
        continueAfterFailure = false
        let app = launch(entry: "family")
        defer { app.terminate() }
        let plan = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "家族プラン")).firstMatch
        XCTAssertTrue(plan.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertTrue(plan.label.contains("OF1"))
        plan.tap()
        let join = app.buttons["招待コードで参加"]
        XCTAssertTrue(join.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertTrue(app.staticTexts["家族と写真を共有する"].exists)
        join.tap()
        let code = app.secureTextFields.firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        XCTAssertEqual(code.label, "OF1で始まる招待コード")
        XCTAssertFalse(app.buttons["グループに参加"].isEnabled)
        code.tap()
        code.typeText("OB1.sample")
        XCTAssertEqual(code.label, "OF1で始まる招待コード")
        XCTAssertFalse(app.buttons["グループに参加"].isEnabled)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "「コードで写真を受け取る」に貼り付けてください")).firstMatch.waitForExistence(timeout: 5))
        app.navigationBars["招待で参加"].buttons["閉じる"].tap()
        XCTAssertTrue(code.waitForNonExistence(timeout: 5))
        let create = app.buttons["家族グループを作る"]
        XCTAssertTrue(create.wait(for: \.isHittable, toEqual: true, timeout: 5))
        create.tap()
        let details = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "作成は無料です。写真は送りません。")).firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertTrue(details.label.contains("7日以内"))
        app.buttons["キャンセル"].tap()
        XCTAssertTrue(details.waitForNonExistence(timeout: 5))
        let recover = app.buttons["作成者として復帰"]
        if !recover.isHittable { app.swipeUp() }
        XCTAssertTrue(recover.wait(for: \.isHittable, toEqual: true, timeout: 5))
        recover.tap()
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        XCTAssertEqual(code.label, "OR1で始まる復帰コード")
        XCTAssertFalse(app.buttons["確認番号を表示"].isEnabled)
        code.tap()
        code.typeText("OF1.sample")
        XCTAssertEqual(code.label, "OR1で始まる復帰コード")
        XCTAssertFalse(app.buttons["確認番号を表示"].isEnabled)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "「招待コードで参加」に貼り付けてください")).firstMatch.waitForExistence(timeout: 5))
        app.navigationBars["作成者として復帰"].buttons["閉じる"].tap()
        XCTAssertTrue(code.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testCorrectFamilyCodeAndBrowse() {
        continueAfterFailure = false
        let app = launch(entry: "family")
        let receive = app.buttons["コードで写真を受け取る"]
        XCTAssertTrue(receive.waitForExistence(timeout: 15))
        receive.tap()
        let input = app.secureTextFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        XCTAssertEqual(input.label, "OB1で始まる共有コード")
        let preview = app.buttons["写真を確認する"]
        input.tap()
        input.typeText("OR1.sample")
        let correction = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "「作成者として復帰」に貼り付けてください")).firstMatch
        XCTAssertTrue(correction.waitForExistence(timeout: 5))
        XCTAssertFalse(preview.isEnabled)
        app.buttons["コードを消す"].tap()
        XCTAssertTrue(correction.waitForNonExistence(timeout: 5))
        input.tap()
        input.typeText("123")
        preview.tap()
        let error = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "先頭の「OB1」から最後までコピーして貼り付けてください")).firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        app.buttons["コードを消す"].tap()
        XCTAssertTrue(error.waitForNonExistence(timeout: 5))
        XCTAssertFalse(preview.isEnabled)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        let browse = app.buttons["撮ったものを見る"]
        XCTAssertTrue(browse.wait(for: \.isHittable, toEqual: true, timeout: 5))
        browse.tap()
        XCTAssertTrue(browse.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["撮る"].waitForExistence(timeout: 10))
        app.terminate()
    }

    @MainActor
    func testResumeAddingPage() {
        continueAfterFailure = false
        let app = launch(entry: "record/CC707670-1859-43CC-AB82-2D414DD871B5")
        XCTAssertTrue(app.buttons["記録の操作"].waitForExistence(timeout: 15))
        app.buttons["記録の操作"].tap()
        app.buttons["ページを追加"].firstMatch.tap()
        let cancel = app.buttons["ページ追加をやめる"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 15))
        app.activate()
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["写真をページとして追加"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["写真を拡大"].exists)
        cancel.tap()
        XCTAssertTrue(app.buttons["写真を拡大"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["capture"].exists)
        app.terminate()
    }

    @MainActor
    func testPreparationDateIsOnlyAProposalUntilBooked() {
        continueAfterFailure = false
        let app = launch(entry: "record/CC707670-1859-43CC-AB82-2D414DD871B5")
        defer { app.terminate() }
        let book = app.buttons["この日時で予約"]
        XCTAssertTrue(book.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["持参日の候補"].exists)
        let heading = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "持参日の2日前", "未予約")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        let edit = app.buttons["別の日時を選ぶ"]
        if !edit.isHittable { app.swipeUp() }
        edit.tap()
        XCTAssertTrue(app.buttons["予約"].waitForExistence(timeout: 5))
        let reuse = app.switches["次回の候補にも使う、対象は「容器を洗って乾かす」"].firstMatch
        if !reuse.isHittable { app.swipeUp() }
        XCTAssertEqual(reuse.value as? String, "0")
        reuse.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(reuse.value as? String, "1")
        app.buttons["キャンセル"].tap()
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertTrue(book.exists)
    }

    @MainActor
    func testAllowNotifications() {
        continueAfterFailure = false
        let app = launch(entry: nil)
        let menu = app.buttons["取り込みと設定"]
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 30))
        menu.tap()
        app.buttons["設定"].tap()
        let toggle = app.switches["期限の通知を自動で予約"].firstMatch
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = system.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["許可", "Allow"])).firstMatch
        XCTAssertTrue(allow.wait(for: \.isHittable, toEqual: true, timeout: 90), "iOS did not present the notification permission prompt")
        allow.tap()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1' AND enabled == true"),
                                              object: toggle)
        wait(for: [ready], timeout: 15)
        app.terminate()
    }

    @MainActor
    func testDatePreviewKeepsReadingPosition() {
        continueAfterFailure = false
        let app = launch(entry: "record/CC707670-1859-43CC-AB82-2D414DD871B5")
        defer { app.terminate() }
        let photo = app.buttons["写真を拡大"]
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        XCTAssertEqual(photo.value as? String, "2枚中1枚目")
        let source = app.buttons["2枚中2枚目の日付を写真で確認"]
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        if !source.isHittable { app.swipeUp() }
        let position = source.frame.midY
        source.tap()
        let close = app.buttons["closePhoto"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.swipeDown()
        XCTAssertTrue(source.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(photo.value as? String, "2枚中1枚目")
        XCTAssertEqual(source.frame.midY, position, accuracy: 2)
    }

    @MainActor
    func testReviewPhotoWhileChoosingReminder() {
        continueAfterFailure = false
        let app = launch(entry: "record/CC707670-1859-43CC-AB82-2D414DD871B5")
        defer { app.terminate() }
        let edit = app.buttons["通知の日時を選ぶ"]
        XCTAssertTrue(edit.waitForExistence(timeout: 15))
        if !edit.isHittable { app.swipeUp() }
        XCTAssertFalse(app.buttons["この日時で予約"].exists)
        edit.tap()
        let source = app.buttons["reminderSourcePhoto"]
        XCTAssertTrue(source.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(source.value as? String, "2枚中2枚目")
        source.tap()
        let viewer = app.descendants(matching: .any)["zoomablePhoto"].firstMatch
        let close = app.buttons["closePhoto"]
        XCTAssertTrue(viewer.wait(for: \.isHittable, toEqual: true, timeout: 10))
        app.swipeDown()
        XCTAssertTrue(close.waitForNonExistence(timeout: 8))
        XCTAssertTrue(source.wait(for: \.isHittable, toEqual: true, timeout: 5))
        source.tap()
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 8))
        XCTAssertTrue(source.wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.buttons["キャンセル"].tap()
        XCTAssertTrue(source.waitForNonExistence(timeout: 8))
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["この日時で予約"].exists)
    }

    @MainActor
    func testListOpensDeadlineSource() {
        continueAfterFailure = false
        let app = launch(entry: nil)
        let list = app.buttons["リストで表示"]
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        list.tap()
        let grid = app.buttons["写真を並べる"]
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                   "提出期限の候補", "2枚中2枚目")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let photo = app.buttons["写真を拡大"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        XCTAssertEqual(photo.value as? String, "2枚中2枚目")
        app.buttons["戻る"].tap()
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        grid.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        app.terminate()
    }

    @MainActor
    func testOpenDeliveredReminder() {
        continueAfterFailure = false
        let app = launch(entry: "due", reminderID: "CC707670-1859-43CC-AB82-2D414DD871B5")
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let fixture = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "通知から開くテスト")).firstMatch
        XCTAssertTrue(fixture.waitForExistence(timeout: 30), "The due list did not load the reminder fixture")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                   "通知から開くテスト", "通知を予約済み")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "The test reminder was never scheduled")
        XCUIDevice.shared.press(.home)
        let banner = system.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "予約した時刻です。写真を確認してください")
        ).firstMatch
        if !banner.waitForExistence(timeout: 100) {
            let start = system.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.012))
            let end = system.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.8))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        XCTAssertFalse(banner.label.contains("みどり学園"))
        XCTAssertFalse(banner.label.contains("通知から開くテスト"))
        banner.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "Obotok did not resume")
        let record = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                      "通知から開くテスト", "呼び名")).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 15), "The notification opened the wrong screen")
        let photo = app.buttons["写真を拡大"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        XCTAssertEqual(photo.value as? String, "2枚中2枚目")
        app.buttons["記録の操作"].tap()
        XCTAssertTrue(app.buttons["2枚目を共有"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    private func launch(entry: String?, reminderID: String? = nil) -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "jp.nomuman.obotok")
        app.launchEnvironment["OBOTOK_TEST_ENTRY"] = entry
        app.launchEnvironment["OBOTOK_TEST_REMINDER_ID"] = reminderID
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        return app
    }
}

extension ReminderProbe {
    @MainActor
    func testEditFromSearchWithoutLeavingResults() {
        continueAfterFailure = false
        let app = launch(entry: "search")
        let query = app.textFields["searchQuery"]
        XCTAssertTrue(query.waitForExistence(timeout: 15))
        query.tap()
        query.typeText("2026")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "みどり学園")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        for title in ["ピン留め", "完了にする", "未完了に戻す", "ピンを外す"] {
            row.press(forDuration: 0.65)
            let action = app.buttons[title].firstMatch
            XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 5))
            action.tap()
            XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual(query.value as? String, "2026")
        }
        app.terminate()
    }

    @MainActor
    func testZoomedPhotoPansBeforeSwipeBack() {
        continueAfterFailure = false
        let app = launch(entry: "record/CC707670-1859-43CC-AB82-2D414DD871B5")
        let open = app.buttons["写真を拡大"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        let close = app.buttons["closePhoto"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let photo = app.descendants(matching: .any)["zoomablePhoto"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        center.doubleTap()
        XCTAssertEqual(photo.value as? String, "拡大中")
        app.swipeDown()
        app.swipeDown()
        XCTAssertTrue(close.isHittable)
        app.swipeLeft()
        XCTAssertTrue(close.isHittable)
        center.doubleTap()
        XCTAssertEqual(photo.value as? String, "全体表示")
        app.swipeLeft()
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(close.exists)
        app.terminate()
    }

    @MainActor
    func testPinchStaysInPhoto() {
        continueAfterFailure = false
        let app = launch(entry: "record/CC707670-1859-43CC-AB82-2D414DD871B5")
        let open = app.buttons["写真を拡大"]
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 15))
        open.tap()
        let viewer = app.descendants(matching: .any)["zoomablePhoto"].firstMatch
        XCTAssertTrue(viewer.waitForExistence(timeout: 5))
        viewer.pinch(withScale: 2.5, velocity: 2.1)
        XCTAssertEqual(viewer.value as? String, "拡大中")
        app.swipeDown()
        app.swipeRight()
        XCTAssertTrue(viewer.exists)
        app.buttons["closePhoto"].tap()
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.terminate()
    }

    @MainActor
    func testPullDownPhotoCancelsOrReturnsToSamePosition() {
        continueAfterFailure = false
        let app = launch(entry: "record/CC707670-1859-43CC-AB82-2D414DD871B5")
        let photo = app.buttons["写真を拡大"]
        XCTAssertTrue(photo.wait(for: \.isHittable, toEqual: true, timeout: 15))
        let before = photo.frame.midY
        photo.tap()
        let close = app.buttons["closePhoto"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        let end = start.withOffset(CGVector(dx: 4, dy: 38))
        start.press(forDuration: 0.06, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(close.isHittable)
        app.swipeDown()
        XCTAssertTrue(photo.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(close.exists)
        XCTAssertEqual(photo.frame.midY, before, accuracy: 2)
        app.terminate()
    }

    @MainActor
    func testBackFromAddingPageKeepsOriginalSearch() {
        continueAfterFailure = false
        let app = launch(entry: "search")
        let query = app.textFields["searchQuery"]
        XCTAssertTrue(query.waitForExistence(timeout: 15))
        query.tap()
        query.typeText("2026")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "みどり学園")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let menu = app.buttons["記録の操作"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let add = app.buttons.matching(NSPredicate(format: "label IN %@", ["ページを追加", "裏面を撮る"])).firstMatch
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 5))
        add.tap()
        XCTAssertTrue(app.buttons["ページ追加をやめる"].waitForExistence(timeout: 8))
        app.swipeLeft()
        XCTAssertTrue(app.buttons["写真を拡大"].waitForExistence(timeout: 5))
        app.buttons["戻る"].tap()
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        XCTAssertEqual(query.value as? String, "2026")
        app.terminate()
    }

    @MainActor
    func testSwipeBackPreservesSearch() {
        continueAfterFailure = false
        let app = launch(entry: "due")
        let find = app.buttons["探す"]
        XCTAssertTrue(find.wait(for: \.isHittable, toEqual: true, timeout: 15))
        find.tap()
        let query = app.textFields["searchQuery"]
        XCTAssertTrue(query.waitForExistence(timeout: 8))
        query.tap()
        query.typeText("2026")
        let match = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "みどり学園")).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        match.tap()
        let photo = app.buttons["写真を拡大"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.swipeRight()
        XCTAssertFalse(app.buttons["closePhoto"].exists)
        XCTAssertTrue(photo.isHittable)
        photo.swipeLeft()
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        XCTAssertEqual(query.value as? String, "2026")
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.012, dy: 0.35))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.36)))
        XCTAssertTrue(app.buttons["戻る"].waitForExistence(timeout: 5))
        app.swipeLeft()
        XCTAssertTrue(app.buttons["撮る"].waitForExistence(timeout: 5))
        app.terminate()
    }
}
