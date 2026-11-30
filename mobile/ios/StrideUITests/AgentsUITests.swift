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

    /// The switch opens Targets and Goals, each audited, with the targets
    /// counted on Targets and the open goals on Goals, and comes back to the
    /// agents.
    @MainActor
    func testTheSwitchOpensTargetsAndGoals() throws {
        let app = openAgents()

        XCTAssertTrue(side(app, "Agents").isSelected, "Agents is not the chosen side")
        XCTAssertEqual(side(app, "Goals").value as? String, "3")
        XCTAssertEqual(side(app, "Targets").value as? String, "2")

        side(app, "Targets").tap()
        XCTAssertTrue(app.descendants(matching: .any)["targets-rows"].waitForExistence(timeout: 5), "Targets did not open")
        XCTAssertFalse(app.descendants(matching: .any)["agent-row"].exists, "the agents still show on Targets")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        side(app, "Goals").tap()
        XCTAssertTrue(app.descendants(matching: .any)["goals-rows"].waitForExistence(timeout: 5), "Goals did not open")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        side(app, "Agents").tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["agent-row"].firstMatch.waitForExistence(timeout: 5),
            "the agents did not come back"
        )
    }

    /// Targets shows a tile per status, each target with its pill, dates
    /// and counts, and the owner-only line on the target the person does
    /// not own; the audit passes in both appearances. Only the owned target
    /// opens, pushed on the Agents tab with a way back.
    @MainActor
    func testTargetsShowEachTargetAndOnlyTheOwnedOneOpens() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        var app = XCUIApplication()
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            app = openTargets()

            // The label style sets the heading in capitals.
            XCTAssertEqual(app.staticTexts["targets-heading"].label, "TARGETS · 1 AT RISK")
            let tiles = app.descendants(matching: .any).matching(identifier: "targets-tile")
            XCTAssertEqual(tiles.count, 4)
            let onTrack = tiles.element(boundBy: 0).label
            XCTAssertTrue(onTrack.hasPrefix("1") && onTrack.contains("On-track"), "the first tile: \(onTrack)")
            let atRisk = tiles.element(boundBy: 1).label
            XCTAssertTrue(atRisk.hasPrefix("1") && atRisk.contains("At-risk"), "the second tile: \(atRisk)")

            let owned = app.buttons["targets-row-owned"]
            XCTAssertTrue(owned.exists, "no owned target")
            XCTAssertTrue(owned.label.contains("1.0 launch") && owned.label.contains("At-risk"), "the owned row: \(owned.label)")
            XCTAssertTrue(owned.label.contains("6 of 20 tasks · 5 goals"), "the owned row's counts: \(owned.label)")
            XCTAssertFalse(owned.label.contains("Only the owner"), "the owned row says only the owner can open it")
            let other = app.descendants(matching: .any)["targets-row"]
            XCTAssertTrue(other.exists, "no target owned by someone else")
            XCTAssertTrue(other.label.contains("SOC 2 evidence") && other.label.contains("On-track"), "the other row: \(other.label)")
            XCTAssertTrue(other.label.contains("Only the owner can open this target"), "no owner-only line: \(other.label)")
            XCTAssertFalse(other.label.contains("est."), "a target with no estimate shows one: \(other.label)")
            XCTAssertFalse(app.buttons["targets-row"].exists, "the other target is a button")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }

        let other = app.descendants(matching: .any)["targets-row"]
        app.scroll(untilHittable: other)
        let back = app.navigationBars.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label == %@", "BackButton", "Agents")
        ).firstMatch
        other.tap()
        // A push would bring a Back button within the wait; none comes. On
        // an iPad the detail beside the list stays empty.
        XCTAssertFalse(back.waitForExistence(timeout: 3), "tapping the other target opened a screen")
        XCTAssertTrue(app.descendants(matching: .any)["targets-rows"].exists, "tapping the other target left Targets")
        if app.isPad {
            XCTAssertTrue(app.staticTexts["status-detail-empty"].exists, "tapping the other target filled the detail")
        }

        let owned = app.buttons["targets-row-owned"]
        app.scroll(untilHittable: owned)
        owned.tap()
        if app.isPad {
            // Beside the sidebar the target fills the detail, and the list
            // stays beside it.
            XCTAssertTrue(app.staticTexts["target-name"].waitForExistence(timeout: 10), "the owned target did not open")
            XCTAssertTrue(app.descendants(matching: .any)["targets-rows"].exists, "the list went")
            return
        }
        XCTAssertTrue(
            app.descendants(matching: .any)["targets-rows"].waitForNonExistence(timeout: 10),
            "the owned target did not open"
        )
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no way back to Targets")
        back.tap()
        XCTAssertTrue(app.buttons["targets-row-owned"].waitForExistence(timeout: 10), "Back did not return to Targets")
    }

    /// At the largest text in German, Targets reads in German, nothing clips
    /// and the audit passes, at the top and with the last row in view.
    @MainActor
    func testTargetsReadInGermanAtTheLargestText() throws {
        let app = openTargets(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertEqual(app.staticTexts["targets-heading"].label, "ZIELVORGABEN · 1 GEFÄHRDET")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        let other = app.descendants(matching: .any)["targets-row"]
        app.scroll(untilHittable: other)
        XCTAssertTrue(other.label.contains("Nur der Eigentümer"), "the owner-only line is not in German: \(other.label)")
        XCTAssertTrue(other.label.contains("Im Plan"), "the pill is not in German: \(other.label)")
        XCTAssertTrue(
            app.staticTexts["targets-footer"].label.contains("Zeitzone"),
            "the footer is not in German: \(app.staticTexts["targets-footer"].label)"
        )
        // Audited with the other row in view, not scrolled to the footer: at
        // the very end the contrast check ran out of time on every run
        // (code -56), even after the scroll settled. The first audit's
        // clipped-text check already scrolled the whole screen.
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { self.ignoringKnownIssues($0) }
    }

    /// Tapping a goal opens its Goal status screen, pushed on the Agents tab
    /// with a way back on a phone, and in the detail beside the list on an
    /// iPad.
    @MainActor
    func testAGoalOpensItsStatusScreen() throws {
        let app = openAgents()

        let goal = app.buttons["agents-goal"].firstMatch
        app.scroll(untilHittable: goal)
        goal.tap()
        if app.isPad {
            XCTAssertTrue(app.staticTexts["goal-title"].waitForExistence(timeout: 15), "the goal did not open beside the list")
            XCTAssertTrue(app.descendants(matching: .any)["agent-row"].firstMatch.exists, "the list went")
            return
        }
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

    /// Opens the Agents tab and switches to Targets, waiting for its rows.
    @MainActor
    private func openTargets(locale: String = "en", textSize: String? = nil) -> XCUIApplication {
        let app = openAgents(locale: locale, textSize: textSize)
        let targets = side(app, locale == "de" ? "Zielvorgaben" : "Targets")
        app.scroll(untilHittable: targets)
        targets.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["targets-rows"].waitForExistence(timeout: 10),
            "Targets did not show"
        )
        return app
    }

    /// The switch's segment called `label`.
    @MainActor
    private func side(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "agents-side", label)).firstMatch
    }

    /// The switch's Goals count, the iPad's sidebar rows, the content under
    /// the bars and the small status text iOS 26 misjudges, as the other
    /// screens' tests ignore them.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnSegmentCount || issue.isOnSidebarRow
            || issue.isOnStatusTextMisjudgedOnIOS26
    }
}
