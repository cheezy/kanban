import XCTest

/// The Settings sheet the avatar opens (W2814): the person, Notify me, the
/// eight switches, quiet hours in their zone, this device and Sign out. The
/// stub's settings are Decisions only with Mentioned on as well, so Custom
/// shows, and quiet hours run 22:00 to 7:00 in London; the stub keeps each
/// change the sheet saves (`SettingsFixtureServer`).
final class SettingsUITests: XCTestCase {
    /// At the largest text in German everything reads in German, and the
    /// audit passes at the top and, a third of the sheet at a time, down to
    /// the foot.
    @MainActor
    func testReadsInGermanAtTheLargestText() throws {
        let app = openSettings(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertEqual(app.staticTexts["sheet-title"].label, "Einstellungen")
        XCTAssertTrue(app.staticTexts["Benachrichtigen bei"].exists, "no Notify me heading in German")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        let signOut = app.buttons["settings-sign-out"]
        try app.auditScrolling(downTo: app.staticTexts["settings-foot"], inScrollViewTitled: "sheet-title") {
                self.ignoringKnownIssues($0)
            }
        XCTAssertEqual(signOut.label, "Von diesem Gerät abmelden")
    }

    /// The sheet shows the person, the presets with Custom chosen, the
    /// switches as saved and this device, and the audit passes in both
    /// appearances, each on a fresh launch so the audit never reads a screen
    /// still changing colour.
    @MainActor
    func testShowsTheSettingsInBothAppearances() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = openSettings()

            XCTAssertTrue(app.descendants(matching: .any)["settings-account"].label.contains("Alex Example"))
            let modes = app.buttons.matching(identifier: "settings-mode")
            XCTAssertEqual(modes.count, 2, "the presets")
            XCTAssertFalse(modes.element(boundBy: 0).isSelected, "a preset is chosen")
            XCTAssertTrue(app.descendants(matching: .any)["settings-custom"].exists, "no Custom line")
            XCTAssertEqual(switchValue("review_requested", in: app), "1")
            XCTAssertEqual(switchValue("task_reviewed", in: app), "0")
            XCTAssertEqual(switchValue("mentioned", in: app), "1")
            XCTAssertEqual(app.switches["settings-quiet-switch"].value as? String, "1", "quiet hours are off")
            XCTAssertTrue(app.descendants(matching: .any)["settings-device"].label.contains("Alex's iPhone"))
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
            try app.auditScrolling(downTo: app.staticTexts["settings-foot"], inScrollViewTitled: "sheet-title") {
                self.ignoringKnownIssues($0)
            }
        }
    }

    /// Every event turns every switch on and drops Custom; a switch turned
    /// off brings Custom back, and the change is still there when the sheet
    /// opens again.
    @MainActor
    func testAModeAndASwitchSave() {
        let app = openSettings()

        app.buttons.matching(identifier: "settings-mode").element(boundBy: 1).tap()
        XCTAssertTrue(wait(for: app.switches["settings-switch-task_reviewed"], value: "1"), "Every event left a switch off")
        XCTAssertFalse(app.descendants(matching: .any)["settings-custom"].exists, "Custom shows for a preset")

        let reviewed = app.switches["settings-switch-task_reviewed"]
        app.scroll(untilHittable: reviewed)
        reviewed.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(wait(for: reviewed, value: "0"), "the switch did not turn off")
        XCTAssertTrue(app.descendants(matching: .any)["settings-custom"].waitForExistence(timeout: 10), "no Custom line")

        closeSettings(app)
        let reopened = openSettings(in: app)
        XCTAssertEqual(switchValue("task_reviewed", in: reopened), "0", "the switch was not saved")
        XCTAssertEqual(switchValue("goal_completed", in: reopened), "1", "the preset was not saved")
    }

    /// A zone found by search becomes the one quiet hours follow.
    @MainActor
    func testAZoneFoundBySearchIsSaved() {
        let app = openSettings()

        let zone = app.buttons["settings-zone"]
        app.scroll(untilHittable: zone)
        XCTAssertTrue(zone.label.contains("United Kingdom Time"), zone.label)
        zone.tap()

        let search = app.textFields["zone-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10), "no zone search")
        search.tap()
        search.typeText("Paris")
        let row = app.buttons.matching(identifier: "zone-row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no zone matches Paris")
        XCTAssertTrue(row.label.contains("Paris"), row.label)
        row.tap()

        XCTAssertTrue(app.staticTexts["zone-title"].waitForNonExistence(timeout: 10), "the zone list stayed")
        XCTAssertTrue(wait(for: zone, labelContaining: "Central European Time"), zone.label)
    }

    /// A search that matches nothing says so.
    @MainActor
    func testAZoneSearchWithNoMatchSaysSo() {
        let app = openSettings()
        let zone = app.buttons["settings-zone"]
        app.scroll(untilHittable: zone)
        zone.tap()

        let search = app.textFields["zone-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10), "no zone search")
        search.tap()
        search.typeText("Atlantis")

        let none = app.staticTexts["zone-none"]
        XCTAssertTrue(none.waitForExistence(timeout: 10), "no line for a search with no match")
        XCTAssertEqual(none.label, "No time zone matches “Atlantis”")
        app.buttons["zone-cancel"].tap()
        XCTAssertTrue(app.staticTexts["zone-title"].waitForNonExistence(timeout: 10), "Cancel kept the zone list")
    }

    /// Settings that cannot be read say so and can be tried again; offline
    /// with nothing saved, and on a plan without the app's notifications,
    /// the sheet says that instead. Sign out shows in each.
    @MainActor
    func testTheStatesTheFixturesNeverReach() throws {
        let states = [
            ("fail", "settings-failed", "Your settings couldn't be loaded."),
            ("offline", "settings-nothing-saved", "You're offline, and no settings are saved on this device yet."),
            ("plan", "settings-plan-required", "Notification settings are part of the Organization plan."),
        ]
        for (state, identifier, text) in states {
            let app = openSettings(arguments: ["-StrideStubSettings", state])

            let line = app.descendants(matching: .any)[identifier].firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 10), "no \(state) line")
            XCTAssertTrue(line.label.contains(text), line.label)
            XCTAssertFalse(app.buttons.matching(identifier: "settings-mode").firstMatch.exists, "\(state) shows the presets")
            XCTAssertTrue(app.buttons["settings-sign-out"].exists, "no Sign out when \(state)")
            if state == "fail" { XCTAssertTrue(app.buttons["settings-retry"].isEnabled, "Try again is off") }
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
        }
    }

    /// Offline with the settings read before, as a cached copy shows them,
    /// the sheet says changes need a connection, nothing can change, and the
    /// audit passes over the rows drawn in ink-3 in both appearances.
    @MainActor
    func testOfflineSettingsShowButCannotChange() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = openSettings(arguments: ["-StrideStubSettings", "cached"])

            XCTAssertTrue(
                app.staticTexts["settings-needs-connection"].waitForExistence(timeout: 10),
                "no line saying changes need a connection"
            )
            let modes = app.buttons.matching(identifier: "settings-mode")
            XCTAssertEqual(modes.count, 2, "the presets")
            XCTAssertFalse(modes.element(boundBy: 0).isEnabled, "a preset can change offline")
            XCTAssertFalse(app.switches["settings-switch-mentioned"].isEnabled, "a switch can change offline")
            XCTAssertFalse(app.buttons["settings-zone"].isEnabled, "the zone can change offline")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
            try app.auditScrolling(downTo: app.staticTexts["settings-foot"], inScrollViewTitled: "sheet-title") {
                self.ignoringKnownIssues($0)
            }
        }
    }

    /// Cancel keeps the device signed in; Sign out ends the sign-in and
    /// shows the Sign in screen.
    @MainActor
    func testSignOutAsksFirst() {
        let app = openSettings()
        let signOut = app.buttons["settings-sign-out"]
        app.scroll(untilHittable: signOut)

        signOut.tap()
        XCTAssertTrue(confirmButton(in: app).waitForExistence(timeout: 10), "Sign out did not ask")
        cancelDialog(in: app)
        XCTAssertTrue(confirmButton(in: app).waitForNonExistence(timeout: 10), "Cancel kept the question")
        XCTAssertTrue(app.staticTexts["sheet-title"].exists, "Cancel closed Settings")

        signOut.tap()
        let confirm = confirmButton(in: app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "Sign out did not ask again")
        confirm.tap()

        XCTAssertTrue(app.buttons["Sign in"].firstMatch.waitForExistence(timeout: 30), "no Sign in screen after Sign out")
        XCTAssertFalse(app.staticTexts["sheet-title"].exists, "Settings stayed after Sign out")
    }

    // MARK: Helpers

    /// Signs in through the stub and opens Settings from the avatar, or on an
    /// iPad from the sidebar's Settings row.
    @MainActor
    private func openSettings(
        locale: String = "en",
        textSize: String? = nil,
        arguments: [String] = []
    ) -> XCUIApplication {
        openSettings(in: launchSignedIn(locale: locale, textSize: textSize, arguments: arguments), locale: locale)
    }

    @MainActor
    private func openSettings(in app: XCUIApplication, locale: String = "en") -> XCUIApplication {
        let control = app.isPad
            ? sidebarSettingsRow(in: app)
            : app.buttons[locale == "de" ? "Einstellungen" : "Settings"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 30), "no Settings button")
        control.tap()
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "Settings did not open")
        return app
    }

    /// The iPad sidebar's Settings row, its last. At the largest text in
    /// German the rows above it run past the screen's end, and the list has
    /// not made the row yet, so this drags up the sidebar's own column until
    /// the row can be hit; a drag down the middle would scroll the detail.
    @MainActor
    private func sidebarSettingsRow(in app: XCUIApplication) -> XCUIElement {
        let row = app.buttons["sidebar-settings"]
        let tab = app.buttons.matching(identifier: "sidebar-tab").firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no sidebar")

        // Taken once: the first row leaves the list as the sidebar scrolls.
        let x = tab.frame.midX
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<8 where !row.isHittable {
            origin.withOffset(CGVector(dx: x, dy: app.frame.height * 0.75)).press(
                forDuration: 0.05,
                thenDragTo: origin.withOffset(CGVector(dx: x, dy: app.frame.height * 0.3)),
                withVelocity: .slow,
                thenHoldForDuration: 0.3
            )
        }
        return row
    }

    @MainActor
    private func closeSettings(_ app: XCUIApplication) {
        app.buttons["settings-close"].tap()
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForNonExistence(timeout: 10), "Settings stayed")
    }

    @MainActor
    private func switchValue(_ event: String, in app: XCUIApplication) -> String? {
        app.switches["settings-switch-\(event)"].value as? String
    }

    /// The dialog's Sign out, not the sheet's Sign out of this device.
    @MainActor
    private func confirmButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", "Sign out")).firstMatch
    }

    /// Cancel on an iPhone's action sheet; on an iPad the dialog is a
    /// popover with no Cancel, which a tap outside it closes.
    @MainActor
    private func cancelDialog(in app: XCUIApplication) {
        let cancel = app.buttons.matching(NSPredicate(format: "label == %@", "Cancel")).firstMatch
        if cancel.exists {
            cancel.tap()
        } else {
            app.otherElements["PopoverDismissRegion"].firstMatch.tap()
        }
    }

    @MainActor
    private func wait(for element: XCUIElement, value: String) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: 10) == .completed
    }

    @MainActor
    private func wait(for element: XCUIElement, labelContaining text: String) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: 10) == .completed
    }

    /// The shell dimmed behind an iPad's form sheet, and on an iPad, whose
    /// form sheet is shorter than the screen, text past the sheet's edge.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isBehindFormSheet || issue.isPastSheetEdge
    }
}
