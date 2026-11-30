import XCTest

/// The Agents tab on an iPad, where the list and the detail stand side by
/// side and a task opens as a sheet over the detail. The stub sign-in fills
/// them from the agents and goal fixtures; a phone runs none of these.
final class StatusColumnsUITests: XCTestCase {
    override func setUp() async throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only an iPad shows the status columns")
    }

    /// The detail waits with its empty line until a goal is picked, then
    /// shows the goal beside the list, audited in both appearances, each on
    /// a fresh launch.
    @MainActor
    func testAGoalOpensBesideTheList() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = launchSignedIn()
            let tab = app.tabControl("Agents")
            XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Agents row")
            tab.tap()

            XCTAssertTrue(app.staticTexts["status-detail-empty"].waitForExistence(timeout: 15), "the detail does not wait for a pick")
            let goal = app.buttons["agents-goal"].firstMatch
            app.scroll(untilHittable: goal)
            goal.tap()

            XCTAssertTrue(app.staticTexts["goal-title"].waitForExistence(timeout: 15), "the goal did not open beside the list")
            XCTAssertFalse(app.staticTexts["status-detail-empty"].exists, "the empty line stayed beside the goal")
            XCTAssertTrue(element(app, "agent-row").exists, "the list went")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }
    }

    /// A task on the goal opens as a sheet over the columns, and Close
    /// leaves the goal and the list as they were.
    @MainActor
    func testATaskOpensAsASheetOverTheGoal() throws {
        let app = openGoal()

        let task = app.buttons.matching(NSPredicate(format: "identifier == 'goal-task' AND label BEGINSWITH %@", "D640")).firstMatch
        app.scroll(untilHittable: task)
        task.tap()
        let close = app.buttons["task-sheet-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15), "the task is not a sheet with Close")
        XCTAssertTrue(app.staticTexts["task-name"].waitForExistence(timeout: 15), "the sheet shows no task")
        XCTAssertTrue(app.staticTexts["goal-title"].exists, "the goal went from under the sheet")
        try app.auditAccessibility { $0.isBehindFormSheet || self.ignoringKnownIssues($0) }

        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "Close did not close the task")
        XCTAssertTrue(app.staticTexts["goal-title"].isHittable, "the goal did not stay after Close")
        XCTAssertTrue(element(app, "agent-row").exists, "the list went after Close")
    }

    /// Turning the iPad keeps the goal in the detail: lying down shows the
    /// sidebar beside the list, and upright again the goal is still there.
    @MainActor
    func testTurningTheIPadKeepsTheSelection() {
        let orientation = XCUIDevice.shared.orientation
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .portrait
        let app = openGoal()

        XCUIDevice.shared.orientation = .landscapeLeft
        let now = app.tabControl("Now")
        XCTAssertTrue(now.wait(for: \.isHittable, toEqual: true, timeout: 10), "lying down hides the sidebar")
        XCTAssertTrue(app.staticTexts["goal-title"].exists, "the goal went when the iPad turned")
        XCTAssertTrue(element(app, "agent-row").exists, "the list went when the iPad turned")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.staticTexts["goal-title"].waitForExistence(timeout: 10), "the goal went when the iPad turned back")
        XCTAssertTrue(element(app, "agent-row").exists, "the list went when the iPad turned back")
    }

    /// An iPad already lying down when the Agents tab opens shows the
    /// sidebar beside the list and the goal, without a turn to set it.
    @MainActor
    func testLyingDownShowsAllThreeColumnsFromTheStart() {
        let orientation = XCUIDevice.shared.orientation
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = openGoal()

        XCTAssertTrue(app.tabControl("Now").wait(for: \.isHittable, toEqual: true, timeout: 10), "the sidebar is hidden lying down")
    }

    /// A task open as a sheet stays open across a change of width, as Slide
    /// Over or a Stage Manager window makes: in the tab bar it is the Agents
    /// tab's pushed screen, and back beside the sidebar it is the sheet again.
    /// `-StrideStubNarrowLyingDown` makes the iPad's width compact while it
    /// lies on its side, so turning it changes the width.
    @MainActor
    func testATaskSheetSurvivesTheTabBar() {
        let orientation = XCUIDevice.shared.orientation
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .portrait
        let app = openGoal(arguments: ["-StrideStubNarrowLyingDown"])

        let task = app.buttons.matching(NSPredicate(format: "identifier == 'goal-task' AND label BEGINSWITH %@", "D640")).firstMatch
        app.scroll(untilHittable: task)
        task.tap()
        let close = app.buttons["task-sheet-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15), "the task is not a sheet with Close")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "the narrow width shows no tab bar")
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "the sheet stayed in the tab bar's layout")
        XCTAssertTrue(app.staticTexts["task-name"].waitForExistence(timeout: 15), "the task went when the width narrowed")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(close.waitForExistence(timeout: 15), "the task is not a sheet again beside the sidebar")
        XCTAssertTrue(app.staticTexts["goal-title"].exists, "the goal went from under the sheet")
    }

    // MARK: Helpers

    /// Opens the stub's goal G88 in the detail, signed in, and waits for it.
    @MainActor
    private func openGoal(arguments: [String] = []) -> XCUIApplication {
        let app = launchSignedIn(arguments: ["-StrideStubGoal", "open"] + arguments)
        XCTAssertTrue(app.staticTexts["goal-title"].waitForExistence(timeout: 30), "the goal did not show")
        XCTAssertTrue(element(app, "agent-row").waitForExistence(timeout: 15), "the list did not show beside the goal")
        return app
    }

    /// The first element of any kind marked `identifier`.
    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// The sidebar rows, the switch's counts, the content under the bars and
    /// the status text iOS 26 misjudges, as `AgentsUITests` and
    /// `GoalUITests` ignore them on the same two columns.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnSegmentCount || issue.isOnSidebarRow
            || issue.isOnStatusTextMisjudgedOnIOS26
    }
}
