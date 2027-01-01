import XCTest

/// Request changes from the review screen after a stub sign-in, which
/// answers from the shared fixtures. The first test opens the review and the
/// sheet by taps, from the Review queue;
/// `testAPlanThatLapsedFitsTheLargestTextInGerman` launches into the review
/// and opens the sheet by tapping, in German at the largest text; the rest
/// launch straight into the sheet (`launchIntoReview(requestChanges:)`, W3013).
final class RequestChangesUITests: XCTestCase {
    /// The sheet opens with Send off, a chip adds the failed verdict's note,
    /// Send shows the Changes requested toast with decision 10's copy, and
    /// Next opens the next review, whose Request changes is live again.
    @MainActor
    func testRequestsChangesFromAReview() throws {
        let app = launchSignedIn()
        openFirstReview(app)
        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 10), "the review did not open")

        let requestChanges = app.buttons["review-request-changes"].firstMatch
        XCTAssertTrue(requestChanges.waitForExistence(timeout: 10), "no Request changes button")
        XCTAssertTrue(requestChanges.isEnabled, "Request changes is disabled")
        requestChanges.tap()

        let title = app.staticTexts["sheet-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the sheet did not open")
        XCTAssertEqual(title.label, "Request changes")
        let send = app.buttons["changes-send"].firstMatch
        XCTAssertFalse(send.isEnabled, "Send is enabled with no text")
        XCTAssertEqual(
            app.staticTexts["changes-footnote"].label,
            "Claude gets this note. The task stays in Review until the changes are picked up."
        )
        try app.auditAccessibility(ignoringSheetIssues)

        let chip = app.buttons["changes-add-patterns"].firstMatch
        XCTAssertTrue(chip.exists, "no chip for the failed Patterns verdict")
        XCTAssertEqual(chip.label, "Add the Patterns finding")
        chip.tap()
        let text = app.textViews["changes-text"].firstMatch
        XCTAssertEqual(text.value as? String, "One view model reads the store directly.")
        XCTAssertFalse(chip.isEnabled, "the chip can add its note twice")
        XCTAssertTrue(send.isEnabled, "Send is disabled with text")
        // The used chip reads in ink-3, which must still reach 4.5:1.
        try app.auditAccessibility(ignoringSheetIssues)
        send.tap()

        let toast = app.descendants(matching: .any)["review-changes-toast"].firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 10), "no Changes requested toast")
        XCTAssertFalse(title.exists, "the sheet stayed open")
        XCTAssertEqual(
            app.staticTexts["review-changes-requested"].label,
            "Changes requested. W101 is waiting for Claude to pick up the changes."
        )
        XCTAssertFalse(requestChanges.isEnabled, "Request changes is still live after the request")
        try app.auditAccessibility(ignoringKnownContrast)

        let next = app.buttons["review-next"].firstMatch
        XCTAssertTrue(next.isHittable, "Next cannot be tapped")
        next.tap()

        // The fixtures answer every review alike, so a new review shows as a
        // new model: no toast, and Request changes live again.
        XCTAssertTrue(toast.waitForNonExistence(timeout: 10), "the toast stayed after Next")
        let live = expectation(
            for: NSPredicate(format: "isEnabled == true"),
            evaluatedWith: app.buttons["review-request-changes"].firstMatch
        )
        wait(for: [live], timeout: 10)
    }

    /// At the largest text in German, where labels run longest, the sheet
    /// stacks its title, Cancel and Send each on its own line, both can be
    /// tapped, neither label wraps, and it passes the audit, Dynamic Type
    /// included.
    @MainActor
    func testFitsTheLargestTextInGerman() throws {
        let app = launchIntoReview(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL", requestChanges: true)

        let title = app.staticTexts["sheet-title"]
        XCTAssertEqual(title.label, "Änderungen anfordern")
        let cancel = app.buttons["changes-cancel"].firstMatch
        let send = app.buttons["changes-send"].firstMatch
        XCTAssertTrue(cancel.isHittable, "Cancel cannot be tapped")
        XCTAssertTrue(send.isHittable, "Send cannot be tapped")
        XCTAssertLessThanOrEqual(title.frame.maxY, cancel.frame.minY, "the title is not above Cancel and Send")
        // Each on its own line, so neither word breaks: side by side on an
        // iPhone, "Abbrechen" broke onto a second line and stood taller than
        // Send.
        XCTAssertLessThanOrEqual(cancel.frame.maxY, send.frame.minY, "Cancel and Send share a line")
        XCTAssertEqual(cancel.frame.height, send.frame.height, accuracy: 1, "Cancel's label wraps")
        try app.auditAccessibility(ignoringSheetIssues)

        // An iPad's form sheet is shorter than the screen, so what lies past
        // its edge above is audited once scrolled into view: the chip, then
        // the rest of the sheet down to its footnote, the dictation hint
        // between them.
        let sheet = app.sheetScrollView
        // The field covers the sheet's middle and scrolls on its own, so
        // the drags run in the sheet's left margin.
        for target in [app.buttons["changes-add-patterns"].firstMatch, app.staticTexts["changes-footnote"]] {
            let part = app.scroll(target, intoAuditedPartOf: sheet, excusing: .none, across: 0.03)
            XCTAssertTrue(part.contains(target.frame), "\(target.identifier) was not scrolled into the sheet")
            try app.auditAccessibility(skipping: .dynamicType, ignoringSheetIssues)
        }
    }

    /// Cancel closes the sheet the launch opened and sends nothing, and
    /// Request changes can be tapped again.
    @MainActor
    func testCancelSendsNothing() throws {
        let app = launchIntoReview(requestChanges: true)
        let title = app.staticTexts["sheet-title"]
        app.buttons["changes-add-patterns"].firstMatch.tap()

        app.buttons["changes-cancel"].firstMatch.tap()

        XCTAssertTrue(title.waitForNonExistence(timeout: 10), "Cancel did not close the sheet")
        XCTAssertFalse(app.descendants(matching: .any)["review-changes-toast"].exists, "Cancel sent the notes")
        let requestChanges = app.buttons["review-request-changes"].firstMatch
        XCTAssertTrue(requestChanges.waitForExistence(timeout: 10), "no Request changes button")
        XCTAssertTrue(requestChanges.isEnabled, "Request changes is off after Cancel")
        XCTAssertTrue(requestChanges.wait(for: \.isHittable, toEqual: true, timeout: 10), "Request changes cannot be tapped after Cancel")
    }

    /// A note typed on the review's notification that was not sent opens in the
    /// sheet, ready to send, and sending it requests the changes. Audited in
    /// both appearances, each on a fresh launch (W3455).
    @MainActor
    func testAKeptNoteFillsTheSheetAndCanBeSent() throws {
        try forEachAppearance {
            let app = launchIntoReview(keptNote: true)

            XCTAssertEqual(app.textViews["changes-text"].firstMatch.value as? String, "Please add a test for the empty cart.")
            XCTAssertTrue(app.buttons["changes-add-patterns"].firstMatch.isEnabled, "the kept note used up the chip")
            let send = app.buttons["changes-send"].firstMatch
            XCTAssertTrue(send.isEnabled, "Send is disabled with the kept note")
            try app.auditAccessibility(ignoringSheetIssues)

            send.tap()
            let toast = app.descendants(matching: .any)["review-changes-toast"].firstMatch
            XCTAssertTrue(toast.waitForExistence(timeout: 10), "the kept note was not sent")
        }
    }

    /// At the largest text in German the field holds the kept note, and Cancel
    /// and Send can both be tapped (W3455).
    @MainActor
    func testAKeptNoteFitsTheLargestTextInGerman() throws {
        let app = launchIntoReview(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL", keptNote: true)

        XCTAssertEqual(app.textViews["changes-text"].firstMatch.value as? String, "Please add a test for the empty cart.")
        XCTAssertTrue(app.buttons["changes-cancel"].firstMatch.isHittable, "Cancel cannot be tapped")
        let send = app.buttons["changes-send"].firstMatch
        XCTAssertTrue(send.isHittable, "Send cannot be tapped")
        XCTAssertTrue(send.isEnabled, "Send is disabled with the kept note")
        try app.auditAccessibility(ignoringSheetIssues)
    }

    /// When the plan lapsed while the review was open, Send says so with the
    /// locked panel's words and offers the plans, keeps the notes and the
    /// sheet, and requests no changes. Audited in both appearances, each on a
    /// fresh launch (W2969).
    @MainActor
    func testAPlanThatLapsedOffersThePlans() throws {
        try forEachAppearance {
            let app = launchIntoReview(arguments: ["-StrideStubPlanRequired"], requestChanges: true)

            let (problem, plans) = sendAfterThePlanLapsed(app)
            XCTAssertEqual(problem.label, "The app is part of the Organization plan")
            XCTAssertEqual(plans.label, "See the plans")
            XCTAssertTrue(app.staticTexts["sheet-title"].exists, "the sheet closed")
            XCTAssertEqual(app.textViews["changes-text"].firstMatch.value as? String, "One view model reads the store directly.")
            XCTAssertFalse(app.descendants(matching: .any)["review-changes-toast"].exists, "the changes were requested")
            try app.auditAccessibility(ignoringSheetIssues)
        }
    }

    /// In German at the largest text, the sheet's plan title and its link
    /// fit: the link can be tapped, and the audit passes, Dynamic Type
    /// included (W2969). It does not prove the title's hyphen, which no
    /// drawing reads in the sheet; `planNoticeHyphenatesInGerman` draws it
    /// in the review's notice, through the same `HyphenatingText`. It opens
    /// the sheet by scrolling to Request changes and tapping it, the one test
    /// that does so in German at the largest text, where the review's
    /// buttons come after its content (W3013).
    @MainActor
    func testAPlanThatLapsedFitsTheLargestTextInGerman() throws {
        let app = launchIntoReview(
            locale: "de",
            textSize: "UICTContentSizeCategoryAccessibilityXXXL",
            arguments: ["-StrideStubPlanRequired"]
        )
        let requestChanges = app.buttons["review-request-changes"].firstMatch
        XCTAssertTrue(requestChanges.waitForExistence(timeout: 10), "no Request changes button")
        app.scroll(untilHittable: requestChanges, clearOf: app.tabBars.firstMatch)
        XCTAssertTrue(requestChanges.isHittable, "the Request changes button was not reached")
        requestChanges.tap()
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "the sheet did not open")
        XCTAssertTrue(app.buttons["changes-cancel"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10), "the sheet did not settle")

        let (problem, plans) = sendAfterThePlanLapsed(app)
        XCTAssertEqual(problem.label, "Die App gehört zum Organisationstarif")
        XCTAssertEqual(plans.label, "Tarife ansehen")
        try app.auditAccessibility(ignoringSheetIssues)
    }

    /// A 403 that is not `plan_required`, whose body the client throws,
    /// still says Not allowed in the sheet, offers no plans, keeps the
    /// notes, and requests no changes (W2969).
    @MainActor
    func testAnAccessThatWentSaysNotAllowedWithNoPlans() throws {
        let app = launchIntoReview(arguments: ["-StrideStubPlanRequired", "forbidden"], requestChanges: true)

        let (problem, _) = sendTheFinding(app)
        XCTAssertEqual(problem.label, "You can no longer change this task.")
        XCTAssertFalse(app.descendants(matching: .any)["changes-plans"].firstMatch.exists, "a 403 that is not plan_required offered the plans")
        XCTAssertTrue(app.staticTexts["sheet-title"].exists, "the sheet closed")
        XCTAssertEqual(app.textViews["changes-text"].firstMatch.value as? String, "One view model reads the store directly.")
        XCTAssertFalse(app.descendants(matching: .any)["review-changes-toast"].exists, "the changes were requested")
    }

    /// A 404 to the request closes the sheet and shows the review as gone
    /// from the person's queue (W2969).
    @MainActor
    func testAReviewThatLeftTheQueueShowsItGone() throws {
        let app = launchIntoReview(arguments: ["-StrideStubPlanRequired", "gone"], requestChanges: true)

        sendTheFindingIntoNoProblem(app)
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForNonExistence(timeout: 10), "the sheet stayed open")
        let unavailable = app.descendants(matching: .any)["review-unavailable"].firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 10), "the review was not shown as gone")
    }

    /// Sends the failed Patterns verdict's finding into the stub's 403
    /// `plan_required`, then scrolls the link to the plans, and the problem
    /// above it, into the sheet's audited part: the sheet's problem and its
    /// link, both asserted in that part.
    @MainActor
    private func sendAfterThePlanLapsed(_ app: XCUIApplication) -> (problem: XCUIElement, plans: XCUIElement) {
        let (problem, sheet) = sendTheFinding(app)
        // A link, or a button on iOS 26.
        let plans = app.descendants(matching: .any)["changes-plans"].firstMatch
        XCTAssertTrue(plans.waitForExistence(timeout: 10), "no link to the plans")
        app.scroll(plans, intoAuditedPartOf: sheet, excusing: .none, across: 0.03)
        let part = app.scroll(problem, intoAuditedPartOf: sheet, excusing: .none, across: 0.03)
        XCTAssertTrue(part.contains(problem.frame), "the plan title was not scrolled into the sheet")
        XCTAssertTrue(part.contains(plans.frame), "the link to the plans was not scrolled into the sheet")
        XCTAssertTrue(plans.isHittable, "the link to the plans cannot be tapped")
        return (problem, plans)
    }

    /// Sends the finding, as `sendTheFindingIntoNoProblem` does, and waits
    /// for the sheet's problem: the problem and the sheet.
    @MainActor
    private func sendTheFinding(_ app: XCUIApplication) -> (problem: XCUIElement, sheet: XCUIElement) {
        let sheet = sendTheFindingIntoNoProblem(app)
        let problem = app.staticTexts["changes-problem"].firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 10), "no problem")
        return (problem, sheet)
    }

    /// In the open Request changes sheet, adds the failed Patterns verdict's
    /// finding and taps Send: the sheet.
    @MainActor
    @discardableResult
    private func sendTheFindingIntoNoProblem(_ app: XCUIApplication) -> XCUIElement {
        XCTAssertTrue(app.staticTexts["sheet-title"].exists, "the sheet is not open")
        let sheet = app.sheetScrollView
        let chip = app.buttons["changes-add-patterns"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "no chip for the failed Patterns verdict")
        let chipPart = app.scroll(chip, intoAuditedPartOf: sheet, excusing: .none, across: 0.03)
        XCTAssertTrue(chipPart.contains(chip.frame), "the chip was not scrolled into the sheet")
        XCTAssertTrue(chip.isHittable, "the chip cannot be tapped")
        chip.tap()
        // Back up to Send, which a chip far down the sheet scrolled away,
        // dragging in the sheet's left margin beside the field.
        let send = app.buttons["changes-send"].firstMatch
        let sendPart = app.scroll(send, intoAuditedPartOf: sheet, excusing: .none, across: 0.03)
        XCTAssertTrue(sendPart.contains(send.frame), "Send was not scrolled back into the sheet")
        XCTAssertTrue(send.isHittable, "Send cannot be tapped")
        XCTAssertTrue(send.isEnabled, "Send is disabled with text")
        send.tap()
        return sheet
    }

    /// The sheet's known issues: the iPad's dimmed screen behind it, its
    /// content scrolled past its edge, the card text behind it, and the
    /// screen behind it showing above the iPhone Duo's top edge (W2972).
    @MainActor
    private func ignoringSheetIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isKnownOnSheet || issue.isOnCardMonoText
    }

    /// The review screen's known issues, as `ReviewUITests` ignores them,
    /// and the iPad review workspace's (W2817).
    @MainActor
    private func ignoringKnownContrast(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isKnownOnReviewScreen
    }
}
