import XCTest

@MainActor
final class ScaffoldTests: XCTestCase {
    func testNativeScaffoldLaunches() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.staticTexts["ios-scaffold-title"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }
}
