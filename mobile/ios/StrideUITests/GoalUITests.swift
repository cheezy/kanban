import XCTest

/// The Goal screen, which a stub sign-in opens on the Agents tab through
/// `-StrideStubGoal`, from the goal fixture: G88 "Ship the Stride app" on
/// Mobile, part of "1.0 launch", 4 of 9 done with 2 done tasks archived, and
/// a task in every column (`FixtureAPI.goalWithEveryColumn`).
final class GoalUITests: XCTestCase {
    /// The header reads as the goal's row on its target does, the five
    /// groups show in the web's order with the archived line under Done, and
    /// the audit passes in both appearances, at the top and at the end, each
    /// appearance on a fresh launch.
    @MainActor
    func testShowsTheGoalWithItsTasksByColumn() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = openGoal(.open)

            XCTAssertEqual(app.staticTexts["goal-identifier"].label, "G88 · Mobile")
            XCTAssertEqual(app.staticTexts["goal-title"].label, "Ship the Stride app")
            XCTAssertEqual(app.staticTexts["goal-agents"].label, "Claude and Codex")
            XCTAssertTrue(element(app, "goal-progress").label.contains("4 of 9 done"), "the bar: \(element(app, "goal-progress").label)")
            XCTAssertEqual(app.staticTexts["goal-part-of"].label, "Part of 1.0 launch")
            XCTAssertTrue(app.navigationBars["G88"].exists, "the bar's title is not the identifier")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }

            let headings = app.descendants(matching: .any).matching(identifier: "goal-group-heading")
            let archived = app.staticTexts["goal-archived"]
            app.scroll(untilHittable: archived)
            XCTAssertEqual(archived.label, "2 archived")
            XCTAssertEqual(headings.count, 5, "not five groups")
            try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { self.ignoringKnownIssues($0) }
        }
    }

    /// The groups stand in the web's order, top to bottom, at a size where
    /// they all fit on the screen together.
    @MainActor
    func testGroupsFollowTheWebsOrder() {
        let app = openGoal(.empty, textSize: "UICTContentSizeCategoryS")

        let names = ["backlog", "ready", "doing", "review", "done"]
        let tops = names.map { element(app, "goal-group-\($0)").frame.minY }
        XCTAssertEqual(tops, tops.sorted(), "the groups are not in the web's order: \(tops)")
        XCTAssertEqual(Set(tops).count, 5, "two groups share a place: \(tops)")
    }

    /// A Review task that is a pending review the person can decide opens
    /// its review, and Back returns to the goal.
    @MainActor
    func testAReviewableTaskOpensItsReview() {
        let app = openGoal(.open)

        let task = row(app, "W2765")
        app.scroll(untilHittable: task)
        task.tap()
        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 15), "the review did not open")
        XCTAssertFalse(app.staticTexts["task-name"].exists, "the read-only task opened")
        back(app)
        XCTAssertTrue(app.staticTexts["goal-title"].waitForExistence(timeout: 10), "Back did not return to the goal")
    }

    /// A Review task whose review is not the person's, and a task in another
    /// column, open the read-only task.
    @MainActor
    func testOtherTasksOpenTheReadOnlyTask() {
        let app = openGoal(.open)

        for identifier in ["D640", "W2763"] {
            let task = row(app, identifier)
            app.scroll(untilHittable: task)
            task.tap()
            XCTAssertTrue(app.staticTexts["task-name"].waitForExistence(timeout: 15), "\(identifier) did not open the task")
            XCTAssertFalse(app.staticTexts["review-title"].exists, "\(identifier) opened a review")
            closeTask(app)
            XCTAssertTrue(app.staticTexts["goal-identifier"].waitForExistence(timeout: 10), "Back did not return to the goal")
        }
    }

    /// A goal with no tasks shows its header and five empty groups, with no
    /// archived line.
    @MainActor
    func testAGoalWithNoTasksShowsEmptyGroups() throws {
        let app = openGoal(.empty)

        XCTAssertTrue(element(app, "goal-progress").exists, "no bar")
        XCTAssertFalse(app.staticTexts["goal-agents"].exists, "an agents line shows")
        let empty = app.staticTexts.matching(identifier: "goal-group-empty")
        XCTAssertEqual(empty.count, 5, "not five empty groups")
        XCTAssertEqual(empty.firstMatch.label, "Nothing in Backlog.")
        XCTAssertFalse(app.buttons["goal-task"].exists, "a task row shows")
        XCTAssertFalse(app.staticTexts["goal-archived"].exists, "an archived line shows")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }
    }

    /// A 404 shows the gone line and none of the goal, and Show Goals opens
    /// the Goals side of the Agents tab.
    @MainActor
    func testAGoneGoalShowsNoDetailAndGoesToGoals() throws {
        let app = launchSignedIn(arguments: ["-StrideStubGoal", "gone"])

        XCTAssertTrue(app.staticTexts["goal-gone"].waitForExistence(timeout: 30), "no gone line")
        XCTAssertFalse(app.staticTexts["goal-title"].exists, "the goal's title shows")
        XCTAssertFalse(app.buttons["goal-task"].exists, "a task shows")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        app.buttons["goal-show-goals"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["goals-rows"].waitForExistence(timeout: 10), "Show Goals did not open Goals")
        XCTAssertFalse(app.staticTexts["goal-gone"].exists, "the gone line stays")
    }

    /// A goal archived while its screen is open: the next refresh answers
    /// 404, and the screen drops the goal and shows the gone line.
    @MainActor
    func testAGoalArchivedWhileOpenGoesOnRefresh() {
        let app = openGoal(.rug)

        let title = app.staticTexts["goal-title"]
        let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // To near the bottom of the screen: on the iPad (A16) a 400-point
        // pull, quick or slow, never started the refresh (W2809). Straight
        // down the title's column, which on an iPad is the detail beside the
        // list.
        // lesson-ok: a pull to refresh, with no audit after it
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: app.frame.height * 0.95 - title.frame.midY)))
        XCTAssertTrue(app.staticTexts["goal-gone"].waitForExistence(timeout: 15), "the refresh did not show the goal gone")
        XCTAssertFalse(title.exists, "the goal's title stays")
        XCTAssertFalse(app.buttons["goal-task"].exists, "a task stays")
    }

    /// At the largest text in German the screen reads in German, nothing
    /// clips and the audit passes, at the top and at the end.
    @MainActor
    func testReadsInGermanAtTheLargestText() throws {
        let app = openGoal(.open, locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertEqual(app.staticTexts["goal-part-of"].label, "Teil von 1.0 launch")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        let archived = app.staticTexts["goal-archived"]
        app.scroll(untilHittable: archived)
        XCTAssertEqual(archived.label, "2 archiviert")
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { self.ignoringKnownIssues($0) }
    }

    // MARK: Helpers

    private enum Stub: String {
        case open
        case empty
        case rug
    }

    /// Opens the stub's goal signed in and waits for its title.
    @MainActor
    private func openGoal(_ stub: Stub, locale: String = "en", textSize: String? = nil) -> XCUIApplication {
        let app = launchSignedIn(locale: locale, textSize: textSize, arguments: ["-StrideStubGoal", stub.rawValue])
        XCTAssertTrue(app.staticTexts["goal-title"].waitForExistence(timeout: 30), "the goal did not show")
        return app
    }

    /// The task row whose label starts with `identifier`.
    @MainActor
    private func row(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'goal-task' AND label BEGINSWITH %@", identifier)).firstMatch
    }

    @MainActor
    private func back(_ app: XCUIApplication) {
        // Before iOS 26 Back is named by the goal's bar title, "G88".
        let back = app.backButton(previous: "G88")
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no way back to the goal")
        back.tap()
    }

    /// Leaves a task opened from the goal: Back on a phone, where it is
    /// pushed, or Close on an iPad, where it is a sheet over the goal. On a
    /// phone it waits for the task to go: the goal's identifier shows while
    /// Back still slides, and on the iPhone Duo a tap on the next row then
    /// opened nothing (W2972).
    @MainActor
    private func closeTask(_ app: XCUIApplication) {
        guard app.isPad else {
            back(app)
            XCTAssertTrue(app.staticTexts["task-name"].waitForNonExistence(timeout: 10), "Back did not close the task")
            return
        }

        let close = app.buttons["task-sheet-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the task is not a sheet with Close")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "Close did not close the task")
    }

    /// The element of any kind marked `identifier`.
    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// The iPad's sidebar rows and the list's Goals count beside the goal,
    /// the content under the bars and the identifier line iOS 26 misjudges,
    /// as the other screens' tests ignore them.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnSidebarRow || issue.isOnSegmentCount
            || issue.isOnStatusTextMisjudgedOnIOS26
    }
}
