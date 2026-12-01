import XCTest

/// A change between the tab bar and the sidebar, as folding or unfolding an
/// iPhone Duo makes, builds every screen again; the review and file screens
/// keep their models through it (W2972). XCUI cannot fold a device, so on a
/// phone `-StrideStubWideLyingDown` lays the shell out in a regular width
/// while it lies on its side, and turning it moves the shell between the two
/// layouts. An iPad upright is already regular, so there
/// `-StrideStubNarrowLyingDown` moves it the other way: on its side it shows
/// the tab bar. The iPhone Duo's outer display does not turn, so there the
/// tests skip; the real fold is checked by hand with the simulator's posture
/// (W2972).
final class FoldUITests: XCTestCase {
    /// The Request changes sheet and its draft stay open when the shell
    /// changes layout and when it changes back.
    @MainActor
    func testARequestChangesDraftSurvivesAFold() throws {
        let app = try launchUpright()
        openFirstReview(app)
        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 10), "the review did not open")

        let requestChanges = app.buttons["review-request-changes"].firstMatch
        XCTAssertTrue(requestChanges.waitForExistence(timeout: 10), "no Request changes button")
        requestChanges.tap()
        let chip = app.buttons["changes-add-patterns"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the sheet did not open")
        chip.tap()
        let draft = "One view model reads the store directly."
        let text = app.textViews["changes-text"].firstMatch
        XCTAssertTrue(waitFor(text, value: draft), "the chip did not write the draft")

        try turnOnSide(app)
        XCTAssertTrue(waitFor(text, value: draft), "the draft went when the shell changed layout")

        try turnUpright(app)
        XCTAssertTrue(waitFor(text, value: draft), "the draft went when the shell changed back")
    }

    /// The file screen still shows the file it paged to after each change.
    /// A phone opens it upright and turns on its side. An iPad upright shows
    /// a file beside the spec in the review workspace, so it opens the file's
    /// own screen on its side, where the stub lays it out compact, and turns
    /// upright, where the file screen sits over the workspace (W2817).
    @MainActor
    func testAFileKeepsItsPageThroughAFold() throws {
        let app = try launchUpright()
        if app.isPad {
            try turnOnSide(app)
        }
        openFirstReview(app)
        let flagged = app.descendants(matching: .any)["review-file-flagged"].firstMatch
        XCTAssertTrue(flagged.waitForExistence(timeout: 10), "no flagged file")
        let bar = app.descendants(matching: .any)["review-bottom-bar"].firstMatch
        app.scroll(untilHittable: flagged, clearOf: bar)
        flagged.tap()
        let position = app.staticTexts["diff-position"]
        XCTAssertTrue(position.waitForExistence(timeout: 10), "the file did not open")
        app.buttons["diff-next"].tap()
        XCTAssertTrue(waitFor(position, label: "2 of 3"), "Next file did not show the second file")

        if app.isPad {
            try turnUpright(app)
            XCTAssertTrue(waitFor(position, label: "2 of 3"), "the file screen went back to its first file: \(position.label)")
            try turnOnSide(app)
        } else {
            try turnOnSide(app)
            XCTAssertTrue(waitFor(position, label: "2 of 3"), "the file screen went back to its first file: \(position.label)")
            try turnUpright(app)
        }
        XCTAssertTrue(waitFor(position, label: "2 of 3"), "the file screen went back to its first file: \(position.label)")
    }

    // MARK: Helpers

    /// Launches the app upright with the stub that changes the layout on its
    /// side and signs in, turning the device back as it was after the test.
    /// It checks the upright layout first, so the turn on its side proves a
    /// change: a phone display already regular upright, as an unfolded
    /// iPhone Duo's inner display is, shows the sidebar before any turn, and
    /// the test skips there (W2972).
    @MainActor
    private func launchUpright() throws -> XCUIApplication {
        let orientation = XCUIDevice.shared.orientation
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .portrait
        let app = launchSignedIn(arguments: [XCUIApplication().isPad ? "-StrideStubNarrowLyingDown" : "-StrideStubWideLyingDown"])
        XCTAssertTrue(app.tabControl("Review").waitForExistence(timeout: 30), "the shell did not show")
        let sidebar = app.descendants(matching: .any).matching(identifier: "sidebar-tab").firstMatch
        try XCTSkipIf(!app.isPad && sidebar.exists, "this display is regular upright, so turning it changes nothing")
        try waitForLayout(in: app, sidebar: app.isPad)
        return app
    }

    /// Turns the device on its side, so a phone's shell shows the sidebar
    /// and an iPad's the tab bar.
    @MainActor
    private func turnOnSide(_ app: XCUIApplication) throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        try waitForLayout(in: app, sidebar: !app.isPad)
    }

    /// Turns the device upright, so the shell is back as it launched.
    @MainActor
    private func turnUpright(_ app: XCUIApplication) throws {
        XCUIDevice.shared.orientation = .portrait
        try waitForLayout(in: app, sidebar: app.isPad)
    }

    /// Waits for the sidebar to show or to go. When a phone's sidebar does
    /// not show and the window is still taller than wide, the display did
    /// not turn, and the test is skipped: the iPhone Duo's outer display
    /// kept its 466 by 678 points after the turn (W2972). A window that
    /// turned with no sidebar fails. On an iPad's Review tab upright the
    /// sidebar folds behind the queue's button, so there the review
    /// workspace's spec, which only the regular shell shows, counts as the
    /// sidebar, and so, with a file screen pushed over the spec, does the
    /// file's place shown with no tab bar. An iPad's compact shell must
    /// also show its tab bar, since a pushed file screen hides the spec
    /// whichever shell is up (W2817).
    @MainActor
    private func waitForLayout(in app: XCUIApplication, sidebar: Bool) throws {
        let regularOnly = NSPredicate(format: "identifier IN %@", ["sidebar-tab", "review-workspace-spec"])
        let row = app.descendants(matching: .any).matching(regularOnly).firstMatch
        let tabBar = app.tabBars.firstMatch
        guard sidebar else {
            XCTAssertTrue(row.waitForNonExistence(timeout: 15), "the shell kept the sidebar")
            if app.isPad { XCTAssertTrue(tabBar.waitForExistence(timeout: 15), "the iPad's shell did not show its tab bar") }
            return
        }
        let position = app.anyElement("diff-position")
        let regular = NSPredicate { _, _ in
            row.exists || (app.isPad && position.exists && !tabBar.exists)
        }
        let shown = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: regular, object: nil)], timeout: 15)
        guard shown != .completed else { return }

        let window = app.windows.firstMatch.frame
        // An iPad's shell is regular upright, so only a phone may skip.
        try XCTSkipIf(!app.isPad && window.width < window.height, "this display does not turn, so the stub cannot widen the shell")
        XCTFail("the shell did not show the sidebar")
    }
}
