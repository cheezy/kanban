import XCTest

/// The Settings sheet the avatar opens (W2814): the person, Notify me, the
/// eleven switches, quiet hours in their zone, this device and Sign out, and
/// the account's links to the web. The stub's settings are Decisions only with
/// Mentioned on as well, so Custom shows, with Hook failed and Agent silent
/// left out as an older server does, and quiet hours run 22:00 to 7:00 in
/// London; the stub keeps each change the sheet saves
/// (`SettingsFixtureServer`).
final class SettingsUITests: XCTestCase {
    /// At the largest text in German everything reads in German, and the
    /// audit passes at the top and, a third of the sheet at a time, down to
    /// the foot.
    @MainActor
    func testReadsInGermanAtTheLargestText() throws {
        let app = launchIntoSettings(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertEqual(app.staticTexts["sheet-title"].label, "Einstellungen")
        XCTAssertTrue(app.staticTexts["Benachrichtigen bei"].exists, "no Notify me heading in German")
        try app.auditAccessibility { self.ignoringKnownIssues($0) }

        let signOut = app.buttons["settings-sign-out"]
        try app.auditScrolling(downTo: app.staticTexts["settings-foot"], inScrollViewTitled: "sheet-title") {
                self.ignoringKnownIssues($0)
            }
        XCTAssertEqual(signOut.label, "Von diesem Gerät abmelden")
        XCTAssertEqual(app.links["settings-privacy-policy"].label, "Datenschutzerklärung")
        XCTAssertEqual(app.links["settings-delete-account"].label, "Ihr Konto löschen")
        // VoiceOver reads a title without the soft hyphens that let a word
        // too wide for its row break. "Benutzerdefiniert" holds one on the
        // iPhone 18 Pro too, where reading the drawn text failed the first
        // check, and both hold one on the iPhone Duo's outer display; a
        // device that marks neither cannot fail these (W2972).
        let custom = app.descendants(matching: .any)["settings-custom"]
        let sounds = app.descendants(matching: .any)["settings-system-sounds"]
        XCTAssertTrue(custom.label.hasPrefix("Benutzerdefiniert"), custom.label.debugDescription)
        XCTAssertEqual(sounds.label, "Töne und Banner in den iOS-Einstellungen", sounds.label.debugDescription)
        // The switch still reads the quiet hours line with its zone, now
        // drawn through HyphenatingText (D487). The stub's London zone holds
        // no word too wide for a phone's row, so the reading without soft
        // hyphens is proved by NotifyUITests.testAGermanZoneReadsWithoutItsHyphens,
        // whose zone is marked on the iPhones, through the same label.
        let quiet = app.switches["settings-quiet-switch"]
        XCTAssertTrue(quiet.label.contains("Vereinigtes Königreich (Ortszeit)"), quiet.label.debugDescription)
    }

    /// At the largest text a switch row stacks its switch under its text, and
    /// the whole row is the switch to VoiceOver: it reads the German title
    /// and turns when its switch is tapped (W2972). The audit finds the
    /// text with no element at only some scroll stops when the row is not
    /// the switch, so this asserts it directly. It opens Settings by tapping
    /// the German avatar, or the iPad sidebar's last row, the one test that
    /// gets there by taps at the largest text (W3013).
    @MainActor
    func testASwitchRowIsTheSwitchAtTheLargestText() {
        let launched = launchSignedIn(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        let app = openSettingsByTaps(in: launched, locale: "de")

        let reviewed = app.switches["settings-switch-task_reviewed"]
        XCTAssertTrue(reviewed.waitForExistence(timeout: 10), "the row has no switch")
        XCTAssertTrue(reviewed.label.hasPrefix("Überprüfung erfasst"), "the switch does not read its title: \(reviewed.label)")
        // The row is about 450 points tall and starts some 3,500 points down
        // the sheet, so its middle can be hit while the switch at its foot is
        // still below the sheet: drag the sheet's own scroll view until the
        // part of it the window shows, above the tab bar behind a phone's
        // sheet (44 points higher on iOS 26) and the Duo's home-indicator
        // strip, holds the whole row; the row's 450 points plus 60 fit in
        // that part on every phone and the iPad's form sheet. That part, not
        // the window or the scroll view alone: an iPad's form sheet is
        // shorter than the screen, and a drag from 80% down the window landed
        // on the dimmed screen below it, while a phone's scroll view reaches
        // below the window, where a tap turns nothing (W2972).
        let sheet = app.sheetScrollView
        XCTAssertTrue(sheet.exists, "no Settings sheet")
        let shown = app.scroll(reviewed, intoAuditedPartOf: sheet)
        XCTAssertTrue(
            shown.contains(reviewed.frame),
            "the row never came wholly into view: \(reviewed.frame) in the shown sheet's \(shown)"
        )
        // The switch's frame is the whole row with its text, not a switch
        // alone, about 31 points tall: with the row's representation gone the
        // drawn switch kept the identifier and the label, and only its frame
        // told the two apart (W2972).
        XCTAssertGreaterThan(reviewed.frame.height, 100, "the switch is not the whole row: \(reviewed.frame)")
        let before = reviewed.value as? String
        // The drawn switch sits at the row's leading edge under the text;
        // the row's middle is the text, which does not turn it.
        reviewed.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 25, dy: reviewed.frame.height - 15))
            .tap()
        XCTAssertTrue(waitFor(reviewed, value: before == "1" ? "0" : "1", timeout: 10), "the row's switch did not turn: \(reviewed.frame) in the shown sheet's \(shown)")
    }

