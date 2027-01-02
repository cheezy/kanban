import XCTest

extension XCTestCase {
    /// The largest accessibility text size, as a launch argument names it.
    static let largestText = "UICTContentSizeCategoryAccessibilityXXXL"

    /// Runs `body` once in the other appearance and once in the current
    /// one, and puts the current one back in a teardown block. `body`
    /// launches the app again each time, since an audit straight after a
    /// switch can read text that is still changing (W2796). Every test that
    /// audits a screen in both appearances goes through this, never a copy
    /// of the loop (W3029).
    @MainActor
    func forEachAppearance(_ body: () throws -> Void) rethrows {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            try body()
        }
    }

    /// Launches the app on the Sign in screen with the stub sign-in
    /// answering `stub` (`allow`, `cancel`, `locked` or `offline`), in the
    /// given language and text size, without tapping Sign in. Unless the run
    /// audits, the animations are off (W3012). `SignInUITests` and
    /// `AccessibilityAuditUITests` share it (W3029).
    @MainActor
    func launchAtSignIn(stub: String, locale: String = "en", textSize: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-StrideStubSignIn", stub, "-AppleLanguages", "(\(locale))"]
        if let textSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize]
        }
        app.turnAnimationsOffUnlessAuditing()
        app.launch()

        return app
    }

    /// Launches the app with the stub sign-in, in the given language and
    /// text size, and taps Sign in, which the stub always allows. The screens
    /// after it answer from the shared fixtures. `arguments` go to the app
    /// too, such as `-StrideStubApproval nomatch`, and `environment` is its
    /// environment, such as a `TZ`. Unless the run audits
    /// (`XCUIApplication.runsAudits`), the app launches with its animations
    /// off (`-StrideStubNoAnimations`, W3012). Pass `keepingAnimations` for
    /// a test that guards a race only the animations open: with them off,
    /// `FoldUITests.testChangesSentThroughAFoldLandOnce` passed eight runs
    /// in eight with D492's fix taken out (D492).
    @MainActor
    func launchSignedIn(
        locale: String = "en",
        textSize: String? = nil,
        arguments: [String] = [],
        environment: [String: String] = [:],
        keepingAnimations: Bool = false
    ) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment.merge(environment) { _, new in new }
        app.launchArguments = ["-StrideStubSignIn", "allow", "-AppleLanguages", "(\(locale))"]
        if let textSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize]
        }
        app.launchArguments += arguments
        if !keepingAnimations {
            app.turnAnimationsOffUnlessAuditing()
        }
        app.launch()

        // The Sign in button's label in the locales the tests launch in.
        let label = switch locale {
        case "de": "Anmelden"
        case "ja": "サインイン"
        default: "Sign in"
        }
        let signIn = app.buttons[label].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 30))
        signIn.tap()
        XCTAssertTrue(signIn.waitForNonExistence(timeout: 30))
        return app
    }

    /// Launches the app signed in straight onto the Review queue's first
    /// review (`-StrideStubOpenReview`), and over it its Request changes sheet
    /// when `requestChanges`, or with a note kept from its notification when
    /// `keptNote` (W3455), instead of tapping the Review tab, the queue's row
    /// and the button. Keep one test per screen that gets there by taps,
    /// through `openFirstReview` (W3013).
    @MainActor
    func launchIntoReview(
        locale: String = "en",
        textSize: String? = nil,
        arguments: [String] = [],
        requestChanges: Bool = false,
        keptNote: Bool = false
    ) -> XCUIApplication {
        let state = keptNote ? "kept" : requestChanges ? "changes" : "review"
        let app = launchSignedIn(locale: locale, textSize: textSize, arguments: arguments + ["-StrideStubOpenReview", state])
        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 30), "the review did not open")
        if requestChanges || keptNote {
            XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "Request changes did not open")
            // The title shows while the sheet still slides in; a tap then is lost.
            XCTAssertTrue(app.buttons["changes-cancel"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10), "Request changes did not settle")
        }
        return app
    }

    /// Launches the app signed in straight onto the Settings sheet
    /// (`-StrideStubOpenSettings`), instead of tapping the avatar or the
    /// iPad sidebar's last row (W3013).
    @MainActor
    func launchIntoSettings(
        locale: String = "en",
        textSize: String? = nil,
        arguments: [String] = []
    ) -> XCUIApplication {
        let app = launchSignedIn(locale: locale, textSize: textSize, arguments: arguments + ["-StrideStubOpenSettings"])
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 30), "Settings did not open")
        // The title shows while the sheet still slides in; a tap then is lost.
        XCTAssertTrue(app.buttons["settings-close"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10), "Settings did not settle")
        return app
    }

    /// Launches the app signed in straight onto the read-only task in
    /// `state` (`-StrideStubOpenTask`), on Boards.
    @MainActor
    func openTask(_ state: String, locale: String = "en", textSize: String? = nil) -> XCUIApplication {
        let app = launchSignedIn(locale: locale, textSize: textSize, arguments: ["-StrideStubOpenTask", state])
        let name = app.staticTexts["task-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 30), "the task did not open")
        return app
    }

    /// Launches the app signed in straight onto the Goal screen of the
    /// stub's goal in `state` (`-StrideStubGoal`), with any further
    /// `arguments`, and waits for its title.
    @MainActor
    func openGoal(_ state: String, locale: String = "en", textSize: String? = nil, arguments: [String] = []) -> XCUIApplication {
        let app = launchSignedIn(locale: locale, textSize: textSize, arguments: ["-StrideStubGoal", state] + arguments)
        XCTAssertTrue(app.staticTexts["goal-title"].waitForExistence(timeout: 30), "the goal did not show")
        return app
    }

    /// Launches the app signed in on an iPad lying down, where the review
    /// queue shows beside the review workspace, and turns it back after the
    /// test. Every review is a large change a tablet may approve unless
    /// `arguments` say otherwise. Skips on a phone, for `reason`.
    @MainActor
    func launchOnIPadLyingDown(
        _ reason: String,
        arguments: [String] = ["-StrideStubReviewWorkspace", "large"]
    ) throws -> XCUIApplication {
        try turnIPadOnItsSide(reason)
        return launchSignedIn(arguments: arguments)
    }

    /// Skips the test for `reason` unless it runs on an iPad, then lays the
    /// iPad on its side until the test ends.
    @MainActor
    func turnIPadOnItsSide(_ reason: String) throws {
        try XCTSkipUnless(XCUIApplication().isPad, reason)
        layOnItsSide()
    }

    /// Turns the device on its side, and back upright when the test ends:
    /// to `.portrait`, never to the orientation read before the turn. A
    /// test that calls this twice reads the turned device the second time,
    /// and on the iOS 27.2 iPad (A16) a simulator clone stayed on its side
    /// after `DiffUITests`, so `TargetUITests` ran lying down on it and
    /// seven of its audits failed (2026-12-04, W2819).
    @MainActor
    func layOnItsSide() {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    /// Stands the device upright now, for a test that turns it itself or
    /// needs it upright from that point on, and again when the test ends:
    /// to `.portrait` both times, never to the orientation read before,
    /// which would put back a turn an earlier test left (W2819 skill
    /// review).
    @MainActor
    func standUpright() {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .portrait
    }

    /// Opens the New task sheet from the button named `label`, and waits
    /// until its Cancel can be tapped: the sheet's title shows while it
    /// still slides in, and a key, a tap, a drag or an audit then meets a
    /// moving screen; in the whole suite on the iPad a Cancel tapped then
    /// was lost and the sheet stayed (W2818).
    @MainActor
    func openNewTask(_ app: XCUIApplication, label: String = "New task") {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), "no \(label) button")
        button.tap()
        XCTAssertTrue(app.staticTexts["sheet-title"].waitForExistence(timeout: 10), "the sheet did not open")
        let cancel = app.buttons["capture-cancel"].firstMatch
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 10), "the New task sheet did not settle")
    }

    /// Whether `element`'s label becomes `label` within `timeout` seconds,
    /// as a file screen's position does after paging.
    func waitFor(_ element: XCUIElement, label: String, timeout: TimeInterval = 10) -> Bool {
        let matches = NSPredicate(format: "label == %@", label)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: matches, object: element)], timeout: timeout) == .completed
    }

    /// Whether `element`'s label comes to contain `text` within `timeout`
    /// seconds, as a row's does once a choice is saved.
    func waitFor(_ element: XCUIElement, labelContaining text: String, timeout: TimeInterval = 10) -> Bool {
        let matches = NSPredicate(format: "label CONTAINS %@", text)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: matches, object: element)], timeout: timeout) == .completed
    }

    /// Whether `element`'s label comes to pass `matches` within `timeout`
    /// seconds, as a file's place does once F shows another file.
    func waitFor(_ element: XCUIElement, labelPasses matches: @escaping (String) -> Bool, timeout: TimeInterval = 10) -> Bool {
        let changed = NSPredicate { object, _ in
            guard let element = object as? XCUIElement else { return false }

            return matches(element.label)
        }
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: changed, object: element)], timeout: timeout) == .completed
    }

    /// Whether `element`'s value becomes `value` within `timeout` seconds,
    /// as a field's text does.
    func waitFor(_ element: XCUIElement, value: String, timeout: TimeInterval = 15) -> Bool {
        let matches = NSPredicate(format: "value == %@", value)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: matches, object: element)], timeout: timeout) == .completed
    }

    /// Opens the Review tab and the first review in its queue.
    @MainActor
    func openFirstReview(_ app: XCUIApplication) {
        let tab = app.tabControl("Review")
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Review tab")
        tab.tap()

        let row = app.buttons["review-open"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no review in the queue")
        row.tap()
    }

    /// Approves the review on screen, which the stub's Face ID answers, and
    /// waits for its Approved toast.
    @MainActor
    func approveShownReview(_ app: XCUIApplication) {
        let approve = app.buttons["review-approve"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 10), "no Approve button")
        approve.tap()
        XCTAssertTrue(app.anyElement("review-approved-toast").waitForExistence(timeout: 10), "no Approved toast")
    }

    /// Sends the app behind the Home Screen and brings it back to the front,
    /// which makes it ask for its lists again (`AppRouter.refresh()`). It
    /// waits for the Home Screen to come to the front before it activates
    /// the app, rather than for the app to leave, then waits for the app to
    /// come back to the front.
    @MainActor
    func sendToTheBackAndBack(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertTrue(home.wait(for: .runningForeground, timeout: 30), "the Home Screen did not come to the front")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "the app did not come back to the front")
    }

    /// Opens the shown review's flagged file on the file screen, which a
    /// compact window pushes over the review.
    @MainActor
    func openFlaggedFile(_ app: XCUIApplication) {
        let flagged = app.descendants(matching: .any)["review-file-flagged"].firstMatch
        XCTAssertTrue(flagged.waitForExistence(timeout: 10), "no flagged file")
        // The review's pinned bar would take a tap on a row under it.
        app.scroll(untilHittable: flagged, clearOf: app.descendants(matching: .any)["review-bottom-bar"].firstMatch)
        flagged.tap()

        XCTAssertTrue(app.descendants(matching: .any)["diff-code"].firstMatch.waitForExistence(timeout: 10), "the file did not open")
    }

    /// Opens the Agents tab signed in through the stub and waits for its rows.
    @MainActor
    func openAgents(locale: String = "en", textSize: String? = nil, arguments: [String] = []) -> XCUIApplication {
        let app = launchSignedIn(locale: locale, textSize: textSize, arguments: arguments)
        let tab = app.tabControl(locale == "de" ? "Agenten" : "Agents")
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Agents tab")
        tab.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["agent-row"].firstMatch.waitForExistence(timeout: 30),
            "the agents did not show"
        )
        return app
    }

    /// Opens the Agents tab and switches to Targets, waiting for its rows.
    @MainActor
    func openTargets(locale: String = "en", textSize: String? = nil, arguments: [String] = []) -> XCUIApplication {
        let app = openAgents(locale: locale, textSize: textSize, arguments: arguments)
        let targets = agentsSide(app, locale == "de" ? "Zielvorgaben" : "Targets")
        app.scroll(untilHittable: targets)
        targets.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["targets-rows"].waitForExistence(timeout: 10),
            "Targets did not show"
        )
        return app
    }

    /// The Agents tab's switch segment called `label`.
    @MainActor
    func agentsSide(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "agents-side", label)).firstMatch
    }

    /// The chip called `label` in the Goals side's filter bar.
    @MainActor
    func goalsFilter(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "goals-filter", label)).firstMatch
    }
}

