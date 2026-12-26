import XCTest

final class CoreFlowUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testMainTabNavigationAndPrivacyToggle() {
        let app = launchFullFixture()

        // 1. Bookshelf loads offline fixture book
        let continueBtn = app.buttons["bookshelf.hero.continueReading"]
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 15), "Bookshelf hero continue button should appear")

        // 2. Switch across all four main tabs without crash
        tapTab(title: "探索", in: app)
        captureScreen("探索")
        tapTab(title: "书源", in: app)
        captureScreen("书源")
        tapTab(title: "我的", in: app)
        captureScreen("我的书房")

        // 3. Verify online search suggestion privacy toggle exists on Settings tab
        let suggestToggle = app.switches["settings.privacy.onlineSuggestions"]
        if !suggestToggle.waitForExistence(timeout: 5) {
            for _ in 0..<6 {
                app.swipeUp()
                if suggestToggle.exists { break }
            }
        }
        XCTAssertTrue(suggestToggle.waitForExistence(timeout: 5), "Online search suggestions toggle should be reachable")

        // 4. Return to Bookshelf
        tapTab(title: "书架", in: app)
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 10), "Bookshelf should remain intact after tab switching")
    }

    func testReaderHUDMorePopoverAndTOCFlow() {
        let app = launchFullFixture()

        // 1. Open offline fixture book into ReaderView
        let continueBtn = app.buttons["bookshelf.hero.continueReading"]
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 15), "Bookshelf continue reading button must appear")
        captureScreen("书架")
        continueBtn.tap()

        // 2. Reveal Reader HUD by tapping screen center (works in both vertical scroll and Duo spread modes)
        let moreButton = app.buttons["reader.top.more"]
        let backButton = app.buttons["reader.top.back"]
        let content = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'reader.area.'")).firstMatch
        XCTAssertTrue(content.waitForExistence(timeout: 12), "Offline chapter content did not appear")
        let chapter1Header = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "第一章 初入云卷")).firstMatch
        XCTAssertTrue(chapter1Header.waitForExistence(timeout: 8), "Offline fixture Chapter 1 header should render")
        captureScreen("阅读正文")
        revealReaderHUD(moreButton: moreButton, in: app)

        XCTAssertTrue(backButton.waitForExistence(timeout: 5), "Top bar back button should be visible")
        XCTAssertTrue(app.buttons["reader.top.bookmark"].waitForExistence(timeout: 5), "Top bar bookmark button should be visible")
        XCTAssertTrue(app.buttons["reader.bottom.toc"].waitForExistence(timeout: 5), "Bottom bar TOC button should be visible")
        XCTAssertTrue(app.buttons["reader.bottom.settings"].waitForExistence(timeout: 5), "Bottom bar settings button should be visible")

        captureScreen("阅读工具栏")
        let paper = app.buttons["reader.bottom.paper"]
        XCTAssertTrue(paper.waitForExistence(timeout: 5))
        let originalLabel = paper.label
        paper.tap()
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@ AND exists == true", originalLabel), object: paper
        )
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
        captureScreen("切换日夜主题")
        paper.tap()
        let restored = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", originalLabel), object: paper
        )
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 5), .completed)

        app.buttons["reader.bottom.settings"].tap()
        let done = app.buttons["reader.settings.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        captureScreen("排版面板")
        done.tap()
        let settingsClosed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: done
        )
        XCTAssertEqual(XCTWaiter.wait(for: [settingsClosed], timeout: 6), .completed)
        revealReaderHUD(moreButton: moreButton, in: app)

        // 3. Open in-app Liquid Glass "More" popover and verify topBar does NOT collapse
        moreButton.tap()
        let morePopover = app.descendants(matching: .any)["reader.morePopover"].firstMatch
        XCTAssertTrue(morePopover.waitForExistence(timeout: 6), "In-app Liquid Glass more popover must appear")
        XCTAssertTrue(backButton.exists, "Top bar must not collapse when more popover opens")

        // 4. Close popover cleanly by toggling the more button again
        moreButton.tap()
        let popoverDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: morePopover
        )
        XCTAssertEqual(XCTWaiter.wait(for: [popoverDismissed], timeout: 6), .completed, "More popover should dismiss cleanly")

        // 5. Open TOC sheet and switch to Chapter 2
        app.buttons["reader.bottom.toc"].tap()
        let tocDone = app.buttons["完成"]
        XCTAssertTrue(tocDone.waitForExistence(timeout: 8), "TOC sheet should present cleanly")
        let chapter2Button = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "第二章")).firstMatch
        let chapter2 = chapter2Button.waitForExistence(timeout: 4)
            ? chapter2Button
            : app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "第二章")).firstMatch
        XCTAssertTrue(chapter2.waitForExistence(timeout: 8), "TOC should list Chapter 2 of the offline fixture book")
        chapter2.tap()

        let tocDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: tocDone
        )
        if XCTWaiter.wait(for: [tocDismissed], timeout: 3) != .completed {
            // Retry once after sheet presentation & scroll-to-current animations finish settling.
            if chapter2.exists {
                chapter2.tap()
            }
            let tocDismissedRetry = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: tocDone
            )
            XCTAssertEqual(XCTWaiter.wait(for: [tocDismissedRetry], timeout: 8), .completed, "TOC sheet should dismiss after selecting Chapter 2")
        }
        let chapter2Header = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "第二章 藏经问道")).firstMatch
        XCTAssertTrue(chapter2Header.waitForExistence(timeout: 8), "Reader should switch to Chapter 2 after TOC selection")

        // 6. Re-open HUD and navigate back to Bookshelf
        revealReaderHUD(moreButton: moreButton, in: app)
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 15), "Returning from reader should land cleanly on Bookshelf")
    }

    private func captureScreen(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launchFullFixture() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing-full"]
        app.launch()
        return app
    }

    private func tapTab(title: String, in app: XCUIApplication) {
        let tabBarBtn = app.tabBars.buttons[title]
        if tabBarBtn.exists && tabBarBtn.isHittable {
            tabBarBtn.tap()
            return
        }
        let anyBtn = app.buttons[title].firstMatch
        if anyBtn.exists && anyBtn.isHittable {
            anyBtn.tap()
            return
        }
        if tabBarBtn.waitForExistence(timeout: 2) && tabBarBtn.isHittable {
            tabBarBtn.tap()
            return
        }
        XCTAssertTrue(anyBtn.waitForExistence(timeout: 8), "Expected tab button '\(title)' to exist")
        anyBtn.tap()
    }

    private func revealReaderHUD(moreButton: XCUIElement, in app: XCUIApplication) {
        if moreButton.waitForExistence(timeout: 2) { return }
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<4 {
            center.tap()
            if moreButton.waitForExistence(timeout: 3) {
                return
            }
        }
        XCTFail("Reader HUD failed to appear after tapping screen center")
    }
}
