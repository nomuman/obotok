import XCTest

final class ReminderProbe: XCTestCase {
    @MainActor
    func testDocumentHome() {
        continueAfterFailure = false
        let app = launch(entry: nil)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "みどり学園")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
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
    func testSearchAndCancelShare() {
        continueAfterFailure = false
        let app = launch(entry: "search")
        let query = app.textFields["searchQuery"]
        XCTAssertTrue(query.waitForExistence(timeout: 15))
        query.tap()
        query.typeText("2026")
        let match = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "みどり学園")).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        match.tap()
        let share = app.buttons["この写真を共有"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        if !share.isHittable { app.swipeUp() }
        share.tap()
        XCTAssertTrue(app.buttons["ほかのアプリで送る"].waitForExistence(timeout: 15))
        app.buttons["送らずに戻る"].tap()
        XCTAssertTrue(app.buttons["写真を拡大"].waitForExistence(timeout: 10))
        app.buttons["戻る"].tap()
        XCTAssertTrue(query.waitForExistence(timeout: 10))
        XCTAssertEqual(query.value as? String, "2026")
        app.terminate()
    }

    @MainActor
    func testAllowNotifications() {
        continueAfterFailure = false
        let app = launch(entry: nil)
        let menu = app.buttons["取り込みと設定"]
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 30))
        menu.tap()
        app.buttons["設定"].tap()
        let toggle = app.switches["期限の前に知らせる"].firstMatch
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
            NSPredicate(format: "label CONTAINS %@", "撮っておいたものを確認する時間です")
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
        XCTAssertTrue(app.buttons["写真を拡大"].exists)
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