    /// VoiceOver reads each quiet-hours time row's name once, at the normal
    /// size and at the largest, where the picker goes under its name. There
    /// the picker also took the name as its label, and every phone read
    /// "Starts" twice at the accessibility sizes, as the drawn name and as
    /// the picker; the walk of the iPhone Duo found it (W2974). The one
    /// element named is the drawn text, never a picker that hides it.
    @MainActor
    func testATimeRowReadsItsNameOnce() {
        for size in [nil, "UICTContentSizeCategoryAccessibilityXXXL"] {
            let app = launchIntoSettings(textSize: size)
            let sheet = app.sheetScrollView
            for (name, identifier) in [("Starts", "settings-quiet-start"), ("Ends", "settings-quiet-end")] {
                let picker = app.datePickers[identifier]
                XCTAssertTrue(picker.waitForExistence(timeout: 10), "no \(name) picker at \(size ?? "the normal size")")
                let part = app.scroll(picker, intoAuditedPartOf: sheet, attempts: 30)
                XCTAssertTrue(part.contains(picker.frame), "the \(name) picker \(picker.frame) is not in the shown part \(part)")
                let named = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ","))
                XCTAssertEqual(named.count, 1, "\(name) is read \(named.count) times at \(size ?? "the normal size")")
                XCTAssertTrue(app.staticTexts[name].exists, "the drawn \(name) is not what VoiceOver reads at \(size ?? "the normal size")")
                XCTAssertFalse(picker.label.hasPrefix(name), "the \(name) picker names itself at \(size ?? "the normal size")")
                XCTAssertTrue(picker.isHittable, "the \(name) picker cannot be reached at \(size ?? "the normal size")")
            }
        }
    }

    /// The sheet shows the person, the presets with Custom chosen, the
    /// switches as saved and this device, and the audit passes in both
    /// appearances, each on a fresh launch so the audit never reads a screen
    /// still changing colour.
    @MainActor
    func testShowsTheSettingsInBothAppearances() throws {
        try forEachAppearance {
            let app = launchIntoSettings()

            XCTAssertTrue(app.descendants(matching: .any)["settings-account"].label.contains("Alex Example"))
            let modes = app.buttons.matching(identifier: "settings-mode")
            XCTAssertEqual(modes.count, 2, "the presets")
            XCTAssertFalse(modes.element(boundBy: 0).isSelected, "a preset is chosen")
            XCTAssertTrue(app.descendants(matching: .any)["settings-custom"].exists, "no Custom line")
            XCTAssertEqual(switchValue("review_requested", in: app), "1")
            XCTAssertEqual(switchValue("task_reviewed", in: app), "0")
            XCTAssertEqual(switchValue("mentioned", in: app), "1")
            XCTAssertEqual(app.switches["settings-quiet-switch"].value as? String, "1", "quiet hours are off")
            // What quiet hours hold reads as its own text after the switch (W2970).
            let held = app.staticTexts["settings-quiet-held"]
            XCTAssertEqual(
                held.label,
                "Updates held in quiet hours arrive when quiet hours end, and decisions wait for one summary then."
            )
            XCTAssertGreaterThanOrEqual(
                held.frame.minY,
                app.switches["settings-quiet-switch"].frame.maxY,
                "the line is not after the quiet hours switch"
            )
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
        let app = launchIntoSettings()

        app.buttons.matching(identifier: "settings-mode").element(boundBy: 1).tap()
        XCTAssertTrue(waitFor(app.switches["settings-switch-task_reviewed"], value: "1", timeout: 10), "Every event left a switch off")
        XCTAssertFalse(app.descendants(matching: .any)["settings-custom"].exists, "Custom shows for a preset")

        let reviewed = app.switches["settings-switch-task_reviewed"]
        app.scroll(untilHittable: reviewed)
        reviewed.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(waitFor(reviewed, value: "0", timeout: 10), "the switch did not turn off")
        XCTAssertTrue(app.descendants(matching: .any)["settings-custom"].waitForExistence(timeout: 10), "no Custom line")

        closeSettings(app)
        // Opened again by tapping, as a person reopens it (W3013).
        let reopened = openSettingsByTaps(in: app)
        XCTAssertEqual(switchValue("task_reviewed", in: reopened), "0", "the switch was not saved")
        XCTAssertEqual(switchValue("goal_completed", in: reopened), "1", "the preset was not saved")
    }

    /// Agent silent, off in an answer that leaves it out, turns on with a
    /// tap, is saved alone and is still on when the sheet reads the settings
    /// again; Every event then turns Hook failed on with it.
    @MainActor
    func testSwitchingAgentSilentOnIsSentAndShownAfterAReload() {
        let app = launchIntoSettings()
        let silent = app.switches["settings-switch-agent_silent"]
        XCTAssertTrue(silent.waitForExistence(timeout: 10), "no Agent silent switch")
        XCTAssertEqual(silent.label, "Agent silent, An agent you follow stops sending signals while working on a task")
        XCTAssertEqual(silent.value as? String, "0", "a switch the answer leaves out is on")
        XCTAssertEqual(switchValue("agent_hook_failed", in: app), "0")

        let part = app.scroll(silent, intoAuditedPartOf: app.sheetScrollView)
        XCTAssertTrue(part.contains(silent.frame), "the row \(silent.frame) is not in the shown part \(part)")
        silent.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(waitFor(silent, value: "1", timeout: 10), "the switch did not turn on")

        closeSettings(app)
        let reopened = openSettingsByTaps(in: app)
        XCTAssertEqual(switchValue("agent_silent", in: reopened), "1", "the switch was not saved")
        XCTAssertEqual(switchValue("agent_hook_failed", in: reopened), "0", "saving one switch turned on the other")

        reopened.buttons.matching(identifier: "settings-mode").element(boundBy: 1).tap()
        XCTAssertTrue(
            waitFor(reopened.switches["settings-switch-agent_hook_failed"], value: "1", timeout: 10),
            "Every event left Hook failed off"
        )
        XCTAssertFalse(reopened.descendants(matching: .any)["settings-custom"].exists, "Custom shows for a preset")
    }

    /// A zone found by search becomes the one quiet hours follow.
    @MainActor
    func testAZoneFoundBySearchIsSaved() {
        let app = launchIntoSettings()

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
        XCTAssertTrue(waitFor(zone, labelContaining: "Central European Time"), zone.label)
    }

    /// A search that matches nothing says so.
    @MainActor
    func testAZoneSearchWithNoMatchSaysSo() {
        let app = launchIntoSettings()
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
    /// the sheet says that instead. Sign out and the account's links show in
    /// each.
    @MainActor
    func testTheStatesTheFixturesNeverReach() throws {
        let states = [
            ("fail", "settings-failed", "Your settings couldn't be loaded."),
            ("offline", "settings-nothing-saved", "You're offline, and no settings are saved on this device yet."),
            ("plan", "settings-plan-required", "Notification settings are part of the Organization plan."),
        ]
        for (state, identifier, text) in states {
            let app = launchIntoSettings(arguments: ["-StrideStubSettings", state])

            let line = app.descendants(matching: .any)[identifier].firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 10), "no \(state) line")
            XCTAssertTrue(line.label.contains(text), line.label)
            XCTAssertFalse(app.buttons.matching(identifier: "settings-mode").firstMatch.exists, "\(state) shows the presets")
            XCTAssertTrue(app.buttons["settings-sign-out"].exists, "no Sign out when \(state)")
            if state == "fail" { XCTAssertTrue(app.buttons["settings-retry"].isEnabled, "Try again is off") }
            try app.auditAccessibility { self.ignoringKnownIssues($0) }
            assertAccountLinks(in: app, when: state)
        }
    }

    /// The privacy policy and the way to delete the account are links, as
    /// VoiceOver reads them, and each opens the browser.
    @MainActor
    func testTheAccountLinksOpenTheBrowser() {
        let app = launchIntoSettings()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        addTeardownBlock { @MainActor in safari.terminate() }

        for (identifier, label) in Self.accountLinks {
            let link = app.links[identifier]
            app.scroll(untilHittable: link)
            XCTAssertEqual(link.label, label)
            XCTAssertGreaterThanOrEqual(link.frame.height, 44, "\(label) is too low to tap")
            link.tap()
            XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30), "\(label) did not open the browser")

            // Closed, so the next link has to open it again.
            safari.terminate()
            app.activate()
            XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "\(label) closed Settings")
        }
    }

    /// Offline with the settings read before, as a cached copy shows them,
    /// the sheet says changes need a connection, nothing can change, and the
    /// audit passes over the rows drawn in ink-3 in both appearances.
    @MainActor
    func testOfflineSettingsShowButCannotChange() throws {
        try forEachAppearance {
            let app = launchIntoSettings(arguments: ["-StrideStubSettings", "cached"])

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
            assertAccountLinks(in: app, when: "offline with the settings saved")
        }
    }

    /// While iOS was never asked, as after Not now, the last quiet hours row
    /// is Turn on notifications, in place of the link to iOS Settings; it
    /// has iOS ask, and the link takes its place once iOS has an answer. The
    /// audit passes over the row in both appearances.
    @MainActor
    func testTurnOnNotificationsBecomesTheLinkOnceAnswered() throws {
        try forEachAppearance {
            let app = launchIntoSettings(arguments: ["-StrideStubNotify", "notnow"])
            let turnOn = app.buttons["settings-turn-on"]
            let link = app.descendants(matching: .any)["settings-system-sounds"].firstMatch
            XCTAssertTrue(turnOn.waitForExistence(timeout: 10), "no Turn on notifications")
            XCTAssertEqual(turnOn.label, "Turn on notifications")
            XCTAssertFalse(link.exists, "the link to iOS Settings shows before iOS was asked")
            let part = app.scroll(turnOn, intoAuditedPartOf: app.sheetScrollView)
            XCTAssertTrue(part.contains(turnOn.frame), "the row \(turnOn.frame) is not in the shown part \(part)")
            XCTAssertGreaterThanOrEqual(turnOn.frame.height, 44, "the row is too low to tap")
            try app.auditAccessibility { self.ignoringKnownIssues($0) }

            turnOn.tap()

            XCTAssertTrue(link.waitForExistence(timeout: 10), "no link to iOS Settings after the answer")
            XCTAssertEqual(link.label, "Sounds and banners in iOS Settings")
            XCTAssertTrue(turnOn.waitForNonExistence(timeout: 10), "Turn on notifications stayed after the answer")
        }
    }

    /// At the largest text the row reads in German, with no soft hyphen in
    /// its label though "Benachrichtigungen" breaks, can be reached, and the
    /// audit passes on the way down to it.
    @MainActor
    func testTurnOnNotificationsReadsInGermanAtTheLargestText() throws {
        let app = launchIntoSettings(
            locale: "de",
            textSize: "UICTContentSizeCategoryAccessibilityXXXL",
            arguments: ["-StrideStubNotify", "notnow"]
        )
        let turnOn = app.buttons["settings-turn-on"]
        XCTAssertTrue(turnOn.waitForExistence(timeout: 10), "no Turn on notifications")
        XCTAssertEqual(turnOn.label, "Benachrichtigungen aktivieren", turnOn.label.debugDescription)

        try app.auditScrolling(downTo: turnOn, inScrollViewTitled: "sheet-title") { self.ignoringKnownIssues($0) }

        let part = app.scroll(turnOn, intoAuditedPartOf: app.sheetScrollView)
        XCTAssertTrue(part.contains(turnOn.frame), "the row \(turnOn.frame) is not in the shown part \(part)")
        turnOn.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["settings-system-sounds"].firstMatch.waitForExistence(timeout: 10),
            "no link to iOS Settings after the answer"
        )
    }

    /// The way a person gets there by taps: Not now in the first prompt,
    /// then the avatar, then Turn on notifications, which iOS's refusal
    /// turns into the link, and opening Settings again keeps it.
    @MainActor
    func testNotNowThenTurnOnFromSettings() {
        let app = launchSignedIn(arguments: ["-StrideStubNotify", "deny"])
        let notNow = app.buttons["notify-not-now"]
        XCTAssertTrue(notNow.wait(for: \.isHittable, toEqual: true, timeout: 30), "no first prompt")
        notNow.tap()
        XCTAssertTrue(app.staticTexts["notify-title"].waitForNonExistence(timeout: 10), "the prompt stayed after Not now")

        let settings = openSettingsByTaps(in: app)
        let turnOn = settings.buttons["settings-turn-on"]
        let link = settings.descendants(matching: .any)["settings-system-sounds"].firstMatch
        XCTAssertTrue(turnOn.waitForExistence(timeout: 10), "Settings offers no Turn on notifications after Not now")
        let part = settings.scroll(turnOn, intoAuditedPartOf: settings.sheetScrollView)
        XCTAssertTrue(part.contains(turnOn.frame), "the row \(turnOn.frame) is not in the shown part \(part)")
        turnOn.tap()
        XCTAssertTrue(link.waitForExistence(timeout: 10), "no link to iOS Settings after a refusal")
        XCTAssertFalse(settings.staticTexts["notify-title"].exists, "the first prompt came back")

        closeSettings(settings)
        let reopened = openSettingsByTaps(in: app)
        XCTAssertTrue(link.waitForExistence(timeout: 10), "no link when Settings opens again")
        XCTAssertFalse(reopened.buttons["settings-turn-on"].exists, "Turn on notifications came back after a refusal")
    }

    /// Cancel keeps the device signed in; Sign out ends the sign-in and
    /// shows the Sign in screen.
    @MainActor
    func testSignOutAsksFirst() {
        let app = launchIntoSettings()
        let signOut = app.buttons["settings-sign-out"]
        app.scroll(untilHittable: signOut)

        signOut.tap()
        XCTAssertTrue(app.dialogButton("Sign out").waitForExistence(timeout: 10), "Sign out did not ask")
        // The action sheet hung on the button, at every size below the
        // accessibility ones; `AccessibilityAuditUITests` asserts the alert
        // at the largest text (`SettingsModel.isConfirmingSignOutInAlert`).
        XCTAssertFalse(app.alerts.firstMatch.exists, "the question is an alert at the default text")
        app.cancelDialog()
        XCTAssertTrue(app.dialogButton("Sign out").waitForNonExistence(timeout: 10), "Cancel kept the question")
        // Waited for: the sheet under a question comes back into reach a
        // moment after the question's buttons go (W2819).
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "Cancel closed Settings")

        // Hittable, not only there: the sheet's button comes back into
        // reach a moment after the question goes, and the question shows
        // while it still comes up (W2818).
        XCTAssertTrue(signOut.wait(for: \.isHittable, toEqual: true, timeout: 10), "Sign out cannot be tapped again")
        signOut.tap()
        let confirm = app.dialogButton("Sign out")
        XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 10), "Sign out did not ask again, or its answer cannot be tapped")
        confirm.tap()

        XCTAssertTrue(app.buttons["Sign in"].firstMatch.waitForExistence(timeout: 30), "no Sign in screen after Sign out")
        // Waited for: with the animations on, as an audited run has them, an
        // iPad shows Sign in behind the form sheet while the sheet still
        // slides away (W2819).
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForNonExistence(timeout: 10), "Settings stayed after Sign out")
    }

    // MARK: Helpers

    /// The Account group's links, by identifier, and how each reads.
    private static let accountLinks = [
        ("settings-privacy-policy", "Privacy Policy"),
        ("settings-delete-account", "Delete your account"),
    ]

    /// Both of the Account group's links can be reached and tapped, as they
    /// can in every state of the sheet.
    @MainActor
    private func assertAccountLinks(in app: XCUIApplication, when state: String) {
        for (identifier, label) in Self.accountLinks {
            let link = app.links[identifier]
            app.scroll(untilHittable: link)
            XCTAssertTrue(link.isHittable, "\(label) cannot be reached when \(state)")
            XCTAssertTrue(link.isEnabled, "\(label) is off when \(state)")
            XCTAssertEqual(link.label, label)
        }
    }

    /// Opens Settings from the avatar, or on an iPad from the sidebar's
    /// Settings row.
    @MainActor
    private func openSettingsByTaps(in app: XCUIApplication, locale: String = "en") -> XCUIApplication {
        let control = app.isPad
            ? sidebarSettingsRow(in: app)
            : app.buttons[locale == "de" ? "Einstellungen" : "Settings"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 30), "no Settings button")
        control.tap()
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "Settings did not open")
        XCTAssertTrue(app.buttons["settings-close"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10), "Settings did not settle")
        return app
    }

    /// The iPad sidebar's Settings row, its last. At the largest text in
    /// German the rows above it run past the screen's end, and the list has
    /// not made the row yet, so the sidebar's own column is dragged until
    /// the row can be hit (`scrollSidebar(toward:)`).
    @MainActor
    private func sidebarSettingsRow(in app: XCUIApplication) -> XCUIElement {
        let row = app.buttons["sidebar-settings"]
        XCTAssertTrue(app.buttons.matching(identifier: "sidebar-tab").firstMatch.waitForExistence(timeout: 30), "no sidebar")
        app.scrollSidebar(toward: row)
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

    /// The shell dimmed behind an iPad's form sheet, and on an iPad, whose
    /// form sheet is shorter than the screen, text past the sheet's edge,
    /// and text cut by the screen's edge (`isCutByScreenEdge`, W2972).
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isKnownOnSheet
    }
}
