import XCTest

/// A change too large to approve on a phone, launched straight into after a
/// stub sign-in whose fixtures say `approvable_here` false
/// (`-StrideStubLargeReview`, `launchIntoReview`, W3013).
final class LargeChangeUITests: XCTestCase {
    private static let arguments = ["-StrideStubLargeReview"]

    /// The notice shows the counts above the verdicts, Approve gives way to
    /// Approve on tablet or web, Request changes stays, and the web button
    /// opens the review on the web, outside the app.
    @MainActor
    func testTheWebButtonOpensTheReviewOnTheWeb() throws {
        let app = launchIntoReview(arguments: Self.arguments)

        let notice = app.descendants(matching: .any)["review-large"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "no large-change notice")
        XCTAssertTrue(notice.label.contains("Too large to approve on a phone"), notice.label)
        XCTAssertTrue(notice.label.contains("14 files and 652 changed lines"), notice.label)
        let verdicts = app.descendants(matching: .any)["review-verdicts"].firstMatch
        XCTAssertTrue(verdicts.exists, "no verdicts")
        XCTAssertLessThan(notice.frame.minY, verdicts.frame.minY, "the notice is not above the verdicts")

        XCTAssertFalse(app.buttons["review-approve"].exists, "Approve is still shown")
        let requestChanges = app.buttons["review-request-changes"].firstMatch
        XCTAssertTrue(requestChanges.exists, "no Request changes button")
        XCTAssertTrue(requestChanges.isEnabled, "Request changes is disabled")
        let web = app.buttons["review-approve-elsewhere"].firstMatch
        XCTAssertTrue(web.exists, "no Approve on tablet or web button")
        XCTAssertTrue(web.isEnabled, "Approve on tablet or web is disabled")
        XCTAssertEqual(web.label, "Approve on tablet or web")
        try app.auditAccessibility(ignoringKnownContrast)

        web.tap()

        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        addTeardownBlock { @MainActor in safari.terminate() }
        // Safari in front is the proof: XCUI reports the app's own state
        // late, 2 to 3 seconds on this Mac's iOS 26.4 and more than 10 in
        // CI's iOS 26.5 (W2814).
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30), "the review did not open on the web")
    }

    /// At the largest text in German the notice's text and the web button fit
    /// without a broken word and pass the audit, Dynamic Type included.
    @MainActor
    func testFitsTheLargestTextInGerman() throws {
        let app = launchIntoReview(
            locale: "de",
            textSize: "UICTContentSizeCategoryAccessibilityXXXL",
            arguments: Self.arguments
        )

        let notice = app.descendants(matching: .any)["review-large"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "no large-change notice")
        XCTAssertTrue(notice.label.contains("14 Dateien und 652 geänderte Zeilen"), notice.label)
        // Hittable, not wholly in the audited part: at this size the notice
        // is taller than the part under the expanded German title, so the
        // drags swung it up and down without end (W3013). Slow, held drags,
        // so no fling still coasts when the audit runs (W2796, W2814).
        for _ in 0..<6 where !notice.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).press(
                forDuration: 0.05,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)),
                withVelocity: .slow,
                thenHoldForDuration: 0.6
            )
        }
        try app.auditAccessibility(ignoringKnownContrast)

        // At this size the review's buttons come after its content.
        let web = app.buttons["review-approve-elsewhere"].firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 10), "no Approve on tablet or web button")
        // Wholly in the audited part, not just hittable: on an iPad the audit
        // failed the button's contrast while half of it was still below the
        // screen's edge, once the file list grew to 14 rows (W2801), and on a
        // phone the band over the tab bar would excuse it (W2976). The
        // 14-file review in German at this size runs past the twelve drags'
        // reach of about 5,000 points, so it gets thirty; they stop once the
        // button is in (W3013).
        let review = app.scrollViews.containing(.staticText, identifier: "review-title").firstMatch
        let part = app.scroll(web, intoAuditedPartOf: review, excusing: .navigationAndTab, attempts: 30)
        XCTAssertTrue(part.contains(web.frame), "the web button was not scrolled into the audited part")
        XCTAssertTrue(web.isHittable, "the web button cannot be tapped")
        XCTAssertTrue(app.buttons["review-request-changes"].firstMatch.isEnabled, "Request changes is disabled")
        // Dynamic Type and clipped text were checked at the top, where the
        // audit reaches every section, scrolling to those off the screen.
        // Repeated from here, the clipped-text check scrolled back up the
        // 14-file review to the summary's heading and failed it on an iPad
        // on iOS 27.2, though the heading shows whole there (W2801); Dynamic
        // Type is left out as ReviewUITests leaves it out.
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped], ignoringKnownContrast)
    }

    /// The review screen's known issues, as `ReviewUITests` ignores them,
    /// and the iPad review workspace's (W2817).
    @MainActor
    private func ignoringKnownContrast(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnCardMonoText || issue.isOnSidebarRow || issue.isOnCriteriaTile
            || issue.isOnReviewContrastMisjudgedOnIOS26 || issue.isUnderReviewBottomBar
            || issue.isKnownOnReviewWorkspace
    }
}
