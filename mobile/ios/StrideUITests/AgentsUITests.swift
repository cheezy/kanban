import XCTest

/// The Agents tab, which a stub sign-in fills from the agents fixture: Claude
/// Opus 4.6 working on W2711, Codex idle, and the goal G88 they work on.
final class AgentsUITests: XCTestCase {
    /// Each agent shows with its pill and what it works on, the count says
    /// how many are busy, the open goal shows with its progress, and the
    /// audit passes in both appearances, each on a fresh launch so the audit
    /// never reads a screen still changing colour.
    @MainActor
    func testShowsEachAgentWithItsPillAndTheOpenGoal() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = openAgents()

            XCTAssertEqual(app.staticTexts["tab-title"].label, "Agents")
            XCTAssertTrue(app.staticTexts["agents-live"].exists, "no Live marker")
            XCTAssertEqual(app.staticTexts["agents-busy"].label, "1 of 2 busy")

            let rows = app.descendants(matching: .any).matching(identifier: "agent-row")
            XCTAssertEqual(rows.count, 2)
            let claude = rows.element(boundBy: 0).label
            XCTAssertTrue(claude.contains("Claude Opus 4.6"), "the first row is not Claude: \(claude)")
            XCTAssertTrue(claude.contains("W2711 · Add the member table"), "Claude's task is missing: \(claude)")
            XCTAssertTrue(claude.contains("Doing"), "Claude's pill does not say Doing: \(claude)")
            let codex = rows.element(boundBy: 1).label
            XCTAssertTrue(codex.contains("Codex") && codex.contains("Idle"), "Codex is not Idle: \(codex)")
            XCTAssertTrue(codex.contains("Last active"), "Codex does not say when it was last active: \(codex)")

            let goal = app.buttons["agents-goal"].firstMatch
            XCTAssertTrue(goal.exists, "no goal")
            XCTAssertTrue(goal.label.contains("G88"), "the goal is not G88: \(goal.label)")
            XCTAssertTrue(goal.label.contains("1 in progress"), "the goal does not count its task in progress: \(goal.label)")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }
    }

    /// The switch opens Targets and Goals, each saying where it is for now
    /// and each audited, with the open goals counted on Goals, and comes
    /// back to the agents.
    @MainActor
    func testTheSwitchOpensTargetsAndGoals() throws {
        let app = openAgents()

        XCTAssertTrue(side(app, "Agents").isSelected, "Agents is not the chosen side")
        XCTAssertEqual(side(app, "Goals").value as? String, "1")

        side(app, "Targets").tap()
        XCTAssertTrue(app.staticTexts["agents-targets"].waitForExistence(timeout: 5), "Targets did not open")
        XCTAssertFalse(app.descendants(matching: .any)["agent-row"].exists, "the agents still show on Targets")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        side(app, "Goals").tap()
        XCTAssertTrue(app.staticTexts["agents-goals"].waitForExistence(timeout: 5), "Goals did not open")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        side(app, "Agents").tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["agent-row"].firstMatch.waitForExistence(timeout: 5),
            "the agents did not come back"
        )
    }

    /// Tapping a goal opens its Goal status screen, pushed on the Agents tab
    /// with a way back.
    @MainActor
    func testAGoalOpensItsStatusScreen() throws {
        let app = openAgents()

        let goal = app.buttons["agents-goal"].firstMatch
        app.scroll(untilHittable: goal)
        goal.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["agent-row"].waitForNonExistence(timeout: 10),
            "the goal did not open its screen"
        )
        let back = app.navigationBars.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label == %@", "BackButton", "Agents")
        ).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no way back to Agents")
        back.tap()
        XCTAssertTrue(app.buttons["agents-goal"].firstMatch.waitForExistence(timeout: 10), "Back did not return to Agents")
    }

    /// At the largest text in German the rows and the goal read in German,
    /// nothing clips, and the audit passes.
    @MainActor
    func testReadsInGermanAtTheLargestText() throws {
        let app = openAgents(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertEqual(app.staticTexts["agents-busy"].label, "1 von 2 beschäftigt")
        let codex = app.descendants(matching: .any).matching(identifier: "agent-row").element(boundBy: 1)
        app.scroll(untilHittable: codex)
        XCTAssertTrue(codex.label.contains("Untätig"), "Codex's pill is not in German: \(codex.label)")
        XCTAssertTrue(codex.label.contains("Zuletzt aktiv"), "Codex's activity is not in German: \(codex.label)")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }
    }

    // MARK: Helpers

    /// Opens the Agents tab signed in through the stub and waits for its rows.
    @MainActor
    private func openAgents(locale: String = "en", textSize: String? = nil) -> XCUIApplication {
        let app = launchSignedIn(locale: locale, textSize: textSize)
        let tab = app.tabControl(locale == "de" ? "Agenten" : "Agents")
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Agents tab")
        tab.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["agent-row"].firstMatch.waitForExistence(timeout: 30),
            "the agents did not show"
        )
        return app
    }

    /// The switch's segment called `label`.
    @MainActor
    private func side(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "agents-side", label)).firstMatch
    }

    /// The switch's Goals count, the iPad's sidebar rows and the content
    /// under the bars, as the other screens' tests ignore them.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnSegmentCount || issue.isOnSidebarRow
    }
}
