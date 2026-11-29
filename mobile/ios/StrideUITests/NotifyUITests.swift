import XCTest

/// The Turn on notifications prompt, which a stub sign-in shows once signed in
/// when started with `-StrideStubNotify` (`StubNotify`): the stub's settings
/// hold no time zone, so the prompt shows the device's.
final class NotifyUITests: XCTestCase {
    /// The prompt shows once signed in, with Decisions only chosen and quiet
    /// hours on, and the audit passes in both appearances, each on a fresh
    /// launch so the audit never reads a screen still changing colour.
    @MainActor
    func testShowsOnceSignedInWithDecisionsOnlyChosen() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = openPrompt()

            XCTAssertEqual(app.staticTexts["notify-title"].label, "Hear about it when work is waiting on you")
            let modes = app.buttons.matching(identifier: "notify-mode")
            XCTAssertEqual(modes.count, 2, "the presets")
            XCTAssertTrue(modes.element(boundBy: 0).label.contains("Only when it blocks something"), modes.element(boundBy: 0).label)
            XCTAssertTrue(modes.element(boundBy: 0).isSelected, "Decisions only is not chosen")
            XCTAssertFalse(modes.element(boundBy: 1).isSelected, "Every event is chosen")
            XCTAssertEqual(app.switches["notify-quiet-hours"].value as? String, "1", "quiet hours are off")
            XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "notify-sample").count, 3, "the samples")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }
    }

    /// Not now closes the prompt and leaves the shell.
    @MainActor
    func testNotNowClosesThePrompt() {
        let app = openPrompt()

        app.buttons["notify-not-now"].tap()

        XCTAssertTrue(app.staticTexts["notify-title"].waitForNonExistence(timeout: 10), "the prompt stayed")
        XCTAssertTrue(app.tabControl("Now").waitForExistence(timeout: 10), "no shell behind the prompt")
    }

    /// Turn on closes the prompt once the choices are saved, whether iOS's
    /// permission is given or refused.
    @MainActor
    func testTurnOnClosesThePrompt() {
        for answer in ["grant", "deny"] {
            let app = openPrompt(arguments: ["-StrideStubNotify", answer])

            app.buttons["notify-turn-on"].tap()

            XCTAssertTrue(app.staticTexts["notify-title"].waitForNonExistence(timeout: 10), "the prompt stayed after \(answer)")
            XCTAssertTrue(app.tabControl("Now").waitForExistence(timeout: 10), "no shell after \(answer)")
        }
    }

    /// A save that fails keeps the prompt and says so, and its notice closes.
    @MainActor
    func testAFailedSaveKeepsThePromptAndSaysSo() throws {
        let app = openPrompt(arguments: ["-StrideStubNotify", "fail"])

        app.buttons["notify-turn-on"].tap()

        let notice = app.staticTexts["notify-save-failed"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "no notice of the failed save")
        XCTAssertEqual(notice.label, "Your choices weren't saved. Check your connection and try again.")
        XCTAssertTrue(app.staticTexts["notify-title"].exists, "the prompt closed")
        XCTAssertTrue(app.buttons["notify-turn-on"].isEnabled, "Turn on cannot try again")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }
    }

    /// Quiet hours read as clock times in the device's zone with its name,
    /// in the region's own time style.
    @MainActor
    func testQuietHoursReadInTheDevicesZone() {
        let app = openPrompt(arguments: ["-AppleLocale", "en_GB"], environment: ["TZ": "Asia/Kolkata"])

        let detail = app.staticTexts["notify-quiet-detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10), "no quiet hours line")
        XCTAssertEqual(detail.label, "22:00 to 7:00, India Standard Time")
    }

    /// At the largest text in German everything reads in German, the
    /// answers follow the choices instead of a pinned bar, and the audit
    /// passes at the top and at the end.
    @MainActor
    func testReadsInGermanAtTheLargestText() throws {
        let app = openPrompt(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertEqual(app.staticTexts["notify-title"].label, "Erfahren Sie es, wenn Arbeit auf Sie wartet")
        // A pinned bar would sit above the quiet-hours switch, which at this
        // size starts below the screen; inline, the answers come after it.
        let quietHours = app.switches["notify-quiet-hours"]
        XCTAssertTrue(quietHours.exists, "no quiet hours switch")
        XCTAssertGreaterThanOrEqual(
            app.buttons["notify-turn-on"].frame.minY,
            quietHours.frame.maxY,
            "the answers are pinned over the choices"
        )
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        let notNow = app.buttons["notify-not-now"]
        // The first audit's clipped-text and Dynamic Type checks already
        // scrolled the whole screen; these check contrast on the way down.
        try auditContrast(downTo: notNow, in: app)
        XCTAssertTrue(notNow.isHittable, "Jetzt nicht cannot be reached")
        XCTAssertEqual(notNow.label, "Jetzt nicht")
        XCTAssertTrue(app.buttons["notify-turn-on"].label.contains("Benachrichtigungen aktivieren"))

        notNow.tap()
        XCTAssertTrue(app.staticTexts["notify-title"].waitForNonExistence(timeout: 10), "the prompt stayed")
    }

    // MARK: Helpers

    /// Signs in through the stub with the notifications prompt waiting and
    /// waits for its title.
    @MainActor
    private func openPrompt(
        locale: String = "en",
        textSize: String? = nil,
        arguments: [String] = ["-StrideStubNotify", "grant"],
        environment: [String: String] = [:]
    ) -> XCUIApplication {
        var arguments = arguments
        if !arguments.contains("-StrideStubNotify") { arguments += ["-StrideStubNotify", "grant"] }
        let app = launchSignedIn(locale: locale, textSize: textSize, arguments: arguments, environment: environment)
        XCTAssertTrue(app.staticTexts["notify-title"].waitForExistence(timeout: 30), "the prompt did not show")
        return app
    }

    /// Scrolls the prompt down a third of its height at a time, auditing
    /// contrast after each step, until `end` can be hit. On an iPad the form
    /// sheet is shorter than the screen, and `isPastSheetEdge` ignores text
    /// the sheet does not wholly show, so each part must be audited once
    /// wholly inside it: a step shorter than the sheet makes sure of that for
    /// every part shorter than two thirds of it, on every device, so text
    /// partly past the prompt's top or bottom edge is ignored at each step
    /// (W2811).
    @MainActor
    private func auditContrast(downTo end: XCUIElement, in app: XCUIApplication) throws {
        let prompt = app.scrollViews.containing(.staticText, identifier: "notify-title").firstMatch
        XCTAssertTrue(prompt.exists, "no scrolling prompt")
        for _ in 0..<24 where !end.isHittable {
            let start = prompt.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            start.press(forDuration: 0.05, thenDragTo: prompt.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.37)))
            try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { issue in
                self.ignoringKnownIssues(issue) || issue.isPartlyOutside(scrollViewTitled: "notify-title")
            }
        }
    }

    /// The screen dimmed behind an iPad's form sheet, as the other sheets'
    /// tests ignore it, and on an iPad, whose form sheet is shorter than the
    /// screen, the prompt's text scrolled behind its pinned answers or past
    /// the sheet's edge (W2811).
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isBehindFormSheet || issue.isUnderNotifyAnswers || issue.isPastSheetEdge
    }
}
