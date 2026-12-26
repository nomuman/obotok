import XCTest

final class ReminderProbe: XCTestCase {
    @MainActor
    func testAllowNotifications() {
        continueAfterFailure = false
        let app = launch()
        app.buttons["取り込みと設定"].tap()
        app.buttons["設定"].tap()
        app.switches["期限の前に知らせる"].firstMatch.tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = system.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["許可", "Allow"])).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 12))
        allow.tap()
        app.terminate()
    }

    @MainActor
    func testOpenDeliveredReminder() {
        continueAfterFailure = false
        let app = launch(entry: "due")
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                   "通知から開くテスト", "通知　")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "The test reminder was never scheduled")
        XCUIDevice.shared.press(.home)
        let banner = system.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "撮っておいたものを確認する時間です")
        ).firstMatch
        if !banner.waitForExistence(timeout: 60) {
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
    private func launch(entry: String = "capture") -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "jp.nomuman.obotok")
        app.launchEnvironment["OBOTOK_TEST_ENTRY"] = entry
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        return app
    }
}
