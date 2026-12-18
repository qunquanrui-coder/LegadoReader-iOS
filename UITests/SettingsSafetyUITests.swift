import XCTest

final class SettingsSafetyUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testSupplementDefaultsPreservesCustomSource() {
        let app = launchFixture()
        assertCustomSource(app, exists: true)
        tapButton(id: "settings.sources.supplement", title: "补充内置精选书源", in: app)
        dismissResult(app)
        assertCustomSource(app, exists: true)
    }

    func testResetRequiresConfirmationAndUndoRestoresOriginalSources() {
        let app = launchFixture()
        assertCustomSource(app, exists: true)
        tapButton(id: "settings.sources.reset", title: "完整重置书源…", in: app)
        let confirmation = app.alerts["完整重置全部书源？"]
        dismissAlert(confirmation, buttonTitle: "取消")
        assertCustomSource(app, exists: true)

        tapButton(id: "settings.sources.reset", title: "完整重置书源…", in: app)
        dismissAlert(confirmation, buttonTitle: "保存快照并重置")
        dismissResult(app)
        assertCustomSource(app, exists: false)

        tapButton(id: "settings.sources.undoReset", title: "撤销上次书源重置", in: app)
        dismissResult(app)
        assertCustomSource(app, exists: true)
    }

    private func launchFixture() -> XCUIApplication {
        let app = XCUIApplication()
        // Compiled only into Debug. This uses an isolated defaults suite and temporary cache.
        app.launchArguments = ["--ui-testing"]
        app.launch()
        let supplementExists = app.buttons["settings.sources.supplement"].waitForExistence(timeout: 15)
            || app.buttons["补充内置精选书源"].waitForExistence(timeout: 5)
        XCTAssertTrue(supplementExists)
        return app
    }

    private func tapButton(id: String, title: String, in app: XCUIApplication) {
        let byID = app.buttons[id]
        let byTitle = app.buttons[title]
        if byID.waitForExistence(timeout: 5) && byID.isHittable {
            byID.tap()
            return
        }
        if byTitle.waitForExistence(timeout: 2) && byTitle.isHittable {
            byTitle.tap()
            return
        }
        for _ in 0..<6 {
            if byID.exists && byID.isHittable { byID.tap(); return }
            if byTitle.exists && byTitle.isHittable { byTitle.tap(); return }
            app.swipeUp()
        }
        for _ in 0..<6 {
            if byID.exists && byID.isHittable { byID.tap(); return }
            if byTitle.exists && byTitle.isHittable { byTitle.tap(); return }
            app.swipeDown()
        }
        XCTFail("The settings action \(id) (\(title)) must be reachable without hidden controls")
    }

    private func dismissResult(_ app: XCUIApplication) {
        let alert = app.alerts["备份与恢复提示"]
        dismissAlert(alert, buttonTitle: "好的")
    }

    private func dismissAlert(_ alert: XCUIElement, buttonTitle: String) {
        XCTAssertTrue(alert.waitForExistence(timeout: 15), "Expected alert to appear")
        let button = alert.buttons[buttonTitle]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Expected alert button '\(buttonTitle)'")

        // On busy CI simulators, tapping an alert button before its presentation
        // animation settles can be swallowed by UIKit. Wait for hittability and
        // retry tapping if the alert remains visible.
        for attempt in 0..<3 {
            let hittable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND isHittable == true"),
                object: button
            )
            _ = XCTWaiter.wait(for: [hittable], timeout: 3)

            if !alert.exists {
                return
            }
            if button.exists {
                button.tap()
            }

            let disappeared = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: alert
            )
            if XCTWaiter.wait(for: [disappeared], timeout: attempt == 2 ? 12 : 4) == .completed {
                return
            }
        }
        XCTFail("Alert did not disappear after tapping '\(buttonTitle)'")
    }

    private func assertCustomSource(_ app: XCUIApplication, exists: Bool) {
        let summary = app.descendants(matching: .any)["settings.sources.summary"].firstMatch
        if !summary.waitForExistence(timeout: 3) {
            for _ in 0..<4 {
                app.swipeDown()
                if summary.exists { break }
            }
        }
        if !summary.exists {
            for _ in 0..<4 {
                app.swipeUp()
                if summary.exists { break }
            }
        }
        let predicate = NSPredicate(format: "label CONTAINS %@", "UI测试自定义源")
        let element = app.descendants(matching: .any).matching(predicate).firstMatch
        if exists {
            XCTAssertTrue(element.waitForExistence(timeout: 10))
        } else {
            let disappeared = NSPredicate(format: "exists == false")
            let exp = expectation(for: disappeared, evaluatedWith: element)
            XCTAssertEqual(XCTWaiter.wait(for: [exp], timeout: 10), .completed)
        }
    }
}
