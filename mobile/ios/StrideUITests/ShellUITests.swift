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
        XCTAssertTrue(now.wait(for: \.isHittable, toEqual: false, timeout: 10), "the sidebar did not hide")

        // The sidebar's own toggle goes away with it and the detail column's
        // comes in, and on the iPad in CI (iOS 26.5) a tap before the new
        // one could be hit went to the old one, and the sidebar stayed
        // hidden. So wait until a toggle can be tapped.
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 10), "no button brings the sidebar back")
        toggle.tap()
        XCTAssertTrue(now.wait(for: \.isHittable, toEqual: true, timeout: 10), "the sidebar did not come back")

        // Upright, the Agents tab's list and detail fold the sidebar behind
        // the list's button, which brings it back.
        let orientation = XCUIDevice.shared.orientation
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = orientation }
        XCUIDevice.shared.orientation = .portrait
        app.tabControl("Agents").tap()
        XCTAssertTrue(app.staticTexts["status-detail-empty"].waitForExistence(timeout: 15), "the Agents tab shows no detail")
        XCTAssertTrue(now.wait(for: \.isHittable, toEqual: false, timeout: 10), "the Agents tab kept the sidebar out")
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
        // The audit's larger text pushes the iPad sidebar's Settings row out
        // of its lazy list, as it does the cards.
        try app.auditAccessibility {
            $0.isOnLazyCard || $0.isOnSidebarSettingsPushedOut || self.ignoringSidebarContrast($0)
        }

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
                $0.isNowFilterLabelClipped || $0.isBoardColumnLabelClipped || self.ignoringSidebarContrast($0)
            }
        }
        try assertSidebarIconAboveTitle(app)
    }

    /// At the largest text a sidebar row puts its icon above its title, so
    /// the title has the row's whole width: beside the icon in the iPhone
    /// Duo's 235-point sidebar, German "Jetzt" broke mid-word (D491). The
    /// row is one button, so its screenshot tells: its first line of ink,
    /// the icon, has no wide gap, where an icon beside the title leaves the
    /// label's spacing between them. A phone's tab bar has no sidebar row.
    @MainActor
    private func assertSidebarIconAboveTitle(_ app: XCUIApplication) throws {
        app.revealSidebar()
        let row = app.tabControl("Jetzt")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no Jetzt tab")
        guard row.identifier == "sidebar-tab" else {
            // A phone's tab bar, or the Duo's column on its outer display;
            // an iPad always shows the sidebar here.
            XCTAssertFalse(app.isPad, "an iPad shows no sidebar row for Jetzt")
            return
        }
        XCTAssertFalse(row.isSelected, "the Jetzt row is still picked, so its selection bar would join its first line")
        // The row's screenshot must hold all of it, so bring it wholly on.
        app.scrollSidebar(toward: row)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(row.frame), "the Jetzt row is not wholly on the screen")

        let pixels = try ElementPixels(of: row)
        let lines = ElementPixels.bands(pixels.rows(where: pixels.isNeutralInk), joiningGapsUpTo: Int(2 * pixels.scale))
        let first = try XCTUnwrap(lines.first, "no ink in the Jetzt row")
        let columns = pixels.columns(where: pixels.isNeutralInk, in: first)
        let widest = zip(columns, columns.dropFirst()).map { $1 - $0 }.max() ?? 0
        XCTAssertLessThanOrEqual(
            Double(widest), 5 * pixels.scale,
            "the Jetzt row's first line has a gap of \(widest) pixels, so its icon sits beside its title"
        )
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
            // rows off the screen, and the iPad sidebar's Settings row out of
            // its lazy list.
            try app.auditAccessibility {
                $0.isOnLazyCard || $0.isOnSidebarSettingsPushedOut || self.ignoringSidebarContrast($0)
            }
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
}
