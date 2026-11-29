import XCTest

final class LaunchTests: XCTestCase {
    @MainActor
    func testAppLaunches() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.menuBars.firstMatch.waitForExistence(timeout: 5))
        app.terminate()
    }
}
