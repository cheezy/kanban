import XCTest

/// The pull request gate's UI check: sign in, open each tab and see its
/// content, open a review. It runs no accessibility audit, since the audit
/// judges differently between Xcode versions and CI's runners build with an
/// older one than this Mac (docs/ios-ci.md). The other suites audit every
/// screen, here before each task's commit and in CI's nightly run.
final class SmokeUITests: XCTestCase {
    /// Each tab with an element only its content shows.
    private static let tabs: [(tab: String, content: String)] = [
        ("Now", "now-filter"),
        ("Review", "review-open"),
        ("Boards", "board-picker"),
        ("Agents", "agent-row")
    ]

    @MainActor
    func testSignsInAndOpensEachTab() {
        let app = launchSignedIn()

        for (tab, content) in Self.tabs {
            // The Agents tab's columns can hide an iPad's sidebar.
            app.revealSidebar()
            let control = app.tabControl(tab)
            XCTAssertTrue(control.waitForExistence(timeout: 30), "no \(tab) tab")
            control.tap()

            let title = app.staticTexts["tab-title"]
            XCTAssertTrue(title.wait(for: \.label, toEqual: tab, timeout: 15), "the \(tab) tab did not open")
            XCTAssertTrue(
                app.descendants(matching: .any)[content].firstMatch.waitForExistence(timeout: 15),
                "the \(tab) tab shows no \(content)"
            )
        }
    }

    @MainActor
    func testOpensAReview() {
        let app = launchSignedIn()
        openFirstReview(app)
        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 15), "the review did not open")
    }
}
