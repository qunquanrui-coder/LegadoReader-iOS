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
        let supplement = app.buttons["settings.sources.supplement"]
        if !supplement.waitForExistence(timeout: 5) {
            for _ in 0..<8 {
                app.swipeUp(velocity: .slow)
                if supplement.exists { break }
            }
        }
        XCTAssertTrue(supplement.exists || app.buttons["补充内置精选书源"].exists)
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
        for _ in 0..<8 {
            if byID.exists && byID.isHittable { byID.tap(); return }
            if byTitle.exists && byTitle.isHittable { byTitle.tap(); return }
            app.swipeUp(velocity: .slow)
        }
        for _ in 0..<8 {
            if byID.exists && byID.isHittable { byID.tap(); return }
            if byTitle.exists && byTitle.isHittable { byTitle.tap(); return }
            app.swipeDown(velocity: .slow)
        }
        XCTFail("The settings action \(id) (\(title)) must be reachable without hidden controls")
    }

    private func dismissResult(_ app: XCUIApplication) {
        let alert = app.alerts["备份与恢复提示"]
        dismissAlert(alert, buttonTitle: "好的")
    }

    private func isValidTapFrame(_ frame: CGRect) -> Bool {
        !frame.isNull
            && !frame.isInfinite
            && frame.minX.isFinite
            && frame.minY.isFinite
            && frame.width.isFinite
            && frame.height.isFinite
            && frame.width > 1
            && frame.height > 1
    }

    private func dismissAlert(_ alert: XCUIElement, buttonTitle: String) {
        XCTAssertTrue(alert.waitForExistence(timeout: 15), "Expected alert to appear")
        let button = alert.buttons[buttonTitle]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Expected alert button '\(buttonTitle)'")

        // Wait for alert presentation animation to produce a valid non-empty frame without
        // polling `isHittable` (on Xcode 27 / iOS 27 simulators, querying `isHittable` on an
        // animating alert button can throw a fatal invalid activation-point error).
        let frameDeadline = Date().addingTimeInterval(6)
        while Date() < frameDeadline {
            if isValidTapFrame(button.frame) {
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))

        for attempt in 0..<4 {
            if !alert.exists {
                return
            }
            if button.exists {
                let frame = button.frame
                if isValidTapFrame(frame) {
                    button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                } else {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.35))
                    continue
                }
            }

            let disappeared = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: alert
            )
            if XCTWaiter.wait(for: [disappeared], timeout: attempt == 3 ? 12 : 4) == .completed {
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
            let disappeared = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: element
            )
            XCTAssertEqual(XCTWaiter.wait(for: [disappeared], timeout: 10), .completed)
        }
    }
}
