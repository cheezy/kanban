import XCTest

/// The review workspace (design TabletReview, W2817): the queue beside a
/// review whose spec sits beside its first file. The stub sign-in answers
/// every review as a 14-file change the server lets a tablet approve
/// (`-StrideStubReviewWorkspace large`), or with no review at all
/// (`-StrideStubReviewWorkspace empty`), and `-StrideStubLargeReview` as a
/// large change no device may approve. Each test skips on a phone, which
/// shows the workspace only laid out regular.
final class ReviewWorkspaceUITests: XCTestCase {
    /// Lying down, the detail asks for a pick; the first review then shows
    /// its spec beside its first file, audited, and Approve, which the stub's
    /// Face ID answers, approves all 14 files. The decided review stays
    /// picked with its toast, and upright the spec and the file stack.
    @MainActor
    func testApprovesALargeChangeOnIPad() throws {
        try XCTSkipUnless(XCUIApplication().isPad, "only an iPad lets a tablet approve a large change")
        let orientation = XCUIDevice.shared.orientation
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launchSignedIn(arguments: ["-StrideStubReviewWorkspace", "large"])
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
    /// Only on an iPad: a phone on its side with `-StrideStubWideLyingDown`
    /// shows the workspace too, but on the iPhone 18 Pro a tap on a queue
    /// row there picked nothing, which is left to a follow-up (W2817).
    @MainActor
    func testALargeChangeThisDeviceMayNotApproveShowsTheNotice() throws {
        try XCTSkipUnless(XCUIApplication().isPad, "a queue row tapped on a phone laid out regular picks nothing yet")
        let orientation = XCUIDevice.shared.orientation
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launchSignedIn(arguments: ["-StrideStubLargeReview"])
        let tab = app.tabControl("Review")
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Review tab")
        tab.tap()
        XCTAssertTrue(app.staticTexts["review-workspace-pick"].waitForExistence(timeout: 15), "the detail does not ask for a pick")
        let row = app.buttons["review-open"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no review in the queue")
        row.tap()
        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 15), "the review did not open beside the queue")
        XCTAssertTrue(app.anyElement("review-workspace-spec").waitForExistence(timeout: 10), "no spec")

        XCTAssertTrue(app.anyElement("review-large").waitForExistence(timeout: 10), "no large-change notice")
        XCTAssertTrue(app.buttons["review-approve-elsewhere"].firstMatch.exists, "no Approve on the web")
        XCTAssertFalse(app.buttons["review-approve"].firstMatch.exists, "Approve shows for a change this device may not approve")
        XCTAssertFalse(app.staticTexts["review-workspace-approval-note"].exists, "the spec says Face ID approves a change this device may not")
    }

    /// The workspace lying down, launched fresh in each appearance so the
    /// audit never reads a screen still changing colour (W2796).
    @MainActor
    func testAuditsTheWorkspaceInBothAppearances() throws {
        try XCTSkipUnless(XCUIApplication().isPad, "only an iPad shows the review workspace upright and lying down")
        let orientation = XCUIDevice.shared.orientation
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in
            XCUIDevice.shared.orientation = orientation
            XCUIDevice.shared.appearance = appearance
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = launchSignedIn(arguments: ["-StrideStubReviewWorkspace", "large"])
            openFirstReview(app)
            XCTAssertTrue(app.staticTexts["diff-path"].waitForExistence(timeout: 15), "the first file did not load")
            try app.auditAccessibility(ignoringKnownIssues)
        }
    }

    /// In German at the largest text, lying down, the workspace stacks its
    /// parts in one column and its buttons follow the spec, one above the
    /// other; the column is audited at the top and at each step down to the
    /// buttons.
    @MainActor
    func testFitsTheLargestTextInGerman() throws {
        try XCTSkipUnless(XCUIApplication().isPad, "only an iPad shows the review workspace")
        let orientation = XCUIDevice.shared.orientation
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launchSignedIn(
            locale: "de",
            textSize: "UICTContentSizeCategoryAccessibilityXXXL",
            arguments: ["-StrideStubReviewWorkspace", "large"]
        )
        openFirstReview(app, locale: "de")
        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 15), "the review did not open")
        let spec = app.anyElement("review-workspace-spec")
        XCTAssertTrue(spec.waitForExistence(timeout: 10), "no spec")
        try app.auditAccessibility(ignoringKnownIssues)

        let bar = app.anyElement("review-bottom-bar")
        XCTAssertTrue(bar.exists, "the buttons are not stacked after the spec")
        try app.auditScrolling(downTo: bar, inScrollViewTitled: "review-title", ignoring: ignoringKnownIssues)
        XCTAssertLessThanOrEqual(spec.frame.maxY, bar.frame.minY, "the buttons do not follow the spec")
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

    // MARK: Helpers

    /// The review and file screens' known issues, as `ReviewUITests` and
    /// `DiffUITests` ignore them, and the workspace's own
    /// (`isKnownOnReviewWorkspace`).
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnCardMonoText || issue.isOnSidebarRow || issue.isOnCriteriaTile
            || issue.isOnReviewContrastMisjudgedOnIOS26 || issue.isFileNameTitle || issue.isOnFlaggedPill
            || issue.isKnownOnReviewWorkspace
    }
}
