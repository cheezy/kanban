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
/// (W2972). Its tests open the review by taps, not with `launchIntoReview`
/// (W3013): each checks the upright layout before anything opens, and on an
/// iPad the file test opens the review only once the iPad lies on its side.
/// The shell presents New task, the Request changes sheet and a Now card's
/// reply outside the change, so none closes, and changes held on their way with
/// `-StrideStubHoldDecision` land during it (W2974, D492).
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
        XCTAssertTrue(chip.wait(for: \.isHittable, toEqual: true, timeout: 10), "the sheet did not settle")
        chip.tap()
        let draft = "One view model reads the store directly."
        let text = app.textViews["changes-text"].firstMatch
        XCTAssertTrue(waitFor(text, value: draft), "the chip did not write the draft")
        text.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "no keyboard for the draft")

        // Presented by the review screen, which each layout builds again,
        // the sheet closed and opened again with its draft, and the keyboard
        // went with it; the shell presents it now (D492).
        try turnOnSide(app)
        XCTAssertTrue(waitFor(text, value: draft), "the draft went when the shell changed layout")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the sheet closed and opened again when the shell changed layout")

        try turnUpright(app)
        XCTAssertTrue(waitFor(text, value: draft), "the draft went when the shell changed back")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the sheet closed and opened again when the shell changed back")
    }

    /// A sheet the shell presents, New task with a title typed, stays open
    /// with its title when the shell changes layout and when it changes
    /// back: the shell holds the sheet outside the switch between the tab
    /// bar and the sidebar, and the sheet keeps its model (W2974).
    @MainActor
    func testASheetStaysOpenThroughAFold() throws {
        let app = try launchUpright()
        openNewTask(app)
        let title = app.textFields["capture-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "no title field")
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 10), "the New task sheet did not settle")
        title.tap()
        let typed = "Show the board's name in the widget"
        title.typeText(typed)
        XCTAssertTrue(waitFor(title, value: typed), "the title was not typed")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "no keyboard for the title")

        // A sheet each layout presented for itself came back with its
        // title but closed and opened again, and the keyboard went with it
        // (W2974 break-it); the shell's one sheet keeps the field typing.
        try turnOnSide(app)
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "New task closed when the shell changed layout")
        XCTAssertTrue(waitFor(title, value: typed), "the title went when the shell changed layout")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the sheet closed and opened again when the shell changed layout")

        try turnUpright(app)
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "New task closed when the shell changed back")
        XCTAssertTrue(waitFor(title, value: typed), "the title went when the shell changed back")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the sheet closed and opened again when the shell changed back")
    }

    /// A Now card's reply with text typed stays open, with its keyboard,
    /// when the shell changes layout and when it changes back: the shell
    /// presents it outside the switch, as it does New task, since a fold
    /// builds the Now screen again (W2974 review).
    @MainActor
    func testAReplyStaysOpenThroughAFold() throws {
        let app = try launchUpright()
        let reply = app.buttons["Reply"].firstMatch
        XCTAssertTrue(app.anyElement("now-cards").waitForExistence(timeout: 15), "no Now cards")
        app.scroll(untilHittable: reply, clearOf: app.tabBars.firstMatch)
        XCTAssertTrue(reply.isHittable, "the Reply button cannot be tapped")
        reply.tap()
        let field = app.textViews["reply-text"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the reply did not open")
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 10), "the reply did not settle")
        field.tap()
        let typed = "Keep the old column for now."
        field.typeText(typed)
        XCTAssertTrue(waitFor(field, value: typed), "the reply was not typed")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "no keyboard for the reply")

        // Presented by the Now screen, which each layout builds again, the
        // reply closed and opened again, and the keyboard went with it.
        try turnOnSide(app)
        XCTAssertTrue(waitFor(field, value: typed), "the reply went when the shell changed layout")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the reply closed and opened again when the shell changed layout")

        try turnUpright(app)
        XCTAssertTrue(waitFor(field, value: typed), "the reply went when the shell changed back")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the reply closed and opened again when the shell changed back")
    }

    /// Changes sent just before a fold keep sending through each new
    /// layout, and land as the shell changes back. The stub
    /// holds the request until the device turns on its side and back
    /// upright (`-StrideStubHoldDecision`), so the changes land while the
    /// upright turn builds the shell again; a screen that made its model
    /// again would show an idle sheet and never the toast, and a sheet the
    /// review screen presented once stayed open over the decided review
    /// (D492). It keeps the animations on in every run, since the race
    /// shows only with them: with them off the test passed eight runs in
    /// eight with the review screen presenting the sheet again, against
    /// eight failures in eight with them on.
    /// That they are sent once, not again by the rebuilt screen,
    /// `ScreenModelsTests.sendingKept` proves by counting the requests
    /// (W2974).
    @MainActor
    func testChangesSentThroughAFoldLandOnce() throws {
        let app = try launchUpright(arguments: ["-StrideStubHoldDecision"], keepingAnimations: true)
        openFirstReview(app)
        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 10), "the review did not open")
        let requestChanges = app.buttons["review-request-changes"].firstMatch
        XCTAssertTrue(requestChanges.waitForExistence(timeout: 10), "no Request changes button")
        requestChanges.tap()
        let chip = app.buttons["changes-add-patterns"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the sheet did not open")
        XCTAssertTrue(chip.wait(for: \.isHittable, toEqual: true, timeout: 10), "the sheet did not settle")
        chip.tap()
        let send = app.buttons["changes-send"].firstMatch
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 10), "Send did not turn on")
        send.tap()
        let cancel = app.buttons["changes-cancel"].firstMatch
        XCTAssertTrue(cancel.wait(for: \.isEnabled, toEqual: false, timeout: 10), "the changes did not start sending")

        try turnOnSide(app)
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "the sheet closed while the changes were on their way")
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "the sheet lost its Cancel when the shell changed layout")
        XCTAssertTrue(send.waitForExistence(timeout: 10), "the sheet lost its Send when the shell changed layout")
        XCTAssertFalse(cancel.isEnabled, "the sheet forgot the changes on their way when the shell changed layout")
        XCTAssertFalse(send.isEnabled, "the sheet could send the changes again after the shell changed layout")

        // The changes land while the upright turn builds the shell again.
        try turnUpright(app)
        let toast = app.descendants(matching: .any).matching(identifier: "review-changes-toast")
        XCTAssertTrue(toast.firstMatch.waitForExistence(timeout: 15), "the changes did not land")
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForNonExistence(timeout: 10), "the sheet stayed after the changes landed")
        // The bar keeps Request changes, off, once the review is decided.
        let again = app.buttons["review-request-changes"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 10), "the review's bar went after the changes landed")
        XCTAssertFalse(again.isEnabled, "the review still offers Request changes")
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
        openFlaggedFile(app)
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
    /// side and signs in, turning the device upright again after the test.
    /// It checks the upright layout first, so the turn on its side proves a
    /// change: a phone display already regular upright, as an unfolded
    /// iPhone Duo's inner display is, shows the sidebar before any turn, and
    /// the test skips there (W2972).
    @MainActor
    private func launchUpright(arguments: [String] = [], keepingAnimations: Bool = false) throws -> XCUIApplication {
        standUpright()
        let layout = XCUIApplication().isPad ? "-StrideStubNarrowLyingDown" : "-StrideStubWideLyingDown"
        let app = launchSignedIn(arguments: [layout] + arguments, keepingAnimations: keepingAnimations)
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
