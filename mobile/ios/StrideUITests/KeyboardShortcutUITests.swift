import XCTest

/// The review shortcuts from a hardware keyboard (W2818): R opens Request
/// changes on a phone and an iPad, a letter typed in its note is only
/// typed, A approves as the button does, F on the file screen pushed over
/// a review shows the next file, and on the iPad's workspace J and
/// K move the queue's pick and stop at its ends, F shows the next file, the
/// footer shows, and a sheet over the app turns them off. The stub
/// answers every task with the same review, so J and K show only in the
/// queue's pick, which only the iPad shows beside the review. Its tests open
/// the review by tapping the queue's row, not with `launchIntoReview`
/// (W3013): J and K move the queue's pick, and the others prove a shortcut
/// on a review reached from the queue, the way a keyboard user gets there.
final class KeyboardShortcutUITests: XCTestCase {
    @MainActor
    func testROpensRequestChangesAndItsNoteTakesTheLetters() {
        let app = launchSignedIn()
        openFirstReview(app)
        let title = app.staticTexts["review-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), "the review did not open")

        if !app.isPad {
            // A phone lists a review's files as rows, so F pages nothing.
            app.typeKey("f", modifierFlags: [])
            XCTAssertFalse(app.staticTexts["diff-path"].waitForExistence(timeout: 2), "F opened a file on a phone")
            XCTAssertTrue(title.exists, "F left the review on a phone")
        }

        app.typeKey("r", modifierFlags: [])

        let note = app.textViews["changes-text"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10), "R did not open Request changes")
        note.tap()
        app.typeKey("j", modifierFlags: [])
        app.typeKey("r", modifierFlags: [])
        // The note starts a sentence with a capital, so "jr" reads "Jr".
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value ==[c] %@", "jr"), object: note)
        XCTAssertEqual(XCTWaiter().wait(for: [typed], timeout: 10), .completed, "the note did not take the letters: \(String(describing: note.value))")
        XCTAssertTrue(note.exists, "a letter typed in the note closed Request changes")

        app.buttons["changes-cancel"].firstMatch.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 10), "Cancel did not close Request changes")
    }

    @MainActor
    func testAApprovesAsTheButtonDoes() {
        let app = launchSignedIn()
        openFirstReview(app)
        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 15), "no Approve button")
        XCTAssertTrue(approve.isEnabled, "Approve is off for the stub's review")

        app.typeKey("a", modifierFlags: [])

        XCTAssertTrue(app.anyElement("review-approved-toast").waitForExistence(timeout: 10), "A did not approve")
        XCTAssertFalse(approve.isEnabled, "Approve is still live after A approved")
    }

    /// A goes through Face ID as the button does: a face that does not
    /// match leaves the review open and unapproved.
    @MainActor
    func testAWithAFaceThatDoesNotMatchApprovesNothing() {
        let app = launchSignedIn(arguments: ["-StrideStubApproval", "nomatch"])
        openFirstReview(app)
        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 15), "no Approve button")
        XCTAssertTrue(approve.isEnabled, "Approve is off for the stub's review")

        app.typeKey("a", modifierFlags: [])

        let toast = app.anyElement("review-approved-toast")
        XCTAssertFalse(toast.waitForExistence(timeout: 5), "A approved with a face that did not match")
        XCTAssertTrue(app.staticTexts["review-title"].exists, "the review closed")
        XCTAssertTrue(approve.isEnabled, "Approve is off after the face did not match")
    }

    /// A compact window lists a review's files as rows and pushes each
    /// file's screen, where F shows the next, as Next file does. An iPad is
    /// laid out compact on its side (`-StrideStubNarrowLyingDown`). The stub
    /// answers every file with the same diff, so the file's place proves
    /// the page, not its path.
    @MainActor
    func testFShowsTheNextFileOnTheFileScreen() {
        let isPad = XCUIApplication().isPad
        if isPad {
            layOnItsSide()
        }
        let app = launchSignedIn(arguments: isPad ? ["-StrideStubNarrowLyingDown"] : [])
        openFirstReview(app)
        openFlaggedFile(app)
        let position = app.staticTexts["diff-position"]
        XCTAssertTrue(waitFor(position, label: "1 of 3"), "the flagged file is not the first: \(position.label)")

        app.typeKey("f", modifierFlags: [])

        XCTAssertTrue(waitFor(position, label: "2 of 3"), "F did not show the next file: \(position.label)")
    }

    @MainActor
    func testJKAndFOnTheIPadWorkspace() throws {
        let app = try launchWorkspace()
        let rows = app.buttons.matching(identifier: "review-open")
        let count = rows.count
        XCTAssertGreaterThan(count, 2, "the queue holds too few reviews to step through")
        XCTAssertTrue(rows.element(boundBy: 0).isSelected, "the first review is not picked")
        XCTAssertTrue(app.anyElement("review-shortcuts").exists, "no shortcut footer")

        // The stub answers every file with the same diff, so the file's
        // place proves the page, not its path.
        let position = app.anyElement("diff-position")
        XCTAssertTrue(position.waitForExistence(timeout: 10), "no file place beside the spec")
        let firstPlace = position.label
        app.typeKey("f", modifierFlags: [])
        XCTAssertTrue(waitFor(position, labelPasses: { $0 != firstPlace }), "F did not show the next file: \(position.label)")

        // K on the first review stays: J then reaches the second, where a K
        // that wrapped to the last review would leave J on the last.
        app.typeKey("k", modifierFlags: [])
        app.typeKey("j", modifierFlags: [])
        XCTAssertTrue(rows.element(boundBy: 1).wait(for: \.isSelected, toEqual: true, timeout: 10), "K on the first review moved the pick, or J did not")

        // J on the last review stays: K then reaches the one before, where a
        // J that wrapped to the first would leave K on the first.
        let last = rows.element(boundBy: count - 1)
        app.scroll(untilHittable: last)
        last.tap()
        XCTAssertTrue(last.wait(for: \.isSelected, toEqual: true, timeout: 10), "the last review is not picked")
        app.typeKey("j", modifierFlags: [])
        app.typeKey("k", modifierFlags: [])
        XCTAssertTrue(rows.element(boundBy: count - 2).wait(for: \.isSelected, toEqual: true, timeout: 10), "J on the last review moved the pick, or K did not")
    }

    @MainActor
    func testASheetOverTheAppTurnsTheKeysOff() throws {
        let app = try launchWorkspace()
        let rows = app.buttons.matching(identifier: "review-open")
        XCTAssertTrue(rows.element(boundBy: 0).isSelected, "the first review is not picked")

        openNewTask(app)
        let heading = app.staticTexts["sheet-title"]
        // The form sheet's title shows before it finishes sliding in; in the
        // whole suite on the iPad a Cancel tapped then was lost and the sheet
        // stayed. Press nothing until Cancel can be hit.
        let cancel = app.buttons["capture-cancel"].firstMatch
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 10), "New task's Cancel cannot be tapped")
        app.typeKey("j", modifierFlags: [])
        // An empty field reports its placeholder as its value, so check only
        // that the letter is not in it.
        XCTAssertNotEqual(app.textFields["capture-title"].value as? String, "j", "J was typed into New task's title")
        cancel.tap()
        XCTAssertTrue(heading.waitForNonExistence(timeout: 10), "Cancel did not close New task")

        XCTAssertTrue(rows.element(boundBy: 0).isSelected, "J moved the pick behind the New task sheet")
        XCTAssertFalse(rows.element(boundBy: 1).isSelected, "J moved the pick behind the New task sheet")
    }

    /// The iPad's workspace lying down, with the first review picked beside
    /// the queue.
    @MainActor
    private func launchWorkspace() throws -> XCUIApplication {
        let app = try launchOnIPadLyingDown("only an iPad shows the queue beside the review")
        openFirstReview(app)
        XCTAssertTrue(app.staticTexts["diff-path"].waitForExistence(timeout: 15), "the review did not open beside the queue")
        return app
    }
}
