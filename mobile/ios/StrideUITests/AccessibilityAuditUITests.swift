import XCTest

/// The accessibility and localisation pass over the screens and states no
/// other suite audits (W2819). Every other screen is audited by its own
/// suite, in both appearances and in German at the largest text. This one
/// adds the time zone list and the sign-out question, the Now tab's reply
/// and View attempt sheets, and Sign in, kept out of `SignInUITests`
/// because the gate's pin refuses a skip in a gate suite's file, in both
/// appearances (W3029), and, in German at
/// the largest text, where labels run longest, those two sheets, the
/// read-only task archived, decided, bare and gone, the Goal screen empty
/// and gone, and the New task sheet offline and refused. Each German state
/// has its own test, started through the stub sign-in; the first test holds
/// the two Settings screens in both appearances. `AuditedScreen` names the
/// test that audits each screen and stub state, `AuditCoverageTests` fails
/// when one has none, and `testEveryAuditedTestExists` here fails when a
/// test it names is gone (W3029).
final class AccessibilityAuditUITests: XCTestCase {
    // MARK: Settings

    /// The time zone list and the sign-out question pass the audit in both
    /// appearances, each on a fresh launch so the audit never reads a
    /// screen still changing colour (W2796). The test has the name W2819's
    /// testing strategy gives it: with these two, each screen the app shows
    /// has an audit in one suite or another, in both appearances, as
    /// `AuditedScreen.audits` lists (W3029).
    @MainActor
    func testEveryScreenPassesTheAudit() throws {
        try forEachAppearance {
            let app = launchIntoSettings()

            openZoneList(app)
            XCTAssertEqual(app.staticTexts["zone-title"].label, "Time zone")
            XCTAssertEqual(app.buttons["zone-cancel"].label, "Cancel")
            XCTAssertTrue(app.buttons.matching(identifier: "zone-row").firstMatch.waitForExistence(timeout: 10), "no zones")
            try app.auditAccessibility { $0.isKnownOnSheet }
            app.buttons["zone-cancel"].tap()
            XCTAssertTrue(app.staticTexts["zone-title"].waitForNonExistence(timeout: 10), "Cancel kept the zone list")

            let signOut = app.buttons["settings-sign-out"]
            let part = app.scroll(signOut, intoAuditedPartOf: app.sheetScrollView, excusing: .none)
            XCTAssertTrue(part.contains(signOut.frame), "Sign out was not brought into view")
            signOut.tap()
            // Hittable, not only there: the question shows while it still
            // comes up, and an audit then meets a moving screen (W2818).
            let confirm = app.dialogButton("Sign out")
            XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 10), "Sign out did not ask")
            // Whole in the window: an iPad shows the question as a narrow
            // popover, which cut its answer at the largest German text.
            let window = app.windows.firstMatch.frame
            XCTAssertTrue(window.contains(confirm.frame), "the answer runs past the window: \(confirm.frame) in \(window)")
            XCTAssertTrue(app.staticTexts["Sign out of this device?"].exists, "the question has no title")
            // The system draws the question, and its title is a label the
            // audit says cannot change its font size, so the Dynamic Type
            // check is left out while the question shows; its glass shows
            // the sheet behind it blurred, which in dark the audit took for
            // text with no element (W2819).
            try app.auditAccessibility(skipping: .dynamicType) { $0.isKnownOnSheet || $0.isBehindSystemDialog }
        }
    }

    /// In German at the largest text the zone list's Cancel, title and
    /// search each have their own line above the zones, a zone shows whole,
    /// and a search with no match says so where it can be read.
    @MainActor
    func testTheTimeZoneListFitsTheLargestTextInGerman() throws {
        let app = launchIntoSettings(locale: "de", textSize: Self.largestText)

        openZoneList(app)
        let cancel = app.buttons["zone-cancel"]
        let title = app.staticTexts["zone-title"]
        let search = app.textFields["zone-search"]
        XCTAssertEqual(cancel.label, "Abbrechen")
        XCTAssertEqual(title.label, "Zeitzone")
        XCTAssertEqual(search.label, "Zeitzonen suchen", "the search is not named in German")
        XCTAssertEqual(search.placeholderValue, "Suchen", "the search does not show its one word")
        XCTAssertLessThanOrEqual(cancel.frame.maxY, title.frame.minY, "Cancel and the title share a line")
        XCTAssertLessThanOrEqual(title.frame.maxY, search.frame.minY, "the title and the search share a line")
        let row = app.buttons.matching(identifier: "zone-row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no zones")
        XCTAssertLessThanOrEqual(search.frame.maxY, row.frame.minY, "the zones are not under the search")
        XCTAssertTrue(row.isHittable, "the first zone cannot be tapped")
        // Against the part of the list the window shows, not the window
        // alone: an iPad's form sheet is shorter than the screen (W2972).
        let zones = app.scrollViews.containing(.button, identifier: "zone-row").firstMatch
        let shown = app.auditedPart(of: zones, excusing: .none)
        XCTAssertTrue(shown.contains(row.frame), "the first zone does not show whole: \(row.frame) in \(shown)")
        try app.auditAccessibility { $0.isKnownOnSheet }

        // Typed after the audit: with the keyboard up the audit judges the
        // keyboard too (W2800, W2803).
        search.tap()
        search.typeText("Atlantis")
        let none = app.staticTexts["zone-none"]
        XCTAssertTrue(none.waitForExistence(timeout: 10), "no line for a search with no match")
        XCTAssertEqual(none.label, "Keine Zeitzone passt zu „Atlantis“")
        XCTAssertTrue(none.isHittable, "the line for a search with no match is covered")
    }

    /// In German at the largest text, on a plan without the app's
    /// notifications, where the sheet is short, Sign out asks first, in
    /// German and in an alert whose answer the window holds, Cancel keeps
    /// the device signed in, and the alert's answer signs it out.
    @MainActor
    func testSignOutAsksInGermanAtTheLargestText() throws {
        let app = launchIntoSettings(locale: "de", textSize: Self.largestText, arguments: ["-StrideStubSettings", "plan"])

        let plan = app.anyElement("settings-plan-required")
        XCTAssertTrue(plan.waitForExistence(timeout: 10), "no plan line")
        XCTAssertTrue(plan.label.contains("Benachrichtigungseinstellungen sind Teil des Organisations-Tarifs."), plan.label)
        try app.auditAccessibility { $0.isKnownOnSheet }

        let signOut = app.buttons["settings-sign-out"]
        let part = app.scroll(signOut, intoAuditedPartOf: app.sheetScrollView, excusing: .none)
        XCTAssertTrue(part.contains(signOut.frame), "Sign out was not brought into view")
        XCTAssertEqual(signOut.label, "Von diesem Gerät abmelden")
        signOut.tap()

        let confirm = app.dialogButton("Abmelden")
        // Hittable, not only there: the question shows while it still comes
        // up (W2818).
        XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 10), "Sign out did not ask, or its answer cannot be tapped")
        // An alert at the accessibility sizes: an iPad's action sheet is a
        // narrow popover, whose answer the window's bottom edge cut here
        // (`SettingsModel.isConfirmingSignOutInAlert`).
        XCTAssertTrue(app.alerts.firstMatch.exists, "the question is not an alert at the largest text")
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.contains(confirm.frame), "the answer runs past the window: \(confirm.frame) in \(window)")
        XCTAssertTrue(app.staticTexts["Von diesem Gerät abmelden?"].exists, "the question has no German title")
        let message = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Sie müssen sich erneut anmelden")).firstMatch
        XCTAssertTrue(message.exists, "the question does not say what signing out does")
        // Without the Dynamic Type check: the system draws the alert, and
        // on the iPhone 18 Pro the audit failed it with "User will not be
        // able to change the font size of this UILabel", as it failed the
        // action sheet's title (W2819). The blurred sheet behind the alert
        // raised no issue, so `isBehindSystemDialog` is not passed here.
        try app.auditAccessibility(skipping: .dynamicType) { $0.isKnownOnSheet }

        app.cancelDialog(labelled: "Abbrechen")
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 10), "Cancel kept the question")
        // Waited for: the sheet under an alert comes back into reach a
        // moment after the alert's buttons go.
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "Cancel closed Settings")

        // The alert's answer signs out as the action sheet's does. Scrolled
        // to again: on a phone the sheet came back at its top, with Sign out
        // below the window.
        let partAgain = app.scroll(signOut, intoAuditedPartOf: app.sheetScrollView, excusing: .none)
        XCTAssertTrue(partAgain.contains(signOut.frame), "Sign out was not brought back into view")
        XCTAssertTrue(signOut.wait(for: \.isHittable, toEqual: true, timeout: 10), "Sign out cannot be tapped again")
        signOut.tap()
        XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 10), "Sign out did not ask again")
        confirm.tap()
        XCTAssertTrue(app.buttons["Anmelden"].firstMatch.waitForExistence(timeout: 30), "no Sign in screen after Sign out")
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForNonExistence(timeout: 10), "Settings stayed after Sign out")
    }

    // MARK: Sign in

    /// Sign in, launched fresh in each appearance, passes the audit, as
    /// every other screen does. It is here rather than in `SignInUITests`,
    /// which holds a gate test: `repository_layout_test.exs` refuses a skip
    /// anywhere in a gate suite's file (W3029).
    @MainActor
    func testSignInPassesTheAuditInBothAppearances() throws {
        try XCTSkipUnless(XCUIApplication.runsAudits, "it only audits, and this run leaves the audits off")
        try forEachAppearance {
            let app = launchAtSignIn(stub: "allow")
            XCTAssertTrue(app.buttons["Sign in"].waitForExistence(timeout: 30), "no Sign in screen")
            try app.auditAccessibility()
        }
    }

    // MARK: Now

    /// A Now card's reply sheet, opened on a fresh launch in each
    /// appearance, passes the audit before its field is tapped (W3029).
    @MainActor
    func testTheReplySheetPassesTheAuditInBothAppearances() throws {
        try XCTSkipUnless(XCUIApplication.runsAudits, "it only audits, and this run leaves the audits off")
        try forEachAppearance {
            let app = launchSignedIn()
            openNowSheet(app, from: "Reply", titled: "Reply", closedBy: "Cancel")
            XCTAssertTrue(app.textViews["reply-text"].waitForExistence(timeout: 10), "no reply field")
            // The same excuse as NowUITests' reply test at the default text.
            try app.auditAccessibility { $0.isBehindFormSheet }
        }
    }

    /// A Now card's View attempt sheet, opened on a fresh launch in each
    /// appearance, passes the audit (W3029).
    @MainActor
    func testTheLastAttemptPassesTheAuditInBothAppearances() throws {
        try XCTSkipUnless(XCUIApplication.runsAudits, "it only audits, and this run leaves the audits off")
        try forEachAppearance {
            let app = launchSignedIn()
            openNowSheet(app, from: "View attempt", titled: "Last after_goal attempt", closedBy: "Close")
            let rows = app.descendants(matching: .any).matching(identifier: "attempt-row")
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "no exit code")
            try app.auditAccessibility { $0.isKnownOnAttemptSheet }
        }
    }

    /// In German at the largest text the reply sheet reads in German, the
    /// field's drawn label stays a text VoiceOver reads, and the audit
    /// passes at the top and at Send, the sheet's last line.
    @MainActor
    func testAReplyFitsTheLargestTextInGerman() throws {
        let app = launchSignedIn(locale: "de", textSize: Self.largestText)
        openNowSheet(app, from: "Antworten", titled: "Antworten", closedBy: "Abbrechen")

        // The label style draws in capitals, and XCUI reads the drawn text.
        let label = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Ihre Antwort")).firstMatch
        XCTAssertTrue(label.exists, "the field's label is hidden from VoiceOver")
        let field = app.textViews["reply-text"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no reply field")
        XCTAssertEqual(field.label, "Ihre Antwort")
        try app.auditAccessibility { $0.isKnownOnSheet }

        // Down the sheet's left margin, beside the field, which scrolls on
        // its own (W2969).
        let send = app.buttons["reply-send"]
        let part = app.scroll(send, intoAuditedPartOf: app.sheetScrollView, excusing: .none, across: 0.03)
        XCTAssertTrue(part.contains(send.frame), "Send was not brought into view")
        XCTAssertEqual(send.label, "Senden")
        XCTAssertFalse(send.isEnabled, "an empty reply can be sent")
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { $0.isKnownOnSheet }
    }

    /// In German at the largest text the View attempt sheet names its exit
    /// code and its duration in German, shows why there is no output, and
    /// passes the audit at the top and at that last line.
    @MainActor
    func testTheLastAttemptFitsTheLargestTextInGerman() throws {
        let app = launchSignedIn(locale: "de", textSize: Self.largestText)
        openNowSheet(app, from: "Versuch ansehen", titled: "Letzter after_goal-Versuch", closedBy: "Schließen")

        let rows = app.descendants(matching: .any).matching(identifier: "attempt-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "no exit code")
        XCTAssertEqual(rows.count, 2, "not the exit code and the duration alone")
        XCTAssertTrue(rows.element(boundBy: 0).label.hasPrefix("Exit-Code"), rows.element(boundBy: 0).label)
        XCTAssertTrue(rows.element(boundBy: 1).label.hasPrefix("Dauer"), rows.element(boundBy: 1).label)
        try app.auditAccessibility { $0.isKnownOnSheet || $0.isOnAttemptRowValueOnIPad }

        let note = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Die Ausgabe des Hooks")).firstMatch
        XCTAssertTrue(note.exists, "the sheet does not say why there is no output")
        let part = app.scroll(note, intoAuditedPartOf: app.sheetScrollView, excusing: .none)
        XCTAssertTrue(part.contains(note.frame), "the last line was not brought into view")
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { $0.isKnownOnSheet || $0.isOnAttemptRowValueOnIPad }
    }

    // MARK: The read-only task

    /// An archived task in German at the largest text: the notice reads in
    /// German at the top, and the older-comments button at the end.
    @MainActor
    func testAnArchivedTaskFitsTheLargestTextInGerman() throws {
        let app = openTask("archived", locale: "de", textSize: Self.largestText)

        let notice = app.anyElement("task-archived")
        XCTAssertTrue(notice.exists, "no archived notice")
        XCTAssertEqual(notice.label, "Diese Aufgabe wurde archiviert.")
        let top = app.scroll(notice, intoAuditedPartOf: taskScreen(in: app), excusing: .navigationAndTab)
        XCTAssertTrue(top.contains(notice.frame), "the archived notice does not show whole")
        try app.auditAccessibility { $0.isKnownOnTaskScreen }

        let older = app.buttons["task-older-comments"].firstMatch
        XCTAssertTrue(older.waitForExistence(timeout: 10), "no older-comments button")
        let part = app.scroll(older, intoAuditedPartOf: taskScreen(in: app), excusing: .navigationAndTab, attempts: 40)
        XCTAssertTrue(part.contains(older.frame), "the older-comments button was not brought into view")
        XCTAssertEqual(older.label, "Ältere Kommentare stehen im Web")
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { $0.isKnownOnTaskScreen }
    }

    /// A decided review's task in German at the largest text says so above
    /// its spec.
    @MainActor
    func testADecidedTaskFitsTheLargestTextInGerman() throws {
        let app = openTask("decided", locale: "de", textSize: Self.largestText)

        let notice = app.anyElement("task-decided")
        XCTAssertTrue(notice.exists, "no decided notice")
        XCTAssertEqual(notice.label, "Bereits entschieden")
        let part = app.scroll(notice, intoAuditedPartOf: taskScreen(in: app), excusing: .navigationAndTab)
        XCTAssertTrue(part.contains(notice.frame), "the decided notice does not show whole")
        XCTAssertLessThanOrEqual(app.staticTexts["task-name"].frame.maxY, notice.frame.minY, "the notice is not under the task's name")
        XCTAssertLessThanOrEqual(notice.frame.maxY, app.staticTexts["task-description-text"].frame.minY, "the notice is not above the spec")
        try app.auditAccessibility { $0.isKnownOnTaskScreen }
    }

    /// A bare task in German at the largest text says each empty section is
    /// empty, in German, each audited once scrolled wholly into view.
    @MainActor
    func testABareTaskFitsTheLargestTextInGerman() throws {
        let app = openTask("bare", locale: "de", textSize: Self.largestText)
        try app.auditAccessibility { $0.isKnownOnTaskScreen }

        let lines = [
            ("task-criteria-empty", "Noch keine Akzeptanzkriterien"),
            ("task-security-empty", "Keine Sicherheitsüberlegungen"),
            ("task-comments-empty", "Noch keine Kommentare"),
        ]
        for (identifier, text) in lines {
            let line = app.staticTexts[identifier]
            XCTAssertTrue(line.waitForExistence(timeout: 10), "no \(identifier) line")
            XCTAssertEqual(line.label, text)
            let part = app.scroll(line, intoAuditedPartOf: taskScreen(in: app), excusing: .navigationAndTab, attempts: 40)
            XCTAssertTrue(part.contains(line.frame), "\(identifier) was not brought into view")
            try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { $0.isKnownOnTaskScreen }
        }
    }

    /// A task that is gone says so in German at the largest text and offers
    /// the web, with the button whole in the part of the screen the audit
    /// judges.
    @MainActor
    func testAGoneTaskFitsTheLargestTextInGerman() throws {
        let app = launchSignedIn(locale: "de", textSize: Self.largestText, arguments: ["-StrideStubOpenTask", "gone"])

        let gone = app.anyElement("task-gone")
        XCTAssertTrue(gone.waitForExistence(timeout: 30), "no gone state")
        XCTAssertEqual(gone.label, "Diese Aufgabe ist nicht mehr auf Ihren Boards.")
        let web = app.buttons["task-open-on-web"].firstMatch
        XCTAssertEqual(web.label, "Im Web öffnen")
        // Clear of the tab bar, where a button still counts as hittable and
        // the audit's filter would excuse it (W2972).
        let screen = app.scrollViews.containing(.any, identifier: "task-gone").firstMatch
        let part = app.scroll(web, intoAuditedPartOf: screen, excusing: .navigationAndTab)
        XCTAssertTrue(part.contains(web.frame), "Open on the web was not brought into view")
        XCTAssertLessThanOrEqual(gone.frame.maxY, web.frame.minY, "the button is not under the line")
        try app.auditAccessibility { $0.isKnownOnTaskScreen }
    }

    // MARK: The Goal screen

    /// A goal with no tasks in German at the largest text shows five empty
    /// groups, each saying so in German, audited at the top and at the end.
    @MainActor
    func testAnEmptyGoalFitsTheLargestTextInGerman() throws {
        let app = openGoal("empty", locale: "de", textSize: Self.largestText)

        let empty = app.staticTexts.matching(identifier: "goal-group-empty")
        XCTAssertEqual(empty.count, 5, "not five empty groups")
        for line in empty.allElementsBoundByIndex {
            XCTAssertTrue(line.label.hasPrefix("Nichts in "), line.label)
        }
        try app.auditAccessibility { $0.isKnownOnGoalScreen }

        let last = empty.element(boundBy: 4)
        let screen = app.scrollViews.containing(.staticText, identifier: "goal-title").firstMatch
        let part = app.scroll(last, intoAuditedPartOf: screen, excusing: .navigationAndTab, attempts: 30)
        XCTAssertTrue(part.contains(last.frame), "the last group was not brought into view")
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { $0.isKnownOnGoalScreen }
    }

    /// A goal that is gone says so in German at the largest text and offers
    /// the Goals list, with the button whole in the part of the screen the
    /// audit judges.
    @MainActor
    func testAGoneGoalFitsTheLargestTextInGerman() throws {
        let app = launchSignedIn(locale: "de", textSize: Self.largestText, arguments: ["-StrideStubGoal", "gone"])

        let gone = app.staticTexts["goal-gone"]
        XCTAssertTrue(gone.waitForExistence(timeout: 30), "no gone line")
        XCTAssertEqual(gone.label, "Dieses Ziel gibt es nicht mehr, oder Sie können es nicht mehr sehen.")
        let goals = app.buttons["goal-show-goals"]
        XCTAssertEqual(goals.label, "Ziele anzeigen")
        // Clear of the tab bar, as the gone task's button is (W2972).
        let screen = app.scrollViews.containing(.staticText, identifier: "goal-gone").firstMatch
        let part = app.scroll(goals, intoAuditedPartOf: screen, excusing: .navigationAndTab)
        XCTAssertTrue(part.contains(goals.frame), "Show Goals was not brought into view")
        XCTAssertLessThanOrEqual(gone.frame.maxY, goals.frame.minY, "the button is not under the line")
        try app.auditAccessibility { $0.isKnownOnGoalScreen }
    }

    // MARK: New task

    /// Offline in German at the largest text the New task sheet says saving
    /// needs a connection, and the line passes the audit once scrolled
    /// wholly into view. Save being off offline is
    /// `CaptureUITests.testWaitsForAConnectionOffline`'s to prove.
    @MainActor
    func testANewTaskOfflineFitsTheLargestTextInGerman() throws {
        let app = launchSignedIn(locale: "de", textSize: Self.largestText, arguments: ["-StrideStubCapture", "offline"])
        openNewTask(app, label: "Neue Aufgabe")

        let offline = app.staticTexts["capture-offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 10), "no offline line")
        XCTAssertEqual(offline.label, "Zum Speichern ist eine Verbindung nötig.")
        try app.auditAccessibility { $0.isKnownOnSheet }

        let part = app.scroll(offline, intoAuditedPartOf: app.sheetScrollView, excusing: .none, across: 0.03, attempts: 30)
        XCTAssertTrue(part.contains(offline.frame), "the offline line was not brought into view")
        try app.auditAccessibility(skipping: [.dynamicType, .textClipped]) { $0.isKnownOnSheet }
    }

    /// A title the server refuses, in German at the largest text: the
    /// reason shows under the field, whole, and passes the audit with the
    /// keyboard away.
    @MainActor
    func testARefusedTitleFitsTheLargestTextInGerman() throws {
        let app = launchSignedIn(locale: "de", textSize: Self.largestText, arguments: ["-StrideStubCapture", "refuse-title"])
        openNewTask(app, label: "Neue Aufgabe")

        let title = app.textFields["capture-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "no title field")
        let titlePart = app.scroll(title, intoAuditedPartOf: app.sheetScrollView, excusing: .none, across: 0.03)
        XCTAssertTrue(titlePart.contains(title.frame), "the title field was not brought into view")
        title.tap()
        // Return puts the keyboard away, so Save and the audit are clear of
        // it (W2800, W2803). The title is short enough to show whole: with
        // the keyboard away a one-line field shows only the start of a
        // longer one, "Den Namen de…", which the clipped-text check fails
        // as it would in any one-line field (W2819).
        title.typeText("Widget\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10), "Return kept the keyboard")
        let save = app.buttons["capture-save"].firstMatch
        let savePart = app.scroll(save, intoAuditedPartOf: app.sheetScrollView, excusing: .none, across: 0.03)
        XCTAssertTrue(savePart.contains(save.frame), "Save was not brought into view")
        XCTAssertEqual(save.label, "Speichern")
        save.tap()

        let error = app.staticTexts["capture-title-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 10), "no field error after the refusal")
        let part = app.scroll(error, intoAuditedPartOf: app.sheetScrollView, excusing: .none, across: 0.03)
        XCTAssertTrue(part.contains(error.frame), "the field error was not brought into view")
        XCTAssertEqual(error.label, "should be at most 255 character(s)")
        XCTAssertLessThanOrEqual(title.frame.maxY, error.frame.minY, "the reason is not under the field")
        XCTAssertEqual(app.buttons["capture-cancel"].firstMatch.label, "Abbrechen")
        // The one audit here, so it keeps the clipped-text check for the
        // reason under the field.
        try app.auditAccessibility(skipping: .dynamicType) { $0.isKnownOnSheet }
    }

    // MARK: Coverage

    /// Every test `AuditedScreen` names is a test of the suite it names, so
    /// `AuditCoverageTests` cannot be met by a name alone: a test renamed or
    /// removed fails here with its name (W3029). It launches nothing.
    @MainActor
    func testEveryAuditedTestExists() {
        for test in AuditedScreen.namedTests.sorted(by: { $0.description < $1.description }) {
            // Every wrong name is reported in one run, not only the first.
            guard let suite = NSClassFromString("StrideUITests.\(test.suite)") as? XCTestCase.Type else {
                XCTFail("\(test.suite) is not a UI test suite")
                continue
            }
            let names = suite.defaultTestSuite.tests.map(\.name)
            XCTAssertTrue(names.contains { $0.hasSuffix(" \(test.method)]") }, "\(test) is not a test")
        }
    }

    // MARK: Helpers

    /// Opens the time zone list from the Settings sheet's zone row, and
    /// waits until its search can be tapped: the list's title shows while
    /// the sheet still slides in (W2818).
    @MainActor
    private func openZoneList(_ app: XCUIApplication) {
        let zone = app.buttons["settings-zone"]
        XCTAssertTrue(zone.waitForExistence(timeout: 10), "no zone row")
        let part = app.scroll(zone, intoAuditedPartOf: app.sheetScrollView, excusing: .none, attempts: 40)
        XCTAssertTrue(part.contains(zone.frame), "the zone row was not brought into view")
        zone.tap()
        XCTAssertTrue(app.staticTexts["zone-title"].waitForExistence(timeout: 10), "the zone list did not open")
        XCTAssertTrue(app.textFields["zone-search"].wait(for: \.isHittable, toEqual: true, timeout: 10), "the zone list did not settle")
    }

    /// Opens a Now card's sheet from the card's `button`, scrolling to the
    /// card first, since at the largest text it can lie screens down the lazy
    /// list, and waits until the sheet's `close` button can be tapped.
    @MainActor
    private func openNowSheet(_ app: XCUIApplication, from button: String, titled title: String, closedBy close: String) {
        XCTAssertTrue(app.staticTexts["tab-title"].waitForExistence(timeout: 30), "Now did not show")
        let open = app.buttons[button].firstMatch
        // A button under the tab bar counts as hittable, and its tap goes to
        // the bar (W2972).
        app.scroll(untilHittable: open, clearOf: app.tabBars.firstMatch)
        XCTAssertTrue(open.isHittable, "no \(button) button")
        open.tap()

        let heading = app.staticTexts["sheet-title"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "the sheet did not open")
        XCTAssertEqual(heading.label, title)
        XCTAssertTrue(app.buttons[close].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10), "the sheet did not settle")
    }

    /// The read-only task's scroll view, which holds its name.
    @MainActor
    private func taskScreen(in app: XCUIApplication) -> XCUIElement {
        app.scrollViews.containing(.staticText, identifier: "task-name").firstMatch
    }
}