extension XCUIApplication {
    /// The scroll view of the sheet in front, which holds its title.
    @MainActor
    var sheetScrollView: XCUIElement {
        scrollViews.containing(.staticText, identifier: "sheet-title").firstMatch
    }

    /// A question's button, by its whole label, such as a dialog's Sign out
    /// and not the sheet's Sign out of this device.
    @MainActor
    func dialogButton(_ label: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// Closes a question without answering it: the button labelled `cancel`
    /// on an alert and on an action sheet that has one; a dialog hung on a
    /// control is a popover with no Cancel, on an iPad and on an iOS 27
    /// phone too, which a tap outside it closes (W2814). The tap goes to
    /// the middle of the window's wider gap above or below the popover,
    /// worked out from the popover's frame, never to a
    /// `PopoverDismissRegion` element or a fixed point: over an iPad's form
    /// sheet three elements carry that identifier, the first one three
    /// screens wide and tall around the window, so its middle is the
    /// window's middle, which a popover from a button in the middle of the
    /// sheet covers, and its corner is off the screen; and a tap in the
    /// screen's top corner, in a phone's status bar, closes nothing. Each
    /// kept the question (W2819). It waits first until Cancel, or else a
    /// button in the popover, can be hit: a question shows while it still
    /// comes up, when a tap is lost (W2818).
    @MainActor
    func cancelDialog(labelled cancel: String = "Cancel") {
        let button = dialogButton(cancel)
        let popover = popovers.firstMatch
        let settled = NSPredicate { _, _ in
            button.exists ? button.isHittable : popover.exists && popover.buttons.firstMatch.isHittable
        }
        let waited = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: settled, object: nil)], timeout: 10)
        XCTAssertEqual(waited, .completed, "no Cancel button and no popover to close, or the question did not settle")
        if button.exists {
            button.tap()
            return
        }
        let window = windows.firstMatch.frame
        let above = popover.frame.minY - window.minY
        let below = window.maxY - popover.frame.maxY
        let y = above >= below ? window.minY + above / 2 : popover.frame.maxY + below / 2
        coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: window.midX, dy: y)).tap()
    }

    /// A tab by the start of its label, which may carry a badge: the tab bar
    /// item on a phone, and on an iPad the sidebar row, a button the shell
    /// marks `sidebar-tab`, unless the iPad shows the tab bar, as it does in
    /// a compact window (`-StrideStubNarrowLyingDown`, W2817). A phone
    /// showing the sidebar, as an unfolded iPhone Duo's inner display does
    /// or a phone turned on its side with `-StrideStubWideLyingDown`
    /// does, gets the sidebar row too (W2972). The iPhone Duo's outer
    /// display draws the tabs as a column of icon buttons down its right
    /// edge with no tab bar element around them (W2972), so
    /// where there is neither the tab is the button whose label starts with
    /// the tab's name and whose identifier is the tab's SF Symbol: the label
    /// alone also matches the Now filter's "Reviews" and the Boards column
    /// chips. It picks among them only once the shell shows one of them,
    /// waiting up to 30 seconds, since a call just after sign-in can come
    /// while the app still shows its blank checking screen. On an iPad whose
    /// sidebar's lazy list has not made the row yet, as at the largest
    /// German text, it drags the sidebar's column until the row can be hit
    /// (`scrollSidebar(toward:)`, W2974).
    @MainActor
    func tabControl(_ label: String) -> XCUIElement {
        let shell = NSPredicate(
            format: "elementType == %lu OR identifier == %@ OR identifier IN %@",
            XCUIElement.ElementType.tabBar.rawValue, "sidebar-tab", Self.tabSymbols
        )
        _ = descendants(matching: .any).matching(shell).firstMatch.waitForExistence(timeout: 30)
        let starts = NSPredicate(format: "label BEGINSWITH %@", label)
        let row = NSCompoundPredicate(andPredicateWithSubpredicates: [NSPredicate(format: "identifier == %@", "sidebar-tab"), starts])
        let sidebarRow = descendants(matching: .any).matching(row).firstMatch
        if sidebarRow.exists {
            return sidebarRow
        }
        if tabBars.firstMatch.exists {
            return tabBars.buttons.matching(starts).firstMatch
        }
        if isPad {
            scrollSidebar(toward: sidebarRow)
            return sidebarRow
        }
        let column = NSCompoundPredicate(andPredicateWithSubpredicates: [NSPredicate(format: "identifier IN %@", Self.tabSymbols), starts])
        return buttons.matching(column).firstMatch
    }

    /// Drags the iPad sidebar's own column slowly until `row` is made and
    /// can be hit; a drag down the middle would scroll the detail. At the
    /// accessibility sizes each row stacks its icon above its title (D491),
    /// so upright at the largest German text the sidebar's lazy list had not
    /// made the Agenten row yet (W2974), and at the largest text the
    /// Settings row, the last, comes only after a few drags (W2816). It
    /// drags first toward where the row must be: toward the side of the
    /// window's middle the row sits on when the list has made it, up the list
    /// when the list has made the Settings row, the last, without it, and
    /// down it otherwise; then back the other
    /// way, a bounded number of drags each. It stops once the window holds
    /// the whole row, not only once the row can be hit, so a caller can read
    /// the row's screenshot. The drags run down the column of a row that can
    /// be hit, so a row the list holds off the screen never puts them
    /// elsewhere; with none, there is no sidebar to drag.
    @MainActor
    func scrollSidebar(toward row: XCUIElement) {
        let rows = NSPredicate(format: "identifier IN %@", ["sidebar-tab", "sidebar-board", "sidebar-settings"])
        guard let anyRow = buttons.matching(rows).allElementsBoundByIndex.first(where: \.isHittable) else { return }

        // Taken once: the row it was read from can leave the list.
        let x = anyRow.frame.midX
        let window = windows.firstMatch.frame
        let origin = coordinate(withNormalizedOffset: .zero)
        let low = origin.withOffset(CGVector(dx: x, dy: frame.height * 0.75))
        let high = origin.withOffset(CGVector(dx: x, dy: frame.height * 0.3))
        let towardEnd = row.exists
            ? row.frame.midY > frame.midY
            : !buttons["sidebar-settings"].exists
        let first = towardEnd ? (low, high) : (high, low)
        let back = (first.1, first.0)
        for (from, to) in Array(repeating: first, count: 8) + Array(repeating: back, count: 8) {
            if row.exists && row.isHittable && window.contains(row.frame) { return }
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    /// The SF Symbols of the four tabs, which name their buttons where the
    /// tabs are not in a tab bar (`AppTab.systemImage`).
    static let tabSymbols = ["tray", "checkmark.seal", "rectangle.split.3x1", "cpu"]

    /// A pushed screen's back button. iOS 26 and later name it
    /// "BackButton", and it is looked for anywhere in the app: on the iPhone
    /// Duo's outer display it sits in the right-edge column above the tabs,
    /// outside the navigation bar (W2972). iOS 17 and 18 give it no
    /// identifier, only the label "Back" or the title of the screen below,
    /// `previous`, and there it is in the navigation bar; matched by name,
    /// since on an iPad the bar's first button can be the sidebar toggle
    /// (W2797).
    func backButton(previous: String = "Back") -> XCUIElement {
        if #available(iOS 26, *) {
            return buttons.matching(identifier: "BackButton").firstMatch
        }
        let named = NSPredicate(format: "identifier == %@ OR label == %@ OR label == %@", "BackButton", "Back", previous)
        return navigationBars.buttons.matching(named).firstMatch
    }

    /// Drags the screen up from three quarters of its height to `end` until
    /// `element` can be hit, sixteen drags at most. A press and a drag moves
    /// a set distance, where `swipeUp()` can fling past the element. The drag
    /// runs down the element's own column: on an iPad the Agents tab's list
    /// sits beside its detail, and a drag down the middle of the screen
    /// scrolls the detail. An element not made yet drags down the middle.
    /// `isHittable` is true for an element under a bar pinned over the
    /// list, so with `clearOf` the drags go on until the element ends above
    /// that bar: on the iPhone Duo's short outer display Promote's W2716
    /// sat under the Move bar, hittable, and its tap went to the bar (W2972).
    func scroll(untilHittable element: XCUIElement, to end: CGFloat = 0.25, clearOf cover: XCUIElement? = nil) {
        let origin = coordinate(withNormalizedOffset: .zero)
        for _ in 0..<16 where !element.isHittable || element.isCovered(by: cover) {
            let x = element.exists && element.frame.width > 0 ? element.frame.midX : frame.midX
            let start = origin.withOffset(CGVector(dx: x, dy: frame.height * 0.75))
            // lesson-ok: the helper's drag as before; only its column changed
            start.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x, dy: frame.height * end)))
        }
    }

    /// The part of `scrollView` the window shows that the audit judges in
    /// full: above a tab bar and the band over it that iOS 26's audit
    /// excuses (`tabBarEdgeReach`), and above the home indicator's strip on
    /// the iPhone Duo's outer display, which `isCutByScreenEdge` excuses. A
    /// button under a phone's tab bar is still hittable, so hittable is not
    /// enough before an audit (W2972, W2976). With `.navigationAndTab` the
    /// part also starts below a navigation bar over the scroll view's top,
    /// where `isUnderBarsContrast` excuses text; with `.none`, for a sheet
    /// that covers the screen's bars and whose audit excuses neither band,
    /// it leaves out no bar's band: a phone's sheet ends in the hidden tab
    /// bar's band, so its footnote could never be dragged above it (W2969).
    /// The Duo's home-indicator strip stays out either way.
    func auditedPart(of scrollView: XCUIElement, excusing bars: ExcusedBars = .tab) -> CGRect {
        let window = windows.firstMatch.frame
        var bottom = window.maxY
        if window.size == XCUIAccessibilityAuditIssue.duoOuterDisplay {
            bottom -= XCUIAccessibilityAuditIssue.homeIndicatorReach
        }
        let shown = scrollView.frame.intersection(window)
        var top = shown.minY
        let tabBar = tabBars.firstMatch
        if bars != .none, tabBar.exists {
            bottom = min(bottom, tabBar.frame.minY - XCUIAccessibilityAuditIssue.tabBarEdgeReach)
        }
        if bars == .navigationAndTab {
            for bar in navigationBars.allElementsBoundByIndex where bar.frame.intersects(shown) && bar.frame.midY < shown.midY {
                top = max(top, bar.frame.maxY)
            }
        }
        return CGRect(x: shown.minX, y: top, width: shown.width, height: max(0, min(shown.maxY, bottom) - top))
    }

    /// Drags `scrollView` until `element` lies wholly inside its audited
    /// part, and returns that part for the caller to assert on. Each drag is
    /// slow and held, so the content stops where it is let go; starts 40%
    /// across the part, inside the scroll view and away from the screen's
    /// edge and a split view's column edge, so it scrolls that scroll view
    /// alone (W2816); and moves by what is left of the element below the
    /// part plus 60 points, at most 60% of the part, since a drag of a few
    /// points never scrolls (W2817, W2972). An element above the part, such
    /// as a sheet's Send after a chip far down it, is dragged back down the
    /// same way, from 20% down the part (W2969). Wait for the element
    /// first: reading the frame of one not made fails the test. Pass
    /// `across` to start the drags elsewhere, such as a sheet's left margin
    /// beside a field that scrolls on its own. It brings up an element
    /// shorter than the part less 60 points; the caller asserts the
    /// returned part contains the element.
    @discardableResult
    func scroll(
        _ element: XCUIElement,
        intoAuditedPartOf scrollView: XCUIElement,
        excusing bars: ExcusedBars = .tab,
        across: CGFloat = 0.4,
        attempts: Int = 12
    ) -> CGRect {
        let part = auditedPart(of: scrollView, excusing: bars)
        let origin = coordinate(withNormalizedOffset: .zero)
        let x = part.minX + part.width * across
        for _ in 0..<attempts where !part.contains(element.frame) {
            let frame = element.frame
            let isAbove = !frame.isEmpty && frame.minY < part.minY
            let start = origin.withOffset(CGVector(dx: x, dy: part.minY + part.height * (isAbove ? 0.2 : 0.8)))
            let left = isAbove ? part.minY - frame.minY : frame.maxY - part.maxY
            let distance = min(max(left + 60, 60), part.height * 0.6)
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: 0, dy: isAbove ? distance : -distance)),
                withVelocity: .slow,
                thenHoldForDuration: 0.6
            )
        }
        return part
    }

    /// Drags `scrollView` down in short, slow steps until `first`, its
    /// topmost element, stops moving, so the scroll view is at its top, and
    /// says whether it got there within `attempts` drags. A screen that
    /// scrolled itself can leave its top under the status bar, where no
    /// audit excuse applies when no navigation bar shows, and the part
    /// `auditedPart` finds reaches under the status bar then, so
    /// `scroll(_:intoAuditedPartOf:)` cannot tell (the Boards promote
    /// notice, W3034). The drags start 40% across and down the scroll
    /// view's own audited part, inside its column beside an iPad's
    /// sidebar, and each moves 80 points, so the one that finds the top
    /// stretches the content too little to pull to refresh.
    @discardableResult
    func scroll(toTopOf scrollView: XCUIElement, showing first: XCUIElement, attempts: Int = 8) -> Bool {
        let part = auditedPart(of: scrollView)
        let start = coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: part.minX + part.width * 0.4, dy: part.minY + part.height * 0.4))
        var top = first.exists ? first.frame.minY : nil
        for _ in 0..<attempts {
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: 0, dy: 80)),
                withVelocity: .slow,
                thenHoldForDuration: 0.6
            )
            let now = first.exists ? first.frame.minY : nil
            if let now, now == top { return true }
            top = now
        }
        return false
    }

    /// The labels of every element `query` finds from where the screen is
    /// to its end. A lazy list makes only the rows that fit, so a short
    /// screen, such as the iPhone Duo's outer display, never holds them all
    /// at once (W2972). Drags up until a drag finds nothing new, sixteen
    /// drags at most, and leaves the screen there: a drag back down at the
    /// top would pull to refresh.
    func labels(scrollingThrough query: XCUIElementQuery) -> Set<String> {
        var labels = Set(query.allElementsBoundByIndex.map(\.label))
        let origin = coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: frame.midX, dy: frame.height * 0.7))
        let end = origin.withOffset(CGVector(dx: frame.midX, dy: frame.height * 0.3))
        for _ in 0..<16 {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.6)
            let more = labels.union(query.allElementsBoundByIndex.map(\.label))
            guard more.count > labels.count else { break }
            labels = more
        }
        return labels
    }

    /// Whether the app runs on an iPad, which shows the sidebar and the
    /// Agents tab's columns.
    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// The first element of any kind marked `identifier`.
    func anyElement(_ identifier: String) -> XCUIElement {
        descendants(matching: .any)[identifier].firstMatch
    }

    /// What VoiceOver reads first of each Agents row, its agent's name and
    /// its pill's word, in the list's order, and then which agents say
    /// `noLiveReporting`.
    func agentRows(saying noLiveReporting: String) -> (pills: [String], notLive: [String]) {
        let labels = descendants(matching: .any).matching(identifier: "agent-row").allElementsBoundByIndex.map(\.label)
        let parts = labels.map { $0.components(separatedBy: ", ") }

        return (
            parts.map { $0.prefix(2).joined(separator: ": ") },
            parts.filter { $0.contains(noLiveReporting) }.map { $0[0] }
        )
    }

    /// Brings back the iPad's sidebar where the layout hid it, as the
    /// Agents tab's three columns do upright, so a test can reach another
    /// tab. Does nothing on a phone or while a sidebar row can be hit.
    func revealSidebar() {
        guard isPad else { return }

        let row = descendants(matching: .any).matching(identifier: "sidebar-tab").firstMatch
        guard !row.isHittable else { return }

        let toggle = navigationBars.buttons.matching(
            NSPredicate(
                format: "identifier == %@ OR label CONTAINS[c] %@ OR label CONTAINS[c] %@ OR label CONTAINS %@",
                "ToggleSidebar", "sidebar", "Seitenleiste", "サイドバー"
            )
        ).firstMatch
        // Tapped only once it can be hit: on CI's iPad a tap on a toggle
        // still coming in went nowhere (see `ShellUITests`).
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 10), "no button brings the sidebar back")
        toggle.tap()
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 10), "the sidebar did not come back")
    }
}

extension XCUIElement {
    /// Whether this element reaches down onto `cover`, a bar pinned over
    /// the list; false when there is no such bar on the screen.
    func isCovered(by cover: XCUIElement?) -> Bool {
        guard let cover, cover.exists else { return false }
        return frame.maxY > cover.frame.minY
    }
}
