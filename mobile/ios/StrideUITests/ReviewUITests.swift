import XCTest

/// The review screen after a stub sign-in, which answers from the shared
/// fixtures. Most tests launch straight into the queue's first review
/// (`launchIntoReview`); Next reaches it by taps, with the queue behind it
/// (W3013).
final class ReviewUITests: XCTestCase {
    @MainActor
    func testOpensAFlaggedFileFromTheFilesList() throws {
        // The tiles, the failed note and the flagged file in the design's
        // order, audited in both appearances. Each appearance gets a fresh
        // launch, so the audit never reads a screen still changing colour,
        // as the bar's title once read "nearly passed" mid-change (W2796).
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        var app = XCUIApplication()
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            app = launchIntoReview()
            let passed = app.staticTexts["review-passed"]
            XCTAssertTrue(passed.waitForExistence(timeout: 10), "no verdict count")
            XCTAssertEqual(passed.label, "2 of 4 passed")
            try app.auditAccessibility(ignoringKnownContrast)
        }

        openFlaggedFile(app)

        // The fixtures answer every file with the one diff they hold.
        let path = app.staticTexts["diff-path"]
        XCTAssertTrue(path.waitForExistence(timeout: 10), "the flagged file did not open")
        XCTAssertEqual(path.label, "greeting.ex in lib/example")
    }

    @MainActor
    func testShowsTheSectionsInTheDesignsOrder() throws {
        let app = launchIntoReview()

        let ids = ["review-title", "review-summary", "review-verdicts", "review-checks", "review-files"]
        var tops: [CGFloat] = []
        for id in ids {
            let element = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 10), "no \(id)")
            tops.append(element.frame.minY)
        }
        XCTAssertEqual(tops, tops.sorted(), "the sections are out of order")

        let bar = app.buttons["review-request-changes"]
        XCTAssertTrue(bar.exists, "no bottom bar")
        XCTAssertTrue(bar.isEnabled, "Request changes is disabled")
        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 10), "no Approve button")
        XCTAssertTrue(approve.isEnabled, "Approve is disabled")
    }

    /// The stub matches the face, so Approve sends the fixtures' approval and
    /// the toast names the tasks the review held up; Next opens the next
    /// review in the queue, whose Approve is live again.
    @MainActor
    func testApprovingShowsTheToastAndNextOpensTheNextReview() throws {
        let app = openReviewByTaps()

        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 10), "no Approve button")
        approve.tap()

        let toast = app.descendants(matching: .any)["review-approved-toast"].firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 10), "no Approved toast")
        XCTAssertEqual(app.staticTexts["review-approved"].label, "Approved. W102 and W103 can start.")
        XCTAssertFalse(approve.isEnabled, "Approve is still live after the approval")
        try app.auditAccessibility(ignoringKnownContrast)

        let next = app.buttons["review-next"].firstMatch
        XCTAssertTrue(next.isHittable, "Next cannot be tapped")
        next.tap()

        // The fixtures answer every review alike, so a new review shows as a
        // new model: no toast, and Approve live again.
        XCTAssertTrue(toast.waitForNonExistence(timeout: 10), "the toast stayed after Next")
        let live = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: app.buttons["review-approve"].firstMatch)
        wait(for: [live], timeout: 10)
    }

    /// When the face does not match, the person closes the prompt and the
    /// review stays as it was, with nothing sent.
    @MainActor
    func testAFaceThatDoesNotMatchLeavesTheReviewOpen() throws {
        let app = launchIntoReview(arguments: ["-StrideStubApproval", "nomatch"])

        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 10), "no Approve button")
        approve.tap()

        let toast = app.descendants(matching: .any)["review-approved-toast"].firstMatch
        XCTAssertFalse(toast.waitForExistence(timeout: 3), "a face that did not match approved the review")
        XCTAssertFalse(app.descendants(matching: .any)["review-approve-problem"].firstMatch.exists, "a closed prompt showed a problem")
        XCTAssertTrue(app.staticTexts["review-title"].exists, "the review closed")
        XCTAssertTrue(approve.isEnabled, "Approve is off after a closed prompt")
    }

    /// An approval that cannot be made says why above the buttons, leaves
    /// Approve on, and closes with its button.
    @MainActor
    func testAProblemSaysWhyAndCloses() throws {
        let app = launchIntoReview(arguments: ["-StrideStubApproval", "passcode"])

        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 10), "no Approve button")
        approve.tap()

        let problem = app.staticTexts["review-approve-problem"].firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 10), "no problem notice")
        XCTAssertEqual(problem.label, "Set a passcode on this device first. Stride uses it to confirm your approvals.")
        XCTAssertFalse(app.descendants(matching: .any)["review-approved-toast"].firstMatch.exists, "the review was approved")
        XCTAssertTrue(approve.isEnabled, "Approve is off after a problem")
        try app.auditAccessibility(ignoringKnownContrast)

        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.isHittable, "the notice cannot be closed")
        close.tap()
        XCTAssertTrue(problem.waitForNonExistence(timeout: 5), "the notice stayed after Close")
    }

    /// When the plan lapsed while the review was open, Approve says so with
    /// the locked panel's words and offers the plans inside the notice, never
    /// Not allowed, and approves nothing. Audited in both appearances, each
    /// on a fresh launch (W2969).
    @MainActor
    func testAPlanThatLapsedOffersThePlans() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = launchIntoReview(arguments: ["-StrideStubPlanRequired"])

            let approve = app.buttons["review-approve"].firstMatch
            XCTAssertTrue(approve.waitForExistence(timeout: 10), "no Approve button")
            approve.tap()

            let problem = app.staticTexts["review-approve-problem"].firstMatch
            XCTAssertTrue(problem.waitForExistence(timeout: 10), "no problem notice")
            XCTAssertEqual(problem.label, "The app is part of the Organization plan")
            // A link, or a button on iOS 26.
            let plans = app.descendants(matching: .any)["review-plans"].firstMatch
            XCTAssertTrue(plans.waitForExistence(timeout: 10), "no link to the plans")
            XCTAssertTrue(plans.isHittable, "the link to the plans cannot be tapped")
            XCTAssertEqual(plans.label, "See the plans")
            XCTAssertFalse(app.descendants(matching: .any)["review-approved-toast"].firstMatch.exists, "the review was approved")
            XCTAssertTrue(approve.isEnabled, "Approve is off after a plan problem")
            try app.auditAccessibility(ignoringKnownContrast)
        }
    }

    /// A 403 that is not `plan_required`, whose body the client throws,
    /// still says Not allowed, offers no plans, and approves nothing
    /// (W2969).
    @MainActor
    func testAnAccessThatWentSaysNotAllowedWithNoPlans() throws {
        let app = launchIntoReview(arguments: ["-StrideStubPlanRequired", "forbidden"])

        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 10), "no Approve button")
        approve.tap()

        let problem = app.staticTexts["review-approve-problem"].firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 10), "no problem notice")
        XCTAssertEqual(problem.label, "You can no longer change this task.")
        XCTAssertFalse(app.descendants(matching: .any)["review-plans"].firstMatch.exists, "a 403 that is not plan_required offered the plans")
        XCTAssertFalse(app.descendants(matching: .any)["review-approved-toast"].firstMatch.exists, "the review was approved")
        XCTAssertTrue(approve.isEnabled, "Approve is off after Not allowed")
    }

    /// A 404 to the approval shows the review as gone from the person's
    /// queue (W2969). The gone screen draws no decisions, so there is no
    /// notice or toast left to check; `ApproveFlowTests` holds the 404's
    /// `.gone` answer.
    @MainActor
    func testAReviewThatLeftTheQueueShowsItGone() throws {
        let app = launchIntoReview(arguments: ["-StrideStubPlanRequired", "gone"])

        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 10), "no Approve button")
        approve.tap()

        let unavailable = app.descendants(matching: .any)["review-unavailable"].firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 10), "the review was not shown as gone")
    }

    /// In German at the largest text, the plan notice's title and its link
    /// fit: the review passes the audit at the top, Dynamic Type included,
    /// and again with the notice and its link in view, where the link can
    /// be tapped (W2969). `planNoticeHyphenatesInGerman` draws the title's
    /// hyphen.
    @MainActor
    func testAPlanThatLapsedFitsTheLargestTextInGerman() throws {
        let app = launchIntoReview(
            locale: "de",
            textSize: "UICTContentSizeCategoryAccessibilityXXXL",
            arguments: ["-StrideStubPlanRequired"]
        )
        try app.auditAccessibility(ignoringKnownIssuesWithoutBar)

        // At this size the buttons come after the files.
        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 10), "no Approve button")
        app.scroll(untilHittable: approve, clearOf: app.tabBars.firstMatch)
        XCTAssertTrue(approve.isHittable, "the Approve button after the files was not reached")
        approve.tap()

        let problem = app.staticTexts["review-approve-problem"].firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 10), "no problem notice")
        XCTAssertEqual(problem.label, "Die App gehört zum Organisationstarif")
        // A link, or a button on iOS 26.
        let plans = app.descendants(matching: .any)["review-plans"].firstMatch
        XCTAssertTrue(plans.waitForExistence(timeout: 10), "no link to the plans")
        let review = app.scrollViews.containing(.staticText, identifier: "review-title").firstMatch
        app.scroll(plans, intoAuditedPartOf: review, excusing: .navigationAndTab)
        // The title above it too: three German lines can sit under the
        // navigation bar, where the audit excuses them, so the part starts
        // below that bar.
        let part = app.scroll(problem, intoAuditedPartOf: review, excusing: .navigationAndTab)
        XCTAssertTrue(part.contains(problem.frame), "the plan title was not scrolled into the audited part")
        XCTAssertTrue(part.contains(plans.frame), "the link to the plans was not scrolled into the audited part")
        XCTAssertTrue(plans.isHittable, "the link to the plans cannot be tapped")
        XCTAssertEqual(plans.label, "Tarife ansehen")
        // The top audit checked Dynamic Type before the notice showed;
        // repeating it here ran past the audit's time limit in
        // testFitsTheLargestText. The notice's text at the largest size is
        // drawn by planNoticeHyphenatesInGerman, and the sheet's German test
        // audits PlansLink with Dynamic Type.
        try app.auditAccessibility(skipping: .dynamicType, ignoringKnownIssuesWithoutBar)
    }

    /// At the largest text size the audit has no larger size to push the
    /// sections under a bar with, and the buttons follow the files instead
    /// of being pinned, so the whole review is audited without
    /// `isUnderReviewBottomBar`: clipped text anywhere on the screen, the
    /// buttons too, fails here. The audit reaches every section by itself,
    /// scrolling the screen as it goes, so it runs once at the top and once
    /// at the end, where the buttons are.
    @MainActor
    func testFitsTheLargestText() throws {
        let app = launchIntoReview(textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        try app.auditAccessibility(ignoringKnownIssuesWithoutBar)
        // Not pinned over the content: the buttons come after the files.
        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.exists, "no Approve button")
        XCTAssertFalse(approve.isHittable, "the buttons are pinned over the review at the largest text")
        // Into the part the audit judges, above the tab bar's band, by
        // drags sized to the distance (W2976).
        let review = app.scrollViews.containing(.staticText, identifier: "review-title").firstMatch
        let part = app.scroll(approve, intoAuditedPartOf: review, excusing: .navigationAndTab)
        XCTAssertTrue(part.contains(approve.frame), "the Approve button was not scrolled into the audited part")
        XCTAssertTrue(approve.isHittable, "the Approve button after the files was not reached")
        let files = app.descendants(matching: .any)["review-files"].firstMatch
        XCTAssertLessThanOrEqual(files.frame.maxY, approve.frame.minY, "the buttons are not after the files")
        // Request changes too, clear of the bars on every phone, the iPhone
        // Duo's short outer display included (W2974).
        let changes = app.buttons["review-request-changes"].firstMatch
        XCTAssertTrue(changes.exists, "no Request changes button")
        let changesPart = app.scroll(changes, intoAuditedPartOf: review, excusing: .navigationAndTab)
        XCTAssertTrue(changesPart.contains(changes.frame), "Request changes was not scrolled into the audited part")
        XCTAssertTrue(changes.isHittable, "Request changes after the files was not reached")
        // Dynamic Type was checked at the top; repeating it here ran past
        // the audit's time limit.
        try app.auditAccessibility(skipping: .dynamicType, ignoringKnownIssuesWithoutBar)
    }

    /// The short mono identifier and the content under the bars, as the Now
    /// and Shell tests ignore them, the acceptance tile's mono count, the
    /// elements iOS 26 misjudges, the iPad review workspace's (W2817), and
    /// text under the review's bottom bar;
    /// the rest is audited.
    @MainActor
    private func ignoringKnownContrast(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        ignoringKnownIssuesWithoutBar(issue) || issue.isUnderReviewBottomBar
    }

    /// The same, without `isUnderReviewBottomBar`, for the largest text,
    /// where no bar is pinned over the content.
    @MainActor
    private func ignoringKnownIssuesWithoutBar(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnCardMonoText || issue.isOnSidebarRow || issue.isOnCriteriaTile
            || issue.isOnReviewContrastMisjudgedOnIOS26 || issue.isKnownOnReviewWorkspace
    }

    /// Signs in and opens the queue's first review by tapping the Review tab
    /// and its row, with the queue loaded behind it for Next.
    @MainActor
    private func openReviewByTaps() -> XCUIApplication {
        let app = launchSignedIn()
        openFirstReview(app)

        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 10), "the review did not open")
        return app
    }
}
