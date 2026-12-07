import XCTest

/// The review workspace (design TabletReview, W2817): the queue beside a
/// review whose spec sits beside its first file. The stub sign-in answers
/// every review as a 14-file change the server lets a tablet approve
/// (`-StrideStubReviewWorkspace large`), or with no review at all
/// (`-StrideStubReviewWorkspace empty`), with one review waiting until it
/// is decided (`-StrideStubReviewWorkspace last`), and
/// `-StrideStubLargeReview` as a large change no device may approve. Each
/// test skips on a phone, which shows the workspace only laid out regular;
/// an iPad lying down in a compact width (`-StrideStubNarrowLyingDown`)
/// shows the phone's review screen.
final class ReviewWorkspaceUITests: XCTestCase {
    /// Lying down, the detail asks for a pick; the first review then shows
    /// its spec beside its first file, audited, and Approve, which the stub's
    /// Face ID answers, approves all 14 files. The decided review stays
    /// picked with its toast, and upright the spec and the file stack.
    @MainActor
    func testApprovesALargeChangeOnIPad() throws {
        let app = try launchOnIPadLyingDown("only an iPad lets a tablet approve a large change")
        let tab = app.tabControl("Review")
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Review tab")
        tab.tap()
        XCTAssertTrue(app.staticTexts["review-workspace-pick"].waitForExistence(timeout: 15), "the detail does not ask for a pick")

        let row = app.buttons["review-open"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no review in the queue")
        row.tap()

        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 15), "the review did not open beside the queue")
        XCTAssertTrue(row.isSelected, "the queue does not mark the review picked")
        let spec = app.anyElement("review-workspace-spec")
        let diff = app.anyElement("review-workspace-diff")
        XCTAssertTrue(spec.waitForExistence(timeout: 10), "no spec")
        XCTAssertTrue(diff.waitForExistence(timeout: 10), "no file beside the spec")
        XCTAssertTrue(app.staticTexts["diff-path"].waitForExistence(timeout: 10), "the first file did not load")
        XCTAssertLessThanOrEqual(spec.frame.maxX, diff.frame.minX, "the spec is not beside the file")
        XCTAssertTrue(app.anyElement("review-workspace-criterion").exists, "the spec lists no criterion")
        XCTAssertTrue(app.staticTexts["review-workspace-approval-note"].exists, "no word that Approve asks for Face ID")
        XCTAssertFalse(app.anyElement("review-large").exists, "the large-change notice shows on a tablet")
        try app.auditAccessibility(ignoringKnownIssues)

        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 10), "no Approve button")
        XCTAssertTrue(approve.isEnabled, "Approve is disabled for 14 files on an iPad")
        approve.tap()

        let toast = app.anyElement("review-approved-toast")
        XCTAssertTrue(toast.waitForExistence(timeout: 10), "no Approved toast")
        XCTAssertFalse(approve.isEnabled, "Approve is still live after the approval")
        XCTAssertTrue(app.staticTexts["review-title"].exists, "the decided review left the detail")
        XCTAssertFalse(app.staticTexts["review-workspace-approval-note"].exists, "the Face ID note stayed after the approval")

        try assertPathUnderFlag(app)

        XCUIDevice.shared.orientation = .portrait
        let stacked = NSPredicate { _, _ in spec.frame.maxY <= diff.frame.minY }
        let turned = XCTNSPredicateExpectation(predicate: stacked, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [turned], timeout: 10), .completed, "upright, the file is not under the spec")
        // Asked only once the stacked layout shows, so the turn's new layout
        // is what keeps the decision, not the one before it.
        XCTAssertTrue(toast.waitForExistence(timeout: 10), "the decision went when the iPad turned")
        XCTAssertTrue(app.staticTexts["review-title"].exists, "the decided review left the detail when the iPad turned")
    }

    /// A large change the server lets no device approve, in the workspace
    /// lying down: the large-change notice and the web's Approve show, and
    /// the spec says nothing of Face ID, since this device may not approve.
    /// It launches straight into the review (W3013) and checks the iPad's
    /// workspace; a phone laid out regular on its side, whose queue rows
    /// picked nothing on the iPhone 18 Pro, is left to W2817's follow-up,
    /// and `testApprovesALargeChangeOnIPad` picks its review by tapping.
    @MainActor
    func testALargeChangeThisDeviceMayNotApproveShowsTheNotice() throws {
        try turnIPadOnItsSide("this checks the iPad's workspace; a phone laid out regular is left to W2817's follow-up")
        let app = launchIntoReview(arguments: ["-StrideStubLargeReview"])
        let row = app.buttons["review-open"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no review in the queue")
        XCTAssertTrue(row.isSelected, "the queue does not mark the launched review picked")
        XCTAssertTrue(app.anyElement("review-workspace-spec").waitForExistence(timeout: 10), "no spec")

        XCTAssertTrue(app.anyElement("review-large").waitForExistence(timeout: 10), "no large-change notice")
        XCTAssertTrue(app.buttons["review-approve-elsewhere"].firstMatch.exists, "no Approve on the web")
        XCTAssertFalse(app.buttons["review-approve"].firstMatch.exists, "Approve shows for a change this device may not approve")
        XCTAssertFalse(app.staticTexts["review-workspace-approval-note"].exists, "the spec says Face ID approves a change this device may not")
    }

    /// The workspace lying down, launched fresh in each appearance so the
    /// audit never reads a screen still changing colour (W2796). It only
    /// audits, so a run without `--audits` skips it (W3012).
    @MainActor
    func testAuditsTheWorkspaceInBothAppearances() throws {
        try XCTSkipUnless(XCUIApplication.runsAudits, "it only audits, and this run leaves the audits off")
        try turnIPadOnItsSide("only an iPad shows the review workspace upright and lying down")
        try forEachAppearance {
            let app = launchIntoReview(arguments: ["-StrideStubReviewWorkspace", "large"])
            XCTAssertTrue(app.staticTexts["diff-path"].waitForExistence(timeout: 15), "the first file did not load")
            try app.auditAccessibility(ignoringKnownIssues)
        }
    }

    /// In German at the largest text, lying down, the workspace stacks its
    /// parts in one column and its buttons follow the spec, one above the
    /// other; the column is audited at the top and at each step down to the
    /// buttons, then on down to the shortcut footer at its end.
    @MainActor
    func testFitsTheLargestTextInGerman() throws {
        try turnIPadOnItsSide("only an iPad shows the review workspace")
        let app = launchIntoReview(
            locale: "de",
            textSize: "UICTContentSizeCategoryAccessibilityXXXL",
            arguments: ["-StrideStubReviewWorkspace", "large"]
        )
        let spec = app.anyElement("review-workspace-spec")
        XCTAssertTrue(spec.waitForExistence(timeout: 10), "no spec")
        try app.auditAccessibility(ignoringKnownIssues)

        let bar = app.anyElement("review-bottom-bar")
        XCTAssertTrue(bar.exists, "the buttons are not stacked after the spec")
        try app.auditScrolling(downTo: bar, inScrollViewTitled: "review-title", ignoring: ignoringKnownIssues)
        XCTAssertLessThanOrEqual(spec.frame.maxY, bar.frame.minY, "the buttons do not follow the spec")

        let footer = app.anyElement("review-shortcuts")
        XCTAssertTrue(footer.exists, "no shortcut footer at the column's end")
        try app.auditScrolling(downTo: footer, inScrollViewTitled: "review-title", ignoring: ignoringKnownIssues)
    }

    /// With nothing waiting, the detail says the queue is empty rather than
    /// asking for a pick.
    @MainActor
    func testAnEmptyQueueShowsTheEmptyDetail() throws {
        try XCTSkipUnless(XCUIApplication().isPad, "only an iPad shows the review workspace upright")
        let app = launchSignedIn(arguments: ["-StrideStubReviewWorkspace", "empty"])
        let tab = app.tabControl("Review")
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Review tab")
        tab.tap()

        XCTAssertTrue(app.anyElement("review-workspace-empty").waitForExistence(timeout: 15), "no empty detail")
        XCTAssertFalse(app.staticTexts["review-workspace-pick"].exists, "an empty queue asks for a pick")
        try app.auditAccessibility(ignoringKnownIssues)
    }

    /// Deciding the queue's only review empties the workspace once the
    /// queue answers empty (W3035): the decided review goes, with its toast
    /// and Next, and the detail says the queue is empty without the person
    /// pressing Next. The stub's queue holds one review until it is decided;
    /// the app asks for the queue again when it comes back to the front, as
    /// it does after any time away.
    @MainActor
    func testDecidingTheLastReviewEmptiesTheWorkspace() throws {
        try XCTSkipUnless(XCUIApplication().isPad, "only an iPad shows the review workspace beside the queue upright")
        let app = launchIntoReview(arguments: ["-StrideStubReviewWorkspace", "last"])
        approveTheLastReviewAndSeeTheWorkspaceEmpty(app)
        try app.auditAccessibility(ignoringKnownIssues)
    }

    /// The same last review decided on an iPad lying down (W3036), where
    /// the sidebar shows beside the queue and the 599-point detail lays the
    /// spec beside the file, where upright the sidebar folds away and the
    /// narrower detail stacks them: the detail says the queue is empty
    /// without the person pressing Next. The window must still be wider
    /// than tall after the trip to the Home Screen, or the test would only
    /// repeat the upright one.
    @MainActor
    func testDecidingTheLastReviewLyingDownEmptiesTheWorkspace() throws {
        try turnIPadOnItsSide("only an iPad shows the review workspace beside the queue lying down")
        let app = launchIntoReview(arguments: ["-StrideStubReviewWorkspace", "last"])
        XCTAssertTrue(app.anyElement("review-workspace-spec").waitForExistence(timeout: 15), "lying down, the review did not open in the workspace")

        approveTheLastReviewAndSeeTheWorkspaceEmpty(app)

        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height, "the iPad stood up through the trip to the Home Screen")
        try app.auditAccessibility(ignoringKnownIssues)
    }

    /// A file screen over the decided review holds the close until Back
    /// pops it (W3035). The iPad lies down in a compact width
    /// (`-StrideStubNarrowLyingDown`) to push the file over the review, as
    /// a fold leaves it, and stands up beside the queue, which shows the
    /// queue's empty answer before anything is asserted of the detail.
    @MainActor
    func testAFileOverTheDecidedReviewHoldsTheClose() throws {
        let app = try fileOverTheDecidedReviewWithTheQueueEmpty()

        app.backButton(previous: "Review").tap()

        XCTAssertTrue(app.anyElement("review-workspace-empty").waitForExistence(timeout: 15), "Back to the decided review did not close it")
        XCTAssertFalse(app.staticTexts["review-title"].exists, "the decided review is still in the detail")
    }

    /// The phone's review screen keeps its toast and Next once the queue is
    /// empty: only the workspace beside the queue drops a decided review
    /// (W3035). The queue's empty answer shows beside the held file first,
    /// then the iPad lies down in a compact width, the phone's layout, and
    /// Back shows the review screen; standing up again, the workspace finds
    /// the review closable and drops it.
    @MainActor
    func testTheCompactReviewKeepsItsToastAndNext() throws {
        let app = try fileOverTheDecidedReviewWithTheQueueEmpty()

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "lying down did not show the compact shell")
        app.backButton(previous: "Review").tap()
        XCTAssertTrue(app.anyElement("diff-position").waitForNonExistence(timeout: 10), "Back did not leave the file")

        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 10), "the compact shell dropped the decided review")
        XCTAssertTrue(app.anyElement("review-approved-toast").exists, "the toast went once the queue was empty")
        XCTAssertTrue(app.buttons["review-next"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10), "Next cannot be tapped once the queue was empty")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.anyElement("review-workspace-empty").waitForExistence(timeout: 15), "the workspace kept the decided review")
    }

    // MARK: Helpers

    /// Approves the shown review, the stub queue's only one, and brings the
    /// app back to the front, which asks for the queue again, now empty:
    /// the workspace then shows its empty detail, with no review, no Next
    /// and no toast, though nothing pressed Next (W3035, W3036).
    @MainActor
    private func approveTheLastReviewAndSeeTheWorkspaceEmpty(
        _ app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        approveShownReview(app)

        sendToTheBackAndBack(app)

        XCTAssertTrue(app.anyElement("review-workspace-empty").waitForExistence(timeout: 15), "the decided review stayed once the queue was empty", file: file, line: line)
        XCTAssertFalse(app.staticTexts["review-title"].exists, "the decided review is still in the detail", file: file, line: line)
        XCTAssertFalse(app.buttons["review-next"].firstMatch.exists, "Next shows with nothing left to review", file: file, line: line)
        XCTAssertFalse(app.anyElement("review-approved-toast").exists, "the toast stayed after the review went", file: file, line: line)
    }

    /// Launches upright on an iPad beside the queue's one review, approves
    /// it, lies down in a compact width to open its flagged file over it,
    /// stands up again and brings the app back to the front, then waits
    /// until the queue beside the detail shows its empty answer. The file
    /// screen still covers the decided review, which stays. Skips on a
    /// phone, which never shows the queue beside a pushed file.
    @MainActor
    private func fileOverTheDecidedReviewWithTheQueueEmpty() throws -> XCUIApplication {
        try XCTSkipUnless(XCUIApplication().isPad, "only an iPad shows the queue beside a file over the review")
        standUpright()
        let app = launchIntoReview(arguments: ["-StrideStubReviewWorkspace", "last", "-StrideStubNarrowLyingDown"])
        XCTAssertTrue(app.anyElement("review-workspace-spec").waitForExistence(timeout: 15), "upright, the review did not open in the workspace")
        approveShownReview(app)

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "lying down did not show the compact shell")
        openFlaggedFile(app)

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.tabBars.firstMatch.waitForNonExistence(timeout: 15), "upright did not show the shell beside the queue")
        XCTAssertTrue(app.buttons["review-open"].firstMatch.waitForExistence(timeout: 15), "the queue beside the detail does not list the review")

        sendToTheBackAndBack(app)

        XCTAssertTrue(app.anyElement("review-empty").waitForExistence(timeout: 15), "the queue did not answer empty")
        XCTAssertTrue(app.anyElement("diff-position").exists, "the file over the decided review went")
        XCTAssertFalse(app.anyElement("review-workspace-spec").exists, "the review shows where the file was")
        XCTAssertFalse(app.anyElement("review-workspace-empty").exists, "the workspace dropped the review under the file")
        return app
    }

    /// Lying down, the spec beside the queue is narrower than two tiles,
    /// so a file row puts its path on a line of its own under its flag,
    /// rather than beside it, where the pill broke into "flagge" and "d"
    /// on the iPhone Duo's inner display (D490). The row is one element, so
    /// its screenshot tells: the path's ink starts below the pill's red
    /// text, where beside the pill it starts level with it or above.
    @MainActor
    private func assertPathUnderFlag(_ app: XCUIApplication) throws {
        let flagged = app.anyElement("review-file-flagged")
        XCTAssertTrue(flagged.waitForExistence(timeout: 10), "the spec lists no flagged file")
        // Hittable is not enough: the row's screenshot must hold all of it,
        // and on the iPad lying down a hittable row still ran past the
        // window's bottom edge (W2974). The title sits in the header above
        // the spec's own scroll view lying down, so find that by the spec.
        let spec = app.scrollViews.containing(.any, identifier: "review-workspace-spec").firstMatch
        let part = app.scroll(flagged, intoAuditedPartOf: spec, excusing: .navigationAndTab)
        // Lying down the shortcut footer is a bottom inset over the spec's
        // scroll view, which reaches under it, so a row in the part can still
        // sit under the footer; drag it clear, as the inset lets the content.
        let footer = app.anyElement("review-shortcuts")
        if footer.exists, flagged.frame.maxY > footer.frame.minY {
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: part.minX + part.width * 0.4, dy: part.minY + part.height * 0.8))
            let overlap = flagged.frame.maxY - footer.frame.minY
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: 0, dy: -(overlap + 60))),
                withVelocity: .slow,
                thenHoldForDuration: 0.6
            )
        }
        XCTAssertTrue(part.contains(flagged.frame), "the flagged file \(flagged.frame) is not wholly in \(part)")
        XCTAssertTrue(app.windows.firstMatch.frame.contains(flagged.frame), "the flagged file is not wholly on the screen")
        if footer.exists {
            XCTAssertLessThanOrEqual(flagged.frame.maxY, footer.frame.minY, "the flagged file is under the shortcut footer")
        }

        let row = try ElementPixels(of: flagged)
        // Past the selected row's orange bar at its leading edge.
        let text = Int(12 * row.scale)..<row.width
        let pill = try XCTUnwrap(
            ElementPixels.bands(row.rows(where: ElementPixels.isRedInk, inColumns: text), joiningGapsUpTo: 4).first,
            "no flag drawn"
        )
        let path = try XCTUnwrap(row.rows(where: row.isNeutralInk, inColumns: text).first, "no path drawn")
        XCTAssertGreaterThanOrEqual(path, pill.upperBound, "the path starts at row \(path), beside the flag's rows \(pill)")
    }

    /// The review and file screens' known issues, as `ReviewUITests` and
    /// `DiffUITests` ignore them, and the workspace's own
    /// (`isKnownOnReviewWorkspace`).
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isKnownOnSpecAndFile
    }
}
