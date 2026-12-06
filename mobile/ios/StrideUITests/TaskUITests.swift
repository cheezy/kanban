import XCTest

/// The read-only task, which a stub sign-in opens on the Boards tab in each
/// of its states (`-StrideStubOpenTask`).
final class TaskUITests: XCTestCase {
    /// An archived task shows its spec, the notice and the older-comments
    /// button, audited in both appearances. Each appearance gets a fresh
    /// launch, so the audit never reads a screen still changing colour.
    @MainActor
    func testShowsTheSpecOfAnArchivedTask() throws {
        try forEachAppearance {
            let app = openTask("archived")

            XCTAssertEqual(app.staticTexts["task-name"].label, "Add the member table")
            XCTAssertEqual(app.staticTexts["task-column"].label, "Ready")
            XCTAssertTrue(app.descendants(matching: .any)["task-archived"].firstMatch.exists, "no archived notice")
            XCTAssertEqual(
                app.staticTexts["task-description-text"].label,
                "List the organization's members with their roles."
            )
            XCTAssertEqual(app.staticTexts.matching(identifier: "task-criteria-line").count, 2)
            XCTAssertTrue(app.descendants(matching: .any)["task-key-file"].firstMatch.exists, "no key file")
            let security = app.staticTexts.matching(identifier: "task-security-line")
            XCTAssertEqual(security.count, 1)
            XCTAssertEqual(security.firstMatch.label, "Only organization admins see email addresses")
            XCTAssertTrue(app.descendants(matching: .any)["task-comment"].firstMatch.exists, "no comment")
            XCTAssertTrue(app.buttons["task-older-comments"].firstMatch.exists, "no older-comments button")
            try app.auditAccessibility(ignoringKnownIssues)
        }
    }

    /// A task opened at its top, as a card's tap opens it, shows neither the
    /// decided nor the archived notice, audited in both appearances: the one
    /// state of `-StrideStubOpenTask` no other test opened (W3029).
    @MainActor
    func testOpensAtItsTopInBothAppearances() throws {
        try forEachAppearance {
            let app = openTask("top")

            XCTAssertTrue(app.staticTexts["task-description-text"].waitForExistence(timeout: 10), "no description")
            XCTAssertFalse(app.descendants(matching: .any)["task-decided"].firstMatch.exists, "a decided notice")
            XCTAssertFalse(app.descendants(matching: .any)["task-archived"].firstMatch.exists, "an archived notice")
            try app.auditAccessibility(ignoringKnownIssues)
        }
    }

    /// A review push whose review was decided opens the task saying so above
    /// its spec, audited in both appearances.
    @MainActor
    func testADecidedReviewsTaskSaysSo() throws {
        try forEachAppearance {
            let app = openTask("decided")

            let notice = app.descendants(matching: .any)["task-decided"].firstMatch
            XCTAssertTrue(notice.exists, "no decided notice")
            XCTAssertEqual(notice.label, "Already decided")
            XCTAssertFalse(app.descendants(matching: .any)["task-archived"].firstMatch.exists, "an archived notice")
            try app.auditAccessibility(ignoringKnownIssues)
        }
    }

    /// A task with little but a long description shows all of it, says each
    /// empty section is empty, and reads its key file with no note; the audit
    /// passes in both appearances.
    @MainActor
    func testABareTaskShowsItsEmptyLines() throws {
        try forEachAppearance {
            let app = openTask("bare")

            let description = app.staticTexts["task-description-text"]
            XCTAssertTrue(description.label.hasPrefix("Admins asked for one place"), "the description lost its start")
            XCTAssertTrue(description.label.hasSuffix("who did the work."), "the description was cut short")
            XCTAssertGreaterThan(description.label.count, 500)
            // Laid out in full, over many lines, not cut to one.
            XCTAssertGreaterThan(description.frame.height, 120)
            for empty in ["task-criteria-empty", "task-security-empty", "task-comments-empty"] {
                XCTAssertTrue(app.staticTexts[empty].exists, "no \(empty) line")
            }
            XCTAssertFalse(app.staticTexts["task-key-files-empty"].exists, "the key file is missing")
            let file = app.descendants(matching: .any)["task-key-file"].firstMatch
            XCTAssertTrue(file.exists, "no key file")
            XCTAssertEqual(file.label, "members.ex in lib/kanban_web/live/org_live")
            XCTAssertFalse(app.buttons["task-older-comments"].exists, "an older-comments button with no older comments")
            try app.auditAccessibility(ignoringKnownIssues)
        }
    }

    /// A task that is gone says so and offers the web, which opens in Safari,
    /// and nothing of it shows.
    @MainActor
    func testAGoneTaskOffersTheWeb() throws {
        let app = launchSignedIn(arguments: ["-StrideStubOpenTask", "gone"])

        let gone = app.descendants(matching: .any)["task-gone"].firstMatch
        XCTAssertTrue(gone.waitForExistence(timeout: 30), "no gone state")
        XCTAssertEqual(gone.label, "This task is no longer on your boards.")
        let web = app.buttons["task-open-on-web"].firstMatch
        XCTAssertTrue(web.exists, "no Open on the web button")
        XCTAssertTrue(web.isEnabled, "Open on the web is disabled")
        XCTAssertTrue(web.isHittable, "Open on the web cannot be tapped")
        XCTAssertFalse(app.staticTexts["task-name"].exists, "the gone task still shows its title")
        try app.auditAccessibility(ignoringKnownIssues)

        web.tap()

        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        addTeardownBlock { @MainActor in safari.terminate() }
        // Safari in front is the proof: XCUI reports the app's own state
        // late, 2 to 3 seconds on this Mac's iOS 26.4 and more than 10 in
        // CI's iOS 26.5 (W2814).
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30), "the task did not open on the web")
    }

    /// Opened from a mention at the largest text in German, the screen shows
    /// the comments, and the accessibility audit, with its Dynamic Type and
    /// clipped-text checks, passes.
    @MainActor
    func testOpensAtTheCommentsAtTheLargestTextInGerman() throws {
        let app = openTask("comments", locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        let comment = app.descendants(matching: .any)["task-comment"].firstMatch
        XCTAssertTrue(comment.waitForExistence(timeout: 10), "no comment")
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.intersects(comment.frame), "the screen did not open at the comments")
        // Without the default-text excuse for the iPad sidebar's Settings
        // row: there is no larger text to push it out with.
        try app.auditAccessibility { $0.isKnownOnTaskScreen }
    }

    /// The short mono identifier, the iPad's sidebar rows and the content
    /// under the bars, as the other screens' tests ignore them.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        // At the default text the audit's larger text also pushes the iPad
        // sidebar's Settings row out of its lazy list: every default-text
        // test here failed its Dynamic Type check on the row's "AE" on the
        // iOS 27.2 iPad (A16), 2026-12-04 (D491, W2819).
        issue.isKnownOnTaskScreen || issue.isOnSidebarSettingsPushedOut
    }
}
