import XCTest

extension XCTestCase {
    /// Launches the app with the stub sign-in, in the given language and
    /// text size, and taps Sign in, which the stub always allows. The screens
    /// after it answer from the shared fixtures. `arguments` go to the app
    /// too, such as `-StrideStubApproval nomatch`, and `environment` is its
    /// environment, such as a `TZ`.
    @MainActor
    func launchSignedIn(
        locale: String = "en",
        textSize: String? = nil,
        arguments: [String] = [],
        environment: [String: String] = [:]
    ) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment.merge(environment) { _, new in new }
        app.launchArguments = ["-StrideStubSignIn", "allow", "-AppleLanguages", "(\(locale))"]
        if let textSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize]
        }
        app.launchArguments += arguments
        app.launch()

        let signIn = app.buttons[locale == "de" ? "Anmelden" : "Sign in"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 30))
        signIn.tap()
        XCTAssertTrue(signIn.waitForNonExistence(timeout: 30))
        return app
    }

    /// Opens the Review tab and the first review in its queue.
    @MainActor
    func openFirstReview(_ app: XCUIApplication, locale: String = "en") {
        let tab = app.tabControl(locale == "de" ? "Überprüfung" : "Review")
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Review tab")
        tab.tap()

        let row = app.buttons["review-open"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no review in the queue")
        row.tap()
    }
}

extension XCUIApplication {
    /// A tab by the start of its label, which may carry a badge: the tab bar
    /// item on a phone, and on an iPad the sidebar row, a button the shell
    /// marks `sidebar-tab`.
    @MainActor
    func tabControl(_ label: String) -> XCUIElement {
        let starts = NSPredicate(format: "label BEGINSWITH %@", label)
        if UIDevice.current.userInterfaceIdiom == .pad {
            let row = NSCompoundPredicate(andPredicateWithSubpredicates: [NSPredicate(format: "identifier == %@", "sidebar-tab"), starts])
            return descendants(matching: .any).matching(row).firstMatch
        }
        return tabBars.buttons.matching(starts).firstMatch
    }

    /// Drags the screen up from three quarters of its height to `end` until
    /// `element` can be hit, sixteen drags at most. A press and a drag moves
    /// a set distance, where `swipeUp()` can fling past the element. The drag
    /// runs down the element's own column: on an iPad the Agents tab's list
    /// sits beside its detail, and a drag down the middle of the screen
    /// scrolls the detail. An element not made yet drags down the middle.
    func scroll(untilHittable element: XCUIElement, to end: CGFloat = 0.25) {
        let origin = coordinate(withNormalizedOffset: .zero)
        for _ in 0..<16 where !element.isHittable {
            let x = element.exists && element.frame.width > 0 ? element.frame.midX : frame.midX
            let start = origin.withOffset(CGVector(dx: x, dy: frame.height * 0.75))
            // lesson-ok: the helper's drag as before; only its column changed
            start.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x, dy: frame.height * end)))
        }
    }

    /// Whether the app runs on an iPad, which shows the sidebar and the
    /// Agents tab's columns.
    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// Brings back the iPad's sidebar where the layout hid it, as the
    /// Agents tab's three columns do upright, so a test can reach another
    /// tab. Does nothing on a phone or while a sidebar row can be hit.
    func revealSidebar() {
        guard isPad else { return }

        let row = descendants(matching: .any).matching(identifier: "sidebar-tab").firstMatch
        guard !row.isHittable else { return }

        let toggle = navigationBars.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label CONTAINS[c] %@ OR label CONTAINS[c] %@", "ToggleSidebar", "sidebar", "Seitenleiste")
        ).firstMatch
        // Tapped only once it can be hit: on CI's iPad a tap on a toggle
        // still coming in went nowhere (see `ShellUITests`).
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 10), "no button brings the sidebar back")
        toggle.tap()
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 10), "the sidebar did not come back")
    }
}
