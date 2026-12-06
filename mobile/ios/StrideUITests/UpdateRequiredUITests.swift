import XCTest

final class UpdateRequiredUITests: XCTestCase {
    @MainActor
    func testShowsUpdateRequiredWithALinkToTheAppStore() throws {
        let app = launch(locale: "en")

        XCTAssertTrue(app.staticTexts["Update required"].waitForExistence(timeout: 30))
        let link = app.links["Open the App Store"]
        XCTAssertTrue(link.isHittable)
        XCTAssertGreaterThanOrEqual(link.frame.height, 44)
        XCTAssertGreaterThanOrEqual(link.frame.width, 44)
        try app.auditAccessibility()

        link.tap()
        // A simulator has no App Store, so the link opens in Safari, whose
        // coming to the front proves the link left the app; XCUI reports
        // the app's own state late (W2814).
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        addTeardownBlock { @MainActor in safari.terminate() }
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30), "The link opens outside the app")
    }

    /// Update required, launched fresh in each appearance, passes the
    /// audit (W3029).
    @MainActor
    func testPassesTheAuditInBothAppearances() throws {
        try XCTSkipUnless(XCUIApplication.runsAudits, "it only audits, and this run leaves the audits off")
        try forEachAppearance {
            let app = launch(locale: "en")
            XCTAssertTrue(app.staticTexts["Update required"].waitForExistence(timeout: 30))
            try app.auditAccessibility()
        }
    }

    @MainActor
    func testFitsTheLargestTextInGerman() throws {
        let app = launch(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertTrue(app.staticTexts["Update erforderlich"].waitForExistence(timeout: 30))
        let link = app.links["Zum App Store"]
        for _ in 0..<5 where link.isHittable == false {
            app.swipeUp()
        }
        XCTAssertTrue(link.isHittable)
        try app.auditAccessibility()
    }

    @MainActor
    private func launch(locale: String, textSize: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-StrideUpdateRequired", "-AppleLanguages", "(\(locale))"]
        if let textSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize]
        }
        app.turnAnimationsOffUnlessAuditing()
        app.launch()

        return app
    }
}
