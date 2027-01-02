import XCTest

/// The Agents tab on an iPad, where the list and the detail stand side by
/// side and a task opens as a sheet over the detail. The stub sign-in fills
/// them from the agents and goal fixtures; a phone runs none of these.
final class StatusColumnsUITests: XCTestCase {
    override func setUp() async throws {
        let isPad = await MainActor.run { UIDevice.current.userInterfaceIdiom == .pad }
        try XCTSkipUnless(isPad, "only an iPad shows the status columns")
    }

    /// The detail waits with its empty line until a goal is picked, then
    /// shows the goal beside the list, audited in both appearances, each on
    /// a fresh launch.
    @MainActor
    func testAGoalOpensBesideTheList() throws {
        try forEachAppearance {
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
            XCTAssertTrue(app.anyElement("agent-row").exists, "the list went")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }
    }

    /// Beside the sidebar the list shows each agent's light as the phone
    /// does, in the same order.
    @MainActor
    func testTheIPadListShowsTheSameLight() {
        standUpright()
        let app = openAgents(arguments: ["-StrideStubAgents"])

        XCTAssertEqual(app.agentRows(saying: "No live reporting").pills, AgentsUITests.lights)
    }

    /// At the largest text in German the goal beside the list reads in
    /// German, the list stays beside it and the audit passes at the top and
    /// at the end, as `GoalUITests` audits the goal alone, without the
    /// default-text excuse for the sidebar's Settings row: there is no
    /// larger text to push it out with (W3029).
    @MainActor
    func testAGoalBesideTheListReadsInGermanAtTheLargestText() throws {
        let app = openGoal(locale: "de", textSize: Self.largestText)

        XCTAssertEqual(app.staticTexts["goal-part-of"].label, "Teil von 1.0 launch")
        try app.auditAccessibility { $0.isKnownOnAgentsTab }

        let archived = app.staticTexts["goal-archived"]
        let goal = app.scrollViews.containing(.staticText, identifier: "goal-title").firstMatch
        let part = app.scroll(archived, intoAuditedPartOf: goal)
        XCTAssertTrue(part.contains(archived.frame), "the archived line \(archived.frame) is not wholly in the goal's part \(part)")
        XCTAssertEqual(archived.label, "2 archiviert")
        XCTAssertTrue(app.anyElement("agent-row").exists, "the list went at the goal's end")
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { $0.isKnownOnAgentsTab }
    }

