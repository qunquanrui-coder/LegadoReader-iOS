import XCTest

final class BookshelfLayoutUITests: XCTestCase {
    func testResumeAndListenAreSeparateVisibleTargets() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--shelf-fixture"]
        app.launch()
        let resume = app.buttons["shelf.resume"]
        let listen = app.buttons["shelf.listen"]
        XCTAssertTrue(resume.waitForExistence(timeout: 15))
        XCTAssertTrue(listen.waitForExistence(timeout: 5))
        XCTAssertTrue(resume.isHittable)
        XCTAssertTrue(listen.isHittable)
        XCTAssertFalse(resume.frame.intersects(listen.frame))
        XCTAssertGreaterThanOrEqual(resume.frame.width, 44)
        XCTAssertGreaterThanOrEqual(listen.frame.width, 44)
        XCTAssertTrue(app.staticTexts["shelf.all"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Bookshelf"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
