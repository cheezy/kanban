import XCTest

/// The tab bar on a phone, or the sidebar on an iPad, after a stub sign-in.
final class ShellUITests: XCTestCase {
    private static let tabs = ["Now", "Review", "Boards", "Agents"]

    @MainActor
    func testEachTabOpensWithVoiceOverLabels() throws {
        let app = launchSignedIn()
        try openEachTab(app)

        // The tint and the tokens change with the appearance, so each tab is
        // audited again in dark.
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        XCUIDevice.shared.appearance = .dark
        try openEachTab(app)
    }

    @MainActor
    func testHiddenSidebarCanComeBack() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only an iPad has the sidebar")
        let app = launchSignedIn()
        let now = app.tabControl("Now")
        XCTAssertTrue(now.waitForExistence(timeout: 30))

        let toggle = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "sidebar")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "no button hides the sidebar")
        toggle.tap()
        XCTAssertTrue(wait(for: now, hittable: false), "the sidebar did not hide")

        // The sidebar's own toggle goes away with it and the detail column's
        // comes in, and on the iPad in CI (iOS 26.5) a tap before the new
        // one could be hit went to the old one, and the sidebar stayed
        // hidden. So wait until a toggle can be tapped.
        XCTAssertTrue(wait(for: toggle, hittable: true), "no button brings the sidebar back")
        toggle.tap()
        XCTAssertTrue(wait(for: now, hittable: true), "the sidebar did not come back")

        // Upright, the Agents tab's list and detail fold the sidebar behind
        // the list's button, which brings it back.
        let orientation = XCUIDevice.shared.orientation
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .portrait
        app.tabControl("Agents").tap()
        XCTAssertTrue(app.staticTexts["status-detail-empty"].waitForExistence(timeout: 15), "the Agents tab shows no detail")
        XCTAssertTrue(wait(for: now, hittable: false), "the Agents tab kept the sidebar out")
        app.revealSidebar()
        XCTAssertTrue(now.isHittable, "the list's button did not bring the sidebar back")
    }

    /// On an iPad the sidebar lists the person's boards under Boards in the
    /// picker's order, a board's row opens that board and is the row
    /// selected, and the Settings row opens Settings.
    @MainActor
    func testSidebarListsTheBoardsAndSettings() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only an iPad has the sidebar")
        let app = launchSignedIn()

        let boards = app.buttons.matching(identifier: "sidebar-board")
        XCTAssertTrue(boards.firstMatch.waitForExistence(timeout: 30), "no board rows")
        XCTAssertEqual(
            boards.allElementsBoundByIndex.map(\.label),
            ["Mobile", "Stride Development", "Sales", "My board", "Partner launch"]
        )

        let sales = boards.matching(NSPredicate(format: "label == %@", "Sales")).firstMatch
        sales.tap()
        let picker = app.buttons["board-picker"].firstMatch
        XCTAssertTrue(picker.wait(for: \.label, toEqual: "Sales", timeout: 10), "the row did not open Sales")
        XCTAssertTrue(sales.isSelected, "the shown board's row is not selected")
        XCTAssertFalse(app.tabControl("Boards").isSelected, "the Boards row is selected beside the board's")
        try app.auditAccessibility { $0.isOnLazyCard || self.ignoringSidebarContrast($0) }

        let settings = app.buttons["sidebar-settings"]
        XCTAssertTrue(settings.exists, "no Settings row")
        settings.tap()
        let heading = app.staticTexts["sheet-title"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "the Settings row did not open Settings")
        XCTAssertEqual(heading.label, "Settings")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(heading.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testCornerButtonsOpenNewTaskAndSettings() throws {
        let app = launchSignedIn()
        app.tabControl("Now").tap()

        // New task's sheet closes with Cancel and Settings with Close;
        // `SettingsUITests` covers what Settings shows.
        for (button, title, close) in [("New task", "New task", "Cancel"), ("Settings", "Settings", "Close")] {
            let control = app.buttons[button].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 30), "no \(button) button")
            control.tap()

            let heading = app.staticTexts["sheet-title"]
            XCTAssertTrue(heading.waitForExistence(timeout: 10))
            XCTAssertEqual(heading.label, title)
            // On an iPad the shell, dimmed behind the form sheet, is out of
            // VoiceOver's reach, and the Settings sheet's lower rows run past
            // its edge, where the audit judged "Review recorded" against the
            // dimmed screen; `SettingsUITests` audits each row wholly inside.
            try app.auditAccessibility { issue in issue.isBehindFormSheet || issue.isPastSheetEdge }
            app.buttons[close].firstMatch.tap()
            XCTAssertTrue(heading.waitForNonExistence(timeout: 10))
        }
    }

    @MainActor
    func testTabsFitTheLargestTextInGerman() throws {
        let app = launchSignedIn(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        for tab in ["Jetzt", "Überprüfung", "Boards", "Agenten"] {
            app.revealSidebar()
            let control = app.tabControl(tab)
            XCTAssertTrue(control.waitForExistence(timeout: 30), "no \(tab) tab")
            control.tap()
            XCTAssertEqual(app.staticTexts["tab-title"].label, tab)
            // A clipped German row fails here, on every tab's screen. The
            // lazy Now cards are audited too: at the largest size the audit
            // has no larger text to push them off the screen with.
            try app.auditAccessibility {
                $0.isNowFilterLabelClippedBeforeIOS26 || $0.isBoardColumnLabelClipped || self.ignoringSidebarContrast($0)
            }
        }
    }

    /// Opens each tab in turn, checks its title and audits it.
    @MainActor
    private func openEachTab(_ app: XCUIApplication) throws {
        for tab in Self.tabs {
            // The Agents tab's columns can hide the sidebar.
            app.revealSidebar()
            let control = app.tabControl(tab)
            XCTAssertTrue(control.waitForExistence(timeout: 30), "no \(tab) tab")
            control.tap()

            let title = app.staticTexts["tab-title"]
            XCTAssertTrue(title.waitForExistence(timeout: 10))
            XCTAssertEqual(title.label, tab)
            // The audit's larger text pushes the lazy Now cards and Review
            // rows off the screen.
            try app.auditAccessibility { $0.isOnLazyCard || self.ignoringSidebarContrast($0) }
        }
    }

    /// The audit misreads the contrast of an iPad's sidebar rows
    /// (`isOnSidebarRow`) and of its short mono text, the filter counts and
    /// the cards' identifiers and ages, and the Boards initials and label
    /// chips, and scrolls the Now cards under the tab bar. On iOS 26 it also
    /// misjudges the Agents tab's small status text
    /// (`isOnStatusTextMisjudgedOnIOS26`). Only those issues are ignored.
    @MainActor
    private func ignoringSidebarContrast(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnSegmentCount || issue.isOnCardMonoText || issue.isOnSidebarRow
            || issue.isOnBoardsSmallTextOnIPad || issue.isOnStatusTextMisjudgedOnIOS26
    }

    @MainActor
    private func wait(for element: XCUIElement, hittable: Bool) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == %@", NSNumber(value: hittable)),
            object: element
        )
        return XCTWaiter().wait(for: [expectation], timeout: 10) == .completed
    }
}
