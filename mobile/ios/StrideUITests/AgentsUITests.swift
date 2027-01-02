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
        try forEachAppearance {
            let app = openAgents()

            XCTAssertEqual(app.staticTexts["tab-title"].label, "Agents")
            XCTAssertTrue(app.staticTexts["agents-live"].exists, "no Live marker")
            XCTAssertEqual(app.staticTexts["agents-busy"].label, "1 of 2 busy")

            let rows = app.descendants(matching: .any).matching(identifier: "agent-row")
            XCTAssertEqual(rows.count, 2)
            let claude = rows.element(boundBy: 0).label
            XCTAssertTrue(claude.contains("Claude Opus 4.6"), "the first row is not Claude: \(claude)")
            XCTAssertTrue(claude.contains("W2711 Add the member table, Implementing, "), "Claude's task is missing: \(claude)")
            XCTAssertTrue(claude.contains("W2709 ") && claude.contains("Waiting for review"), "the second task is missing: \(claude)")
            XCTAssertTrue(claude.contains("Active"), "Claude's light does not say Active: \(claude)")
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

        XCTAssertTrue(agentsSide(app, "Agents").isSelected, "Agents is not the chosen side")
        XCTAssertEqual(agentsSide(app, "Goals").value as? String, "3")
        XCTAssertEqual(agentsSide(app, "Targets").value as? String, "2")

        agentsSide(app, "Targets").tap()
        XCTAssertTrue(app.descendants(matching: .any)["targets-rows"].waitForExistence(timeout: 5), "Targets did not open")
        XCTAssertFalse(app.descendants(matching: .any)["agent-row"].exists, "the agents still show on Targets")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        agentsSide(app, "Goals").tap()
        XCTAssertTrue(app.descendants(matching: .any)["goals-rows"].waitForExistence(timeout: 5), "Goals did not open")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        agentsSide(app, "Agents").tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["agent-row"].firstMatch.waitForExistence(timeout: 5),
            "the agents did not come back"
        )
    }

    /// Targets shows a tile per status and each target with its pill, dates
    /// and counts; the audit passes in both appearances. Both of the
    /// fixture's targets open, the owned one and the one the person views
    /// (`can_open`), and no row says only the owner can open it. The owned
    /// one opens pushed on the Agents tab with a way back; `TargetUITests`
    /// opens the viewed one.
    @MainActor
    func testTargetsShowEachTargetAndEachOneOpens() throws {
        var app = XCUIApplication()
        try forEachAppearance {
            app = openTargets()

            // The label style sets the heading in capitals.
            XCTAssertEqual(app.staticTexts["targets-heading"].label, "TARGETS · 1 AT RISK")
            let tiles = app.descendants(matching: .any).matching(identifier: "targets-tile")
            XCTAssertEqual(tiles.count, 4)
            let onTrack = tiles.element(boundBy: 0).label
            XCTAssertTrue(onTrack.hasPrefix("1") && onTrack.contains("On-track"), "the first tile: \(onTrack)")
            let atRisk = tiles.element(boundBy: 1).label
            XCTAssertTrue(atRisk.hasPrefix("1") && atRisk.contains("At-risk"), "the second tile: \(atRisk)")

            let rows = app.buttons.matching(identifier: "targets-row-opens")
            XCTAssertEqual(rows.count, 2, "not every target opens")
            XCTAssertFalse(app.descendants(matching: .any)["targets-row"].exists, "a target does not open")
            let owned = rows.element(boundBy: 0)
            XCTAssertTrue(owned.label.contains("1.0 launch") && owned.label.contains("At-risk"), "the owned row: \(owned.label)")
            XCTAssertTrue(owned.label.contains("6 of 20 tasks · 5 goals"), "the owned row's counts: \(owned.label)")
            let viewed = rows.element(boundBy: 1)
            XCTAssertTrue(viewed.label.contains("SOC 2 evidence") && viewed.label.contains("On-track"), "the viewed row: \(viewed.label)")
            XCTAssertFalse(viewed.label.contains("est."), "a target with no estimate shows one: \(viewed.label)")
            for row in [owned, viewed] {
                XCTAssertFalse(row.label.contains("Only the owner"), "a row says only the owner can open it: \(row.label)")
            }
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }

        let back = app.backButton(previous: "Agents")
        let owned = app.buttons.matching(identifier: "targets-row-opens").element(boundBy: 0)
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
        XCTAssertTrue(app.buttons["targets-row-opens"].firstMatch.waitForExistence(timeout: 10), "Back did not return to Targets")
    }

    /// A target the server says the person may not open (`can_open` false,
    /// `-StrideStubTargets closed`) is a row, not a button, and tapping it
    /// opens nothing: no Back button comes, Targets stays, and on an iPad
    /// the detail beside the list stays empty. Neither row says only the
    /// owner can open it, and the audit passes with the closed row shown.
    @MainActor
    func testATargetThatDoesNotOpenStaysOnTargets() throws {
        let app = openTargets(arguments: ["-StrideStubTargets", "closed"])

        XCTAssertEqual(app.buttons.matching(identifier: "targets-row-opens").count, 1, "the closed target opens")
        let closed = app.descendants(matching: .any)["targets-row"]
        XCTAssertTrue(closed.exists, "no closed target")
        XCTAssertTrue(closed.label.contains("SOC 2 evidence"), "the closed row: \(closed.label)")
        XCTAssertFalse(app.buttons["targets-row"].exists, "the closed target is a button")
        let open = app.buttons.matching(identifier: "targets-row-opens").element(boundBy: 0)
        for row in [closed, open] {
            XCTAssertFalse(row.label.contains("Only the owner"), "a row says only the owner can open it: \(row.label)")
        }
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        app.scroll(untilHittable: closed)
        let back = app.backButton(previous: "Agents")
        closed.tap()
        // A push would bring a Back button within the wait; none comes.
        XCTAssertFalse(back.waitForExistence(timeout: 3), "tapping the closed target opened a screen")
        XCTAssertTrue(app.descendants(matching: .any)["targets-rows"].exists, "tapping the closed target left Targets")
        if app.isPad {
            XCTAssertTrue(app.staticTexts["status-detail-empty"].exists, "tapping the closed target filled the detail")
        }
    }

    /// An archived target's row reads Archived beside its status, a live
    /// row does not, and the audit passes in both appearances, each on a
    /// fresh launch.
    @MainActor
    func testAnArchivedTargetsRowReadsArchived() throws {
        try forEachAppearance {
            let app = openTargets(arguments: ["-StrideStubTargets", "archived"])

            let rows = app.buttons.matching(identifier: "targets-row-opens")
            XCTAssertEqual(rows.count, 2, "both targets open")
            let live = rows.element(boundBy: 0)
            let archived = rows.element(boundBy: 1)
            XCTAssertTrue(live.label.contains("1.0 launch"), "the live row: \(live.label)")
            XCTAssertFalse(live.label.contains("Archived"), "the live row reads Archived: \(live.label)")
            XCTAssertTrue(archived.label.contains("SOC 2 evidence"), "the archived row: \(archived.label)")
            XCTAssertTrue(archived.label.contains("Archived"), "the archived row: \(archived.label)")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }
    }

    /// At the largest text in German, Targets reads in German, nothing clips
    /// and the audit passes, at the top and with the last row in view.
    @MainActor
    func testTargetsReadInGermanAtTheLargestText() throws {
        let app = openTargets(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertEqual(app.staticTexts["targets-heading"].label, "ZIELVORGABEN · 1 GEFÄHRDET")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        let other = app.buttons.matching(identifier: "targets-row-opens").element(boundBy: 1)
        app.scroll(untilHittable: other)
        XCTAssertFalse(other.label.contains("Nur der Eigentümer"), "the owner-only line shows: \(other.label)")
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
        let back = app.backButton(previous: "Agents")
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no way back to Agents")
        back.tap()
        XCTAssertTrue(app.buttons["agents-goal"].firstMatch.waitForExistence(timeout: 10), "Back did not return to Agents")
    }

    /// With every goal in the list, a completed one whose after-goal step
    /// failed too, the heading counts as many open goals as the Goals side's
    /// Open filter, and the completed goal keeps its card and its notice.
    @MainActor
    func testTheGoalsHeadingAndTheOpenFilterShowTheSameNumber() {
        let app = openAgents(arguments: ["-StrideStubOlderAgents"])

        let cards = app.buttons.matching(identifier: "agents-goal")
        XCTAssertEqual(cards.count, 4)
        let completed = cards.element(boundBy: 3).label
        XCTAssertTrue(completed.contains("G80") && completed.contains("Hook failed"), "the completed goal: \(completed)")
        // The label style sets the heading in capitals.
        let heading = app.staticTexts.matching(identifier: "agents-section-heading")
            .matching(NSPredicate(format: "label BEGINSWITH 'GOALS'")).firstMatch.label

        let side = agentsSide(app, "Goals")
        app.scroll(untilHittable: side)
        side.tap()

        let open = goalsFilter(app, "Open")
        XCTAssertTrue(open.waitForExistence(timeout: 15), "the Goals side did not open")
        XCTAssertEqual(open.value as? String, "3")
        XCTAssertEqual(heading, "GOALS · \(open.value as? String ?? "no count") OPEN")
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

    /// One agent in each state shows its light's word, in the server's order,
    /// audited in both appearances; then a channel update, in which the
    /// Active one waits for the person, changes its word and its place at
    /// once. The stub sends that update when the device lies on its side.
    @MainActor
    func testAChannelUpdateChangesARowsLight() throws {
        standUpright()
        var app = XCUIApplication()
        try forEachAppearance {
            app = openAgents(arguments: ["-StrideStubAgents"])
            let rows = app.agentRows(saying: "No live reporting")
            XCTAssertEqual(rows.pills, Self.lights)
            XCTAssertEqual(rows.notLive, ["Aider"])
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }

        XCUIDevice.shared.orientation = .landscapeLeft

        let second = app.descendants(matching: .any).matching(identifier: "agent-row").element(boundBy: 1)
        XCTAssertTrue(
            waitFor(second, labelPasses: { $0.hasPrefix("Claude on CI, ") }, timeout: 15),
            "the update did not move the agent up: \(second.label)"
        )
        XCTAssertEqual(app.agentRows(saying: "No live reporting").pills, [
            "Claude: Waiting for you", "Claude on CI: Waiting for you", "Codex: Failed", "Codex: Between tasks",
            "Cursor: Silent", "Aider: Stuck", "Claude reports: Review", "Codex nightly: Quiet", "Aider tests: Between tasks",
        ])
    }

    /// A channel update moves a task to its next step, which its chip names
    /// at once, and gives an agent that runs a hook between two tasks a row
    /// that says so and counts as busy. The stub sends that update when the
    /// device lies on its side.
    @MainActor
    func testAStepChangeOverTheChannelChangesTheChip() {
        standUpright()
        let app = openAgents(arguments: ["-StrideStubAgents"])
        let rows = app.descendants(matching: .any).matching(identifier: "agent-row")
        let working = rows.matching(NSPredicate(format: "label BEGINSWITH 'Claude on CI, '")).firstMatch
        let resting = rows.matching(NSPredicate(format: "label BEGINSWITH 'Aider tests, '")).firstMatch
        XCTAssertTrue(
            working.label.contains("W2720 Send the welcome email, Implementing, "),
            "the row does not say its step: \(working.label)"
        )
        XCTAssertTrue(resting.label.contains("Idle"), "the idle agent: \(resting.label)")
        XCTAssertEqual(app.staticTexts["agents-busy"].label, "7 of 8 busy")

        XCUIDevice.shared.orientation = .landscapeLeft

        XCTAssertTrue(
            waitFor(working, labelPasses: { $0.contains("W2720 Send the welcome email, after_doing, ") }, timeout: 15),
            "the update did not change the step: \(working.label)"
        )
        XCTAssertTrue(
            resting.label.hasPrefix("Aider tests, Between tasks, Running after_review, "),
            "the session between tasks: \(resting.label)"
        )
        XCTAssertEqual(app.staticTexts["agents-busy"].label, "8 of 8 busy")
    }

    /// A tap on a task's line opens that task, pushed on the Agents tab with
    /// a way back on a phone, and as the task sheet on an iPad.
    @MainActor
    func testTappingATaskLineOpensThatTask() {
        let app = openAgents(arguments: ["-StrideStubAgents"])
        // The one row whose task the stub's server can answer with.
        let row = app.descendants(matching: .any).matching(identifier: "agent-row")
            .matching(NSPredicate(format: "label BEGINSWITH 'Claude reports, '")).firstMatch
        XCTAssertTrue(row.label.contains("W2701 Add the member table"), "the row's task: \(row.label)")
        let list = app.scrollViews.containing(.staticText, identifier: "tab-title").firstMatch
        let part = app.scroll(row, intoAuditedPartOf: list)
        XCTAssertTrue(part.contains(row.frame), "the row is not wholly in view: \(row.frame) in \(part)")

        // The line stands in the middle, between the name and Last active.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let name = app.staticTexts["task-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 15), "the task did not open")
        XCTAssertEqual(name.label, "Add the member table")
        if app.isPad {
            let close = app.buttons["task-sheet-close"]
            XCTAssertTrue(close.waitForExistence(timeout: 5), "the task is not a sheet over the detail column")
            close.tap()
            XCTAssertTrue(name.waitForNonExistence(timeout: 10), "the task sheet stayed")
            XCTAssertTrue(row.exists, "the list went")
            return
        }
        let back = app.backButton(previous: "Agents")
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no way back to Agents")
        back.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Back did not return to Agents")
    }

    /// At the largest text in German every light's word reads whole under
    /// its agent's name, nothing clips, and the audit passes a third of the
    /// list at a time.
    @MainActor
    func testEachLightReadsInGermanAtTheLargestText() throws {
        standUpright()
        let app = openAgents(
            locale: "de",
            textSize: "UICTContentSizeCategoryAccessibilityXXXL",
            arguments: ["-StrideStubAgents"]
        )

        let rows = app.agentRows(saying: "Keine Live-Meldungen")
        XCTAssertEqual(rows.pills, [
            "Claude: Wartet auf Sie", "Codex: Fehlgeschlagen", "Codex: Zwischen Aufgaben", "Cursor: Stumm",
            "Aider: Festgefahren", "Claude reports: Überprüfung", "Codex nightly: Ruhig", "Claude on CI: Aktiv",
            "Aider tests: Untätig",
        ])
        XCTAssertEqual(rows.notLive, ["Aider"])
        let last = app.descendants(matching: .any).matching(identifier: "agent-row").element(boundBy: 8)
        // The title starts just under the status bar. A row that scrolled
        // under the clock failed its contrast (iPhone 17, iOS 26.4, W3458),
        // and every row is audited clear of it at another step.
        let statusBarEnd = app.staticTexts["tab-title"].frame.minY
        try app.auditScrolling(downTo: last, inScrollViewTitled: "tab-title") { issue in
            self.isRowUnderTheClock(issue, in: app, statusBarEnd: statusBarEnd) || self.ignoringKnownIssues(issue)
        }
    }

    /// Three idle agents not seen for a day stand under one line, which the
    /// busy count leaves out. A tap on the line opens the list, in which two
    /// people's agents share a name, and another closes it. VoiceOver hears
    /// which, and both are audited in both appearances.
    @MainActor
    func testTheLineOpensAndClosesTheOlderAgents() throws {
        try forEachAppearance {
            let app = openAgents(arguments: ["-StrideStubOlderAgents"])
            let rows = app.descendants(matching: .any).matching(identifier: "agent-row")
            let line = app.buttons["agents-older"]
            XCTAssertTrue(line.exists, "no line")
            XCTAssertEqual(line.label, "Show 3 not seen in 24 hours")
            XCTAssertEqual(line.value as? String, "Collapsed")
            XCTAssertGreaterThanOrEqual(line.frame.height, 44)
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(app.staticTexts["agents-busy"].label, "1 of 2 busy")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }

            app.scroll(untilHittable: line)
            line.tap()

            XCTAssertTrue(waitFor(line, value: "Expanded"), "the line says \(String(describing: line.value))")
            XCTAssertEqual(rows.count, 5)
            let names = rows.allElementsBoundByIndex.suffix(3).map { String($0.label.prefix { $0 != "," }) }
            XCTAssertEqual(names, ["Aider tests", "Aider tests", "Cursor"])
            XCTAssertEqual(app.staticTexts["agents-busy"].label, "1 of 2 busy")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }

            app.scroll(untilHittable: line)
            line.tap()

            XCTAssertTrue(waitFor(line, value: "Collapsed"), "the line says \(String(describing: line.value))")
            XCTAssertEqual(rows.count, 2)
        }
    }

    /// At the largest text in German the line fits the screen and says whether
    /// it is open, the last row under it is reached, and the audit, which
    /// leaves cut text out here, passes a third of the list at a time.
    @MainActor
    func testTheOlderAgentsReadInGermanAtTheLargestText() throws {
        standUpright()
        let app = openAgents(
            locale: "de",
            textSize: "UICTContentSizeCategoryAccessibilityXXXL",
            arguments: ["-StrideStubOlderAgents"]
        )
        let line = app.buttons["agents-older"]
        XCTAssertEqual(line.label, "3 anzeigen, seit 24 Stunden nicht gesehen")
        XCTAssertEqual(line.value as? String, "Reduziert")
        let statusBarEnd = app.staticTexts["tab-title"].frame.minY

        // Several lines tall here, so its middle could be under the tab bar.
        let list = app.scrollViews.containing(.staticText, identifier: "tab-title").firstMatch
        let part = app.scroll(line, intoAuditedPartOf: list)
        XCTAssertTrue(part.contains(line.frame), "the line is not wholly in view: \(line.frame) in \(part)")
        line.tap()

        XCTAssertTrue(waitFor(line, value: "Erweitert"), "the line says \(String(describing: line.value))")
        let last = app.descendants(matching: .any).matching(identifier: "agent-row").element(boundBy: 4)
        XCTAssertTrue(last.label.hasPrefix("Cursor, Untätig, "), "the last row: \(last.label)")
        try app.auditScrolling(downTo: last, inScrollViewTitled: "tab-title") { issue in
            self.isRowUnderTheClock(issue, in: app, statusBarEnd: statusBarEnd) || self.ignoringKnownIssues(issue)
        }
    }

    /// A contrast issue on an agent row's text that starts under a phone's
    /// status bar.
    @MainActor
    private func isRowUnderTheClock(_ issue: XCUIAccessibilityAuditIssue, in app: XCUIApplication, statusBarEnd: CGFloat) -> Bool {
        guard issue.auditType == .contrast, !app.isPad, let text = issue.element, text.exists, text.frame.minY < statusBarEnd
        else { return false }

        // By place: a row reads as one sentence, which does not repeat its
        // texts as they are drawn.
        let rows = app.descendants(matching: .any).matching(identifier: "agent-row").allElementsBoundByIndex
        return rows.contains { $0.frame.contains(CGPoint(x: text.frame.midX, y: text.frame.midY)) }
    }

    // MARK: Helpers

    /// Each agent of `-StrideStubAgents` with its pill's word, in the
    /// server's order: who needs someone first.
    static let lights = [
        "Claude: Waiting for you", "Codex: Failed", "Codex: Between tasks", "Cursor: Silent", "Aider: Stuck",
        "Claude reports: Review", "Codex nightly: Quiet", "Claude on CI: Active", "Aider tests: Idle",
    ]

    /// The switch's Goals count, the iPad's sidebar rows, the content under
    /// the bars and the small status text iOS 26 misjudges, as the other
    /// screens' tests ignore them.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isKnownOnAgentsTab
    }
}
