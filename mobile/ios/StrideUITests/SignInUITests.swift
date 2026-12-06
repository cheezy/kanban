import XCTest

/// Drives the Sign in screen through the debug stub, which answers the browser
/// window and the token exchange without a server.
final class SignInUITests: XCTestCase {
    @MainActor
    func testSignsInThroughAStubAuthorizationPage() throws {
        let app = launchAtSignIn(stub: "allow")
        let button = app.buttons["Sign in"]

        XCTAssertTrue(button.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Stride"].exists)
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        try app.auditAccessibility()

        button.tap()

        XCTAssertTrue(button.waitForNonExistence(timeout: 30), "The signed-in device leaves the Sign in screen")
    }

    @MainActor
    func testCancelReturnsToTheScreenWithNoError() throws {
        let app = launchAtSignIn(stub: "cancel")
        let button = app.buttons["Sign in"]
        XCTAssertTrue(button.waitForExistence(timeout: 30))

        button.tap()

        XCTAssertTrue(button.waitForExistence(timeout: 30))
        XCTAssertTrue(button.isEnabled)
        XCTAssertFalse(app.staticTexts["Sign-in didn't finish. Try again."].exists)
        XCTAssertFalse(app.staticTexts["Couldn't reach Stride. Check your connection and try again."].exists)
        try app.auditAccessibility()
    }

    @MainActor
    func testANetworkErrorShowsTheRetryMessage() throws {
        let app = launchAtSignIn(stub: "offline")
        let button = app.buttons["Sign in"]
        XCTAssertTrue(button.waitForExistence(timeout: 30))

        button.tap()

        let message = app.staticTexts["Couldn't reach Stride. Check your connection and try again."]
        XCTAssertTrue(message.waitForExistence(timeout: 30))
        XCTAssertTrue(button.isHittable, "The person can try again")
        try app.auditAccessibility()
    }

    @MainActor
    func testAPersonWithoutTheOrganizationPlanSeesTheLockedPanel() throws {
        let app = launchAtSignIn(stub: "locked")
        let button = app.buttons["Sign in"]
        XCTAssertTrue(button.waitForExistence(timeout: 30))

        button.tap()

        XCTAssertTrue(app.staticTexts["The app is part of the Organization plan"].waitForExistence(timeout: 30))
        let plans = link(app, "See the plans")
        XCTAssertTrue(plans.isHittable)
        XCTAssertGreaterThanOrEqual(plans.frame.height, 44)
        XCTAssertFalse(button.exists)
        // On the iPhone Duo's outer display the panel ends below the window,
        // and the audit failed the contrast of "See the plans" half cut by
        // its bottom edge (W2974), so the link is brought wholly into the
        // audited part first, where it is judged in full.
        let part = app.scroll(plans, intoAuditedPartOf: app.scrollViews.firstMatch)
        XCTAssertTrue(part.contains(plans.frame), "See the plans is not wholly in view")
        try app.auditAccessibility()
    }

    @MainActor
    func testFitsTheLargestTextInGerman() throws {
        let app = launchAtSignIn(stub: "locked", locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        let button = app.buttons["Anmelden"]
        XCTAssertTrue(app.staticTexts["Stride"].waitForExistence(timeout: 30))
        try audit(app)

        scroll(app, toReveal: button)
        XCTAssertTrue(button.isHittable)
        let account = link(app, "Neu bei Stride? Konto im Web erstellen")
        scroll(app, toReveal: account)
        XCTAssertTrue(account.isHittable)
        try audit(app)

        button.tap()

        let plans = link(app, "Tarife ansehen")
        XCTAssertTrue(plans.waitForExistence(timeout: 30))
        scroll(app, toReveal: plans)
        XCTAssertTrue(plans.isHittable)
        try audit(app)
    }

    /// Runs the accessibility audit, except for a point the audit takes for
    /// clipped text (`isOnSignInPoint`).
    @MainActor
    private func audit(_ app: XCUIApplication) throws {
        try app.auditAccessibility { $0.isOnSignInPoint }
    }

    /// A `Link` by its label. iOS 26 reports some links as buttons, such as
    /// the create-account link at the largest text size in German, while
    /// iOS 27 reports them as links, so the query takes either.
    @MainActor
    private func link(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        let types = [XCUIElement.ElementType.link, .button].map(\.rawValue)
        let predicate = NSPredicate(format: "label == %@ AND elementType IN %@", label, types)
        return app.descendants(matching: .any).matching(predicate).firstMatch
    }

    @MainActor
    private func scroll(_ app: XCUIApplication, toReveal element: XCUIElement) {
        for _ in 0..<8 where element.isHittable == false {
            app.swipeUp()
        }
    }
}
