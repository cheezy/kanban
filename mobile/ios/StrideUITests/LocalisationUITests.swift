import XCTest

/// Japanese at the largest text, beside the German the other suites check
/// (W2819): German runs longest, and Japanese breaks its lines anywhere and
/// has no words to hyphenate, so each can clip where the other fits.
final class LocalisationUITests: XCTestCase {
    /// Each tab reads in Japanese at the largest text and passes the audit,
    /// with its Dynamic Type and clipped-text checks.
    @MainActor
    func testTabsFitTheLargestTextInJapanese() throws {
        let app = launchSignedIn(locale: "ja", textSize: Self.largestText)

        for tab in ["いま", "レビュー", "ボード", "エージェント"] {
            app.revealSidebar()
            let control = app.tabControl(tab)
            XCTAssertTrue(control.waitForExistence(timeout: 30), "no \(tab) tab")
            control.tap()
            XCTAssertTrue(waitFor(app.staticTexts["tab-title"], label: tab), "the \(tab) tab did not show")
            // Without the clipped-label excuses `ShellUITests`' German test
            // has for a Now filter and a Boards column chip: their evidence
            // is the German words, and a clipped Japanese label is what this
            // test looks for.
            try app.auditAccessibility { $0.isKnownOnTabs }
        }
    }

    /// Settings read in Japanese at the largest text, and the audit passes
    /// at the top and, a third of the sheet at a time, down to the foot.
    @MainActor
    func testSettingsFitTheLargestTextInJapanese() throws {
        let app = launchIntoSettings(locale: "ja", textSize: Self.largestText)

        XCTAssertEqual(app.staticTexts["sheet-title"].label, "設定")
        XCTAssertTrue(app.staticTexts["通知する内容"].exists, "no Notify me heading in Japanese")
        try app.auditAccessibility { $0.isKnownOnSheet }

        try app.auditScrolling(downTo: app.staticTexts["settings-foot"], inScrollViewTitled: "sheet-title") {
            $0.isKnownOnSheet
        }
        XCTAssertEqual(app.buttons["settings-sign-out"].label, "このデバイスからサインアウト")
    }
}
