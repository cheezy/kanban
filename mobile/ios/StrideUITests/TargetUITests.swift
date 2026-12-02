import XCTest

/// The Target screen, which a stub sign-in opens on the Agents tab through
/// `-StrideStubTarget`, from the target fixture: "1.0 launch", at risk, its
/// estimate past its date and its one goal, G88 on Mobile, stalled with
/// Claude stuck.
final class TargetUITests: XCTestCase {
    /// The header, the risk box, the progress, the goal row, the footer and
    /// the web button show, and the audit passes in both appearances, each on
    /// a fresh launch so the audit never reads a screen still changing colour.
    @MainActor
    func testShowsTheTargetWithItsRiskProgressAndGoals() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = openTarget(.open)

            XCTAssertEqual(app.staticTexts["target-name"].label, "1.0 launch")
            XCTAssertTrue(element(app, "target-status").label.contains("At-risk"), "the pill: \(element(app, "target-status").label)")
            XCTAssertFalse(element(app, "target-archived").exists, "a live target shows Archived")
            let dates = app.staticTexts["target-dates"].label
            XCTAssertTrue(dates.contains("Dec 15, 2026") && dates.contains("Dec 19, 2026"), "the dates: \(dates)")
            XCTAssertTrue(element(app, "target-risk").exists, "no risk box")
            let slip = app.staticTexts["target-risk-slip"].label
            XCTAssertTrue(slip.contains("Dec 19, 2026") && slip.contains("Dec 15, 2026"), "the slip sentence: \(slip)")
            let stalled = element(app, "target-risk-stalled").label
            XCTAssertTrue(stalled.contains("G88 · Ship the Stride app"), "the stalled goal: \(stalled)")
            XCTAssertTrue(stalled.contains("Claude") && stalled.contains("Stuck"), "the stalled agent: \(stalled)")
            XCTAssertTrue(element(app, "target-work-done").label.contains("30% · 6 of 20 tasks"), "work done")
            XCTAssertTrue(element(app, "target-estimated-finish").label.contains("Dec 19, 2026"), "estimated finish")
            XCTAssertTrue(app.buttons["target-open-on-web"].exists, "no Open on the web button")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }

            let goal = app.buttons["target-goal"].firstMatch
            app.scroll(untilHittable: goal)
            XCTAssertTrue(goal.label.contains("G88") && goal.label.contains("Ship the Stride app"), "the goal: \(goal.label)")
            XCTAssertTrue(goal.label.contains("Mobile"), "the goal's board: \(goal.label)")
            XCTAssertTrue(goal.label.contains("1 waiting on you"), "the goal's waiting count: \(goal.label)")
            XCTAssertEqual(app.staticTexts["target-goals-summary"].label, "0 of 1 done")
            XCTAssertTrue(app.staticTexts["target-footer"].exists, "no footer")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }
    }

    /// Tapping a goal opens its Goal screen on the Agents tab, and Back
    /// returns to the target.
    @MainActor
    func testTappingAGoalOpensItsGoalScreen() {
        let app = openTarget(.open)

        let goal = app.buttons["target-goal"].firstMatch
        app.scroll(untilHittable: goal)
        goal.tap()
        XCTAssertTrue(app.staticTexts["goal-title"].waitForExistence(timeout: 15), "the goal did not open its screen")
        XCTAssertEqual(app.staticTexts["goal-title"].label, "Ship the Stride app")
        let back = app.backButton()
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no way back to the target")
        back.tap()
        XCTAssertTrue(app.buttons["target-goal"].firstMatch.waitForExistence(timeout: 10), "Back did not return to the target")
    }

    /// A slipped estimate alone shows the box with its slip sentence and no
    /// stalled goal.
    @MainActor
    func testASlippedEstimateAloneShowsTheBoxWithoutGoals() throws {
        let app = openTarget(.slipOnly)

        XCTAssertTrue(element(app, "target-risk").exists, "no risk box")
        XCTAssertTrue(app.staticTexts["target-risk-slip"].exists, "no slip sentence")
        XCTAssertFalse(element(app, "target-risk-stalled").exists, "a stalled goal shows")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }
    }

    /// An archived target shows the Archived pill beside its status, which
    /// VoiceOver reads, and the audit passes in both appearances, each on a
    /// fresh launch.
    @MainActor
    func testAnArchivedTargetShowsArchivedBesideItsStatus() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = openTarget(.archived)

            let archived = element(app, "target-archived")
            XCTAssertTrue(archived.exists, "no Archived pill")
            XCTAssertEqual(archived.label, "Archived")
            XCTAssertTrue(element(app, "target-status").label.contains("At-risk"), "the status pill went")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }
    }

    /// In German at the largest text the Archived pill reads in German and
    /// the header passes the audit.
    @MainActor
    func testAnArchivedTargetReadsInGermanAtTheLargestText() throws {
        let app = openTarget(.archived, locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertEqual(element(app, "target-archived").label, "Archiviert")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }
    }

    /// A target with no goals shows the empty line, no summary and no box.
    @MainActor
    func testATargetWithNoGoalsShowsTheEmptyLine() throws {
        let app = openTarget(.noGoals)

        let empty = app.staticTexts["target-no-goals"]
        app.scroll(untilHittable: empty)
        XCTAssertTrue(empty.exists, "no empty line")
        XCTAssertFalse(app.buttons["target-goal"].exists, "a goal row shows")
        XCTAssertFalse(app.staticTexts["target-goals-summary"].exists, "a goals summary shows")
        XCTAssertFalse(element(app, "target-risk").exists, "an on-track target shows the risk box")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }
    }

    /// The viewed row (the fixture's target 7) opens a Target screen from
    /// the Targets list; the stub answers every target with the owner's
    /// fixture, so this half proves only that the row opens. The Target
    /// screen a read-only viewer gets (`-StrideStubTarget viewer`, owner
    /// false) proves the viewer's copy: the target with its web button and
    /// no not-found line.
    @MainActor
    func testAViewerOpensATargetFromTargets() throws {
        let list = openTargets()
        let viewed = list.buttons.matching(identifier: "targets-row-opens").element(boundBy: 1)
        list.scroll(untilHittable: viewed)
        XCTAssertTrue(viewed.label.contains("SOC 2 evidence"), "the viewed row: \(viewed.label)")
        viewed.tap()
        XCTAssertTrue(list.staticTexts["target-name"].waitForExistence(timeout: 15), "the viewed target did not open")
        XCTAssertTrue(list.buttons["target-open-on-web"].exists, "no Open on the web button")

        let app = openTarget(.viewer)
        XCTAssertEqual(app.staticTexts["target-name"].label, "1.0 launch")
        XCTAssertTrue(element(app, "target-progress").exists, "the target's progress does not show")
        XCTAssertTrue(app.buttons["target-open-on-web"].exists, "no Open on the web button for a viewer")
        XCTAssertFalse(app.staticTexts["target-not-found"].exists, "the not-found line shows")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }
    }

    /// A 404 shows the not-found line, which never says only the owner can
    /// open the target, and none of the target, and the audit passes in both
    /// appearances, each on a fresh launch. Show Goals opens the Goals side
    /// of the Agents tab.
    @MainActor
    func testTheNotFoundStateShowsTheNewCopyInLightAndDark() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        var app = XCUIApplication()
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            app = openNotFound()

            XCTAssertEqual(
                app.staticTexts["target-not-found"].label,
                "This target can't be opened. It is gone, or you can no longer see it."
            )
            XCTAssertFalse(app.staticTexts["target-name"].exists, "the target's name shows")
            XCTAssertFalse(element(app, "target-progress").exists, "the target's progress shows")
            XCTAssertFalse(app.buttons["target-open-on-web"].exists, "the web button shows")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }

        app.buttons["target-show-goals"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["goals-rows"].waitForExistence(timeout: 10), "Show Goals did not open Goals")
        XCTAssertFalse(app.staticTexts["target-not-found"].exists, "the not-found line stays")
    }

    /// At the largest text in German the not-found line reads in German,
    /// its button can be reached, and the audit passes at the top and again
    /// with Show Goals in the window, so nothing clips.
    @MainActor
    func testGermanAtTheLargestTextFitsTheNotFoundCopy() throws {
        let app = openNotFound(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        let line = app.staticTexts["target-not-found"]
        XCTAssertTrue(line.label.hasPrefix("Diese Zielvorgabe lässt sich nicht öffnen."), "the line is not in German: \(line.label)")
        XCTAssertFalse(line.label.contains("Eigentümer"), "the line names the owner: \(line.label)")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        // Bring Show Goals into the part of the Target screen's own scroll
        // view the audit judges in full, so the second audit really judges it.
        let showGoals = app.buttons["target-show-goals"]
        let scrollView = app.scrollViews.containing(.staticText, identifier: "target-not-found").firstMatch
        XCTAssertTrue(scrollView.exists, "no Target scroll view")
        let shown = app.scroll(showGoals, intoAuditedPartOf: scrollView)
        XCTAssertTrue(
            shown.contains(showGoals.frame),
            "Show Goals never came wholly into the audited part: \(showGoals.frame) in \(shown)"
        )
        XCTAssertTrue(showGoals.isHittable, "Show Goals cannot be reached")
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { self.ignoringKnownIssues($0) }
    }

    /// At the largest text in German the screen reads in German, nothing
    /// clips and the audit passes, at the top and at the footer.
    @MainActor
    func testReadsInGermanAtTheLargestText() throws {
        let app = openTarget(.open, locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertTrue(element(app, "target-status").label.contains("Gefährdet"), "the pill is not in German")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        let footer = app.staticTexts["target-footer"]
        app.scroll(untilHittable: footer)
        XCTAssertTrue(app.buttons["target-goal"].firstMatch.exists, "no goal row")
        // The first audit's clipped-text and Dynamic Type checks already
        // scrolled the whole screen; this one checks contrast at the end.
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { self.ignoringKnownIssues($0) }
    }

    // MARK: Helpers

    private enum Stub: String {
        case open
        case viewer
        case noGoals
        case slipOnly
        case archived
    }

    /// Opens the target the stub answers 404, signed in, and waits for the
    /// not-found line.
    @MainActor
    private func openNotFound(locale: String = "en", textSize: String? = nil) -> XCUIApplication {
        let app = launchSignedIn(locale: locale, textSize: textSize, arguments: ["-StrideStubTarget", "notFound"])
        XCTAssertTrue(app.staticTexts["target-not-found"].waitForExistence(timeout: 30), "no not-found line")
        return app
    }

    /// Opens the stub's target signed in and waits for its name.
    @MainActor
    private func openTarget(_ stub: Stub, locale: String = "en", textSize: String? = nil) -> XCUIApplication {
        let app = launchSignedIn(locale: locale, textSize: textSize, arguments: ["-StrideStubTarget", stub.rawValue])
        XCTAssertTrue(app.staticTexts["target-name"].waitForExistence(timeout: 30), "the target did not show")
        return app
    }

    /// The element of any kind marked `identifier`.
    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// The iPad's sidebar rows and the list's Goals count beside the
    /// target, and the content under the bars, as the other screens' tests
    /// ignore them, and on iOS 26 the screen's small status text
    /// (`isOnStatusTextMisjudgedOnIOS26`).
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnSidebarRow || issue.isOnSegmentCount
            || issue.isOnStatusTextMisjudgedOnIOS26
    }
}
