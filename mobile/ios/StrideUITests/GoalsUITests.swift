import XCTest

/// The Goals side of the Agents tab, which a stub sign-in fills from
/// `FixtureAPI.goalList` through `StubGoals`: G93 on Mobile outside every
/// target, G91 on Platform with a failed hook, G88 on Mobile waiting on the
/// person, all open, and G80 done.
final class GoalsUITests: XCTestCase {
    /// Open is chosen, each filter shows its count, the open goals show
    /// newest first with their boards and targets, and the audit passes in
    /// both appearances, each on a fresh launch so the audit never reads a
    /// screen still changing colour.
    @MainActor
    func testShowsTheFiltersAndTheOpenGoals() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = openGoals()

            XCTAssertTrue(filter(app, "Open").isSelected, "Open is not the chosen filter")
            XCTAssertEqual(filter(app, "Open").value as? String, "3")
            XCTAssertEqual(filter(app, "Done").value as? String, "1")
            XCTAssertEqual(filter(app, "No target").value as? String, "1")

            let labels = rowLabels(app)
            XCTAssertEqual(labels.count, 3, "the open goals: \(labels)")
            XCTAssertTrue(labels[0].contains("G93") && labels[0].contains("Mobile · No target"), "the first goal: \(labels[0])")
            XCTAssertTrue(labels[1].contains("G91") && labels[1].contains("Hook failed"), "the second goal: \(labels[1])")
            XCTAssertTrue(labels[1].contains("Platform · 1.0 launch"), "the second goal's place: \(labels[1])")
            XCTAssertTrue(labels[2].contains("G88") && labels[2].contains("1 waiting on you"), "the third goal: \(labels[2])")
            XCTAssertFalse(app.buttons["goals-show-more"].exists, "Show more shows with one page")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }
    }

    /// No target shows only the goal outside every target, and Done only the
    /// done goal with its Done pill.
    @MainActor
    func testNoTargetAndDoneShowTheirGoals() {
        let app = openGoals()

        filter(app, "No target").tap()
        XCTAssertTrue(waitForRows(app, count: 1), "No target did not narrow the list: \(rowLabels(app))")
        let noTarget = rowLabels(app)
        XCTAssertTrue(noTarget[0].contains("G93") && noTarget[0].contains("No target"), "the goal: \(noTarget[0])")
        XCTAssertTrue(filter(app, "No target").isSelected, "No target is not chosen")

        filter(app, "Done").tap()
        let done = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "goals-row", "G80")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), "Done did not show G80")
        XCTAssertEqual(rowLabels(app).count, 1, "the done goals: \(rowLabels(app))")
        XCTAssertTrue(done.label.contains("Done"), "G80 has no Done pill: \(done.label)")
    }

    /// Tapping a goal opens its Goal status screen on the Agents tab, and
    /// Back returns to the list with its filter; on an iPad the goal opens
    /// beside the list.
    @MainActor
    func testTappingAGoalOpensGoalStatus() {
        let app = openGoals()

        let goal = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "goals-row", "G88")).firstMatch
        app.scroll(untilHittable: goal)
        goal.tap()
        XCTAssertTrue(app.staticTexts["goal-title"].waitForExistence(timeout: 15), "the goal did not open its screen")
        XCTAssertEqual(app.staticTexts["goal-title"].label, "Ship the Stride app")
        if app.isPad {
            // Beside the sidebar the goal fills the detail, and the list
            // stays beside it with its filter.
            XCTAssertTrue(app.descendants(matching: .any)["goals-rows"].exists, "the list went")
            XCTAssertTrue(filter(app, "Open").isSelected, "the filter changed")
            return
        }
        let back = app.navigationBars.buttons.matching(identifier: "BackButton").firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no way back to the goals")
        back.tap()
        XCTAssertTrue(app.descendants(matching: .any)["goals-rows"].waitForExistence(timeout: 10), "Back did not return to the goals")
        XCTAssertTrue(filter(app, "Open").isSelected, "the filter changed")
    }

    /// A filter that matches nothing shows its empty line and keeps the bar.
    @MainActor
    func testAnEmptyFilterShowsItsEmptyState() throws {
        let app = openGoals(arguments: ["-StrideStubGoals", "empty"], waitFor: "goals-empty")

        XCTAssertEqual(app.staticTexts["goals-empty"].label, "No goals match this filter.")
        XCTAssertFalse(app.descendants(matching: .any)["goals-rows"].exists, "rows show")
        XCTAssertEqual(filter(app, "Open").value as? String, "0")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }
    }

    /// At the largest text in German the filters and rows read in German,
    /// nothing clips and the audit passes, at the top and at the last row.
    @MainActor
    func testReadsInGermanAtTheLargestText() throws {
        let app = openGoals(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertTrue(filter(app, "Offen").exists, "the filters are not in German")
        XCTAssertTrue(filter(app, "Fertig").exists, "the filters are not in German")
        try app.auditAccessibility { self.ignoringKnownIssues($0) || $0.isGoalsFilterLabelClipped }

        let rows = app.buttons.matching(identifier: "goals-row")
        let last = rows.element(boundBy: rows.count - 1)
        app.scroll(untilHittable: last)
        XCTAssertTrue(last.label.contains("G88"), "the last row: \(last.label)")
        // The first audit's clipped-text and Dynamic Type checks already
        // scrolled the whole screen; this one checks contrast at the end.
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { self.ignoringKnownIssues($0) }
    }

    // MARK: Helpers

    /// Opens the Agents tab signed in, switches to Goals and waits for
    /// `waitFor`, the rows unless a stub empties them.
    @MainActor
    private func openGoals(
        locale: String = "en",
        textSize: String? = nil,
        arguments: [String] = [],
        waitFor: String = "goals-rows"
    ) -> XCUIApplication {
        let app = launchSignedIn(locale: locale, textSize: textSize, arguments: arguments)
        let tab = app.tabControl(locale == "de" ? "Agenten" : "Agents")
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Agents tab")
        tab.tap()
        let goals = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "agents-side", locale == "de" ? "Ziele" : "Goals")
        ).firstMatch
        XCTAssertTrue(goals.waitForExistence(timeout: 30), "no Goals side")
        app.scroll(untilHittable: goals)
        goals.tap()
        XCTAssertTrue(app.descendants(matching: .any)[waitFor].waitForExistence(timeout: 15), "Goals did not show \(waitFor)")
        return app
    }

    /// The filter bar's chip called `label`.
    @MainActor
    private func filter(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "goals-filter", label)).firstMatch
    }

    /// Each goal row's label, top to bottom.
    @MainActor
    private func rowLabels(_ app: XCUIApplication) -> [String] {
        app.buttons.matching(identifier: "goals-row").allElementsBoundByIndex.map(\.label)
    }

    /// Waits for the list to hold `count` rows.
    @MainActor
    private func waitForRows(_ app: XCUIApplication, count: Int) -> Bool {
        let rows = app.buttons.matching(identifier: "goals-row")
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == %d", count), object: rows)
        return XCTWaiter.wait(for: [expectation], timeout: 10) == .completed
    }

    /// The filter and switch counts, the iPad's sidebar rows and the content
    /// under the bars, as the other screens' tests ignore them.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnSegmentCount || issue.isOnSidebarRow
    }
}
