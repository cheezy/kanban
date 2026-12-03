import XCTest

final class LaunchUITests: XCTestCase {
    @MainActor
    func testLaunchesToAnAccessibleScreen() throws {
        // It audits the first screen and checks nothing else that another
        // suite does not, so a run without `--audits` skips it (W3012).
        try XCTSkipUnless(XCUIApplication.runsAudits, "it only audits, and this run leaves the audits off")
        continueAfterFailure = false
        let app = XCUIApplication()

        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        try app.auditAccessibility()
    }
}
