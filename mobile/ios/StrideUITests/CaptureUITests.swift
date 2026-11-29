import XCTest

/// The New task sheet (design 6.11) through the stub sign-in, whose boards
/// come from `FixtureAPI.boardsAcrossWorkspaces`: the sheet opens on Mobile,
/// the first board the person can change in the picker's order.
final class CaptureUITests: XCTestCase {
    /// The board picker leaves out the read-only board, Save waits for a
    /// title, a save shows the confirmation of section 6.11, and Cancel then
    /// reads Close.
    @MainActor
    func testSavesATaskToTheBacklog() throws {
        let app = launchSignedIn()
        openNewTask(app, label: "New task")

        let heading = app.staticTexts["sheet-title"]
        XCTAssertEqual(heading.label, "New task")
        let save = app.buttons["capture-save"].firstMatch
        XCTAssertFalse(save.isEnabled, "Save is on without a title")
        let board = app.descendants(matching: .any)["capture-board-name"].firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 10), "no board shown")
        XCTAssertTrue(waitForLabel(board, "Mobile"), "the sheet did not open on Mobile")

        // The picker offers the boards the person can change, and not the
        // read-only Partner launch; choosing Mobile again closes it.
        app.buttons["capture-board"].firstMatch.tap()
        let mobile = pickerRow(app, "Mobile")
        XCTAssertTrue(mobile.waitForExistence(timeout: 10), "the board picker did not open")
        XCTAssertTrue(pickerRow(app, "Sales").exists, "Sales is not offered")
        XCTAssertFalse(pickerRow(app, "Partner launch").exists, "the read-only board is offered")
        mobile.tap()
        XCTAssertTrue(waitForLabel(board, "Mobile"), "choosing Mobile changed the board")

        let title = app.textFields["capture-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "no title field")
        // Audited before a field is tapped: with the keyboard up, the iOS
        // 26.4 iPad's audit fails the empty slots of its suggestion bar,
        // which is system UI (W2800, W2803).
        try app.auditAccessibility { issue in issue.isBehindFormSheet }
        title.tap()
        title.typeText("Show the board's name in the widget")
        XCTAssertTrue(save.isEnabled, "Save stays off with a title")

        save.tap()
        let notice = app.staticTexts["capture-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "no confirmation after the save")
        XCTAssertEqual(
            notice.label,
            "Saved in Mobile Backlog. Add acceptance criteria and key files on the web before you move it to Ready."
        )
        // The title is cleared for the next task, so Save is off again.
        XCTAssertFalse(save.isEnabled, "Save is on after the save")

        let close = app.buttons["capture-cancel"].firstMatch
        XCTAssertEqual(close.label, "Close")
        close.tap()
        XCTAssertTrue(heading.waitForNonExistence(timeout: 10), "Close did not close the sheet")
    }

    /// Offline, the sheet says saving needs a connection and Save stays off
    /// with a title.
    @MainActor
    func testWaitsForAConnectionOffline() throws {
        let app = launchSignedIn(arguments: ["-StrideStubCapture", "offline"])
        openNewTask(app, label: "New task")

        let offline = app.staticTexts["capture-offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 10), "no offline line")
        XCTAssertEqual(offline.label, "Saving needs a connection.")
        try app.auditAccessibility { issue in issue.isBehindFormSheet }

        let title = app.textFields["capture-title"]
        title.tap()
        title.typeText("Show the board's name in the widget")
        XCTAssertFalse(app.buttons["capture-save"].firstMatch.isEnabled, "Save is on offline")
    }

    /// A title the server refuses keeps the sheet open with the server's
    /// reason under the field, and the title as typed.
    @MainActor
    func testShowsTheRefusedTitleUnderTheField() throws {
        let app = launchSignedIn(arguments: ["-StrideStubCapture", "refuse-title"])
        openNewTask(app, label: "New task")

        let title = app.textFields["capture-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "no title field")
        title.tap()
        title.typeText("Show the board's name in the widget")
        app.buttons["capture-save"].firstMatch.tap()

        let error = app.staticTexts["capture-title-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 10), "no field error after the refusal")
        XCTAssertEqual(error.label, "should be at most 255 character(s)")
        XCTAssertEqual(title.value as? String, "Show the board's name in the widget")
        XCTAssertFalse(app.staticTexts["capture-notice"].exists, "a refused title also showed a notice")
        XCTAssertEqual(app.buttons["capture-cancel"].firstMatch.label, "Cancel")
    }

    /// At the largest text in German the sheet stacks its title, Cancel and
    /// Save each on its own line, so no word breaks, and passes the audit.
    @MainActor
    func testFitsTheLargestTextInGerman() throws {
        let app = launchSignedIn(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        openNewTask(app, label: "Neue Aufgabe")

        let heading = app.staticTexts["sheet-title"]
        XCTAssertEqual(heading.label, "Neue Aufgabe")
        let cancel = app.buttons["capture-cancel"].firstMatch
        let save = app.buttons["capture-save"].firstMatch
        XCTAssertTrue(cancel.isHittable, "Cancel cannot be tapped")
        XCTAssertLessThanOrEqual(heading.frame.maxY, cancel.frame.minY, "the title is not above Cancel")
        XCTAssertLessThanOrEqual(cancel.frame.maxY, save.frame.minY, "Cancel and Save share a line")
        XCTAssertEqual(cancel.frame.height, save.frame.height, accuracy: 1, "Cancel's label wraps")
        try app.auditAccessibility { issue in issue.isBehindFormSheet || issue.isPastSheetEdge }

        // What lies past an iPad sheet's edge is audited once scrolled into
        // view, down to the dictation hint, the form's last line.
        let sheet = app.scrollViews.containing(.staticText, identifier: "sheet-title").firstMatch
        let dictate = app.descendants(matching: .any)["capture-dictate"].firstMatch
        for _ in 0..<8 where !sheet.frame.contains(dictate.frame) {
            let start = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.9))
            start.press(forDuration: 0.05, thenDragTo: sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.3)))
        }
        XCTAssertTrue(sheet.frame.contains(dictate.frame), "the dictation hint was not scrolled into view")
        try app.auditAccessibility(skipping: .dynamicType) { issue in
            issue.isBehindFormSheet || issue.isPastSheetEdge
        }
    }

    /// Opens the sheet from the top corner button of the Now tab.
    @MainActor
    private func openNewTask(_ app: XCUIApplication, label: String) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), "no \(label) button")
        button.tap()
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "the sheet did not open")
    }

    @MainActor
    private func waitForLabel(_ element: XCUIElement, _ label: String) -> Bool {
        let matches = NSPredicate(format: "label == %@", label)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: matches, object: element)], timeout: 10) == .completed
    }
}