    /// A task on the goal opens as a sheet over the columns, audited in
    /// both appearances, each on a fresh launch, and Close leaves the goal
    /// and the list as they were.
    @MainActor
    func testATaskOpensAsASheetOverTheGoal() throws {
        var app = XCUIApplication()
        try forEachAppearance {
            app = openGoal()
            openTaskSheet(app)
            try app.auditAccessibility { $0.isBehindFormSheet || self.ignoringKnownIssues($0) }
        }

        let close = app.buttons["task-sheet-close"]
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "Close did not close the task")
        XCTAssertTrue(app.staticTexts["goal-title"].isHittable, "the goal did not stay after Close")
        XCTAssertTrue(app.anyElement("agent-row").exists, "the list went after Close")
    }

    /// At the largest text in German the task sheet over the goal reads in
    /// German, with Close under its title as `TaskSheetView` stacks them at
    /// the accessibility sizes, and the audit passes at the top and at each
    /// third of the sheet down to the last comment, without the default-text
    /// excuse for the sidebar's Settings row. Text partly past the sheet's
    /// edge is excused at each stop (`isKnownOnTaskSheet`), since every part
    /// is audited once wholly inside the sheet (W3029).
    @MainActor
    func testATaskSheetOverTheGoalReadsInGermanAtTheLargestText() throws {
        let app = openGoal(locale: "de", textSize: Self.largestText)
        openTaskSheet(app)

        let title = app.staticTexts["sheet-title"]
        let close = app.buttons["task-sheet-close"]
        XCTAssertEqual(title.label, "Aufgabe")
        XCTAssertEqual(close.label, "Schließen")
        XCTAssertGreaterThanOrEqual(close.frame.minY, title.frame.maxY, "Close \(close.frame) is not under the title \(title.frame)")
        try app.auditAccessibility { $0.isKnownOnTaskSheet }

        let comments = app.descendants(matching: .any).matching(identifier: "task-comment")
        XCTAssertGreaterThan(comments.count, 0, "the task shows no comments")
        let last = comments.element(boundBy: max(comments.count - 1, 0))
        try app.auditScrolling(downTo: last, inScrollViewTitled: "task-name") { $0.isKnownOnTaskSheet }
    }

    /// Turning the iPad keeps the goal in the detail: lying down shows the
    /// sidebar beside the list, and upright again the goal is still there.
    @MainActor
    func testTurningTheIPadKeepsTheSelection() {
        standUpright()
        let app = openGoal()

        XCUIDevice.shared.orientation = .landscapeLeft
        let now = app.tabControl("Now")
        XCTAssertTrue(now.wait(for: \.isHittable, toEqual: true, timeout: 10), "lying down hides the sidebar")
        XCTAssertTrue(app.staticTexts["goal-title"].exists, "the goal went when the iPad turned")
        XCTAssertTrue(app.anyElement("agent-row").exists, "the list went when the iPad turned")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.staticTexts["goal-title"].waitForExistence(timeout: 10), "the goal went when the iPad turned back")
        XCTAssertTrue(app.anyElement("agent-row").exists, "the list went when the iPad turned back")
    }

    /// An iPad already lying down when the Agents tab opens shows the
    /// sidebar beside the list and the goal, without a turn to set it.
    @MainActor
    func testLyingDownShowsAllThreeColumnsFromTheStart() {
        layOnItsSide()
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
        standUpright()
        let app = openGoal(arguments: ["-StrideStubNarrowLyingDown"])
        openTaskSheet(app)
        let close = app.buttons["task-sheet-close"]

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "the narrow width shows no tab bar")
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "the sheet stayed in the tab bar's layout")
        XCTAssertTrue(app.staticTexts["task-name"].waitForExistence(timeout: 15), "the task went when the width narrowed")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(close.waitForExistence(timeout: 15), "the task is not a sheet again beside the sidebar")
        XCTAssertTrue(app.staticTexts["goal-title"].exists, "the goal went from under the sheet")
    }

    // MARK: Helpers

    /// Opens the stub's goal G88 in the detail, signed in, in `locale` at
    /// `textSize`, and waits for it and for the list beside it.
    @MainActor
    private func openGoal(locale: String = "en", textSize: String? = nil, arguments: [String] = []) -> XCUIApplication {
        let app = openGoal("open", locale: locale, textSize: textSize, arguments: arguments)
        XCTAssertTrue(app.anyElement("agent-row").waitForExistence(timeout: 15), "the list did not show beside the goal")
        return app
    }

    /// Opens D640 on the goal beside the list as a sheet, and waits until
    /// the sheet shows the task and its Close can be hit.
    @MainActor
    private func openTaskSheet(_ app: XCUIApplication) {
        let task = app.buttons.matching(NSPredicate(format: "identifier == 'goal-task' AND label BEGINSWITH %@", "D640")).firstMatch
        app.scroll(untilHittable: task)
        task.tap()
        let close = app.buttons["task-sheet-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15), "the task is not a sheet with Close")
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 10), "the sheet's Close cannot be hit")
        XCTAssertTrue(app.staticTexts["task-name"].waitForExistence(timeout: 15), "the sheet shows no task")
        XCTAssertTrue(app.staticTexts["goal-title"].exists, "the goal went from under the sheet")
    }

    /// The sidebar rows, the switch's counts, the content under the bars and
    /// the status text iOS 26 misjudges, as `AgentsUITests` and
    /// `GoalUITests` ignore them on the same two columns, and the iPad
    /// sidebar's Settings row, which the audit's larger text pushes out of
    /// its lazy list: `testAGoalOpensBesideTheList` failed its Dynamic Type
    /// check once on the iOS 27.2 iPad (A16), 2026-12-04, after passing
    /// there earlier the same day (W2819). The two audits that pass this
    /// helper run at the default text.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isKnownOnAgentsTab || issue.isOnSidebarSettingsPushedOut
    }
}
