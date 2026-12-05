import XCTest

/// The file screen, opened from the flagged file of the review a stub sign-in
/// launches straight into (`launchIntoReview`, W3013), which answers from the
/// shared fixtures: every file shows the one diff they hold,
/// `lib/example/greeting.ex`.
/// `KeyboardShortcutUITests.testFShowsTheNextFileOnTheFileScreen` and
/// `FoldUITests.testAFileKeepsItsPageThroughAFold` open a file from a review
/// reached by taps.
final class DiffUITests: XCTestCase {
    @MainActor
    func testVoiceOverReadsAddedAndRemovedLines() throws {
        let app = openFile()

        let lines = app.descendants(matching: .any).matching(identifier: "diff-line")
        XCTAssertTrue(lines.firstMatch.waitForExistence(timeout: 10), "no diff lines")
        let labels = lines.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains("Added, line 2"), "no added line in \(labels)")
        XCTAssertTrue(labels.contains("Removed, line 2"), "no removed line in \(labels)")
        XCTAssertTrue(labels.contains("Line 1"), "no unchanged line in \(labels)")
        // The text follows as the value, so the marker is never read alone.
        XCTAssertFalse(app.staticTexts["−"].exists, "the removed line's marker is read on its own")
        XCTAssertFalse(app.staticTexts["+"].exists, "an added line's marker is read on its own")
        let added = lines.matching(NSPredicate(format: "label == %@", "Added, line 2")).firstMatch
        XCTAssertEqual(added.value as? String, "  # Greets one person")

        let note = app.descendants(matching: .any)["diff-note"].firstMatch
        XCTAssertTrue(note.exists, "no note in the diff")
        XCTAssertEqual(note.label, "Security reviewer: Interpolates input into a greeting without a length limit.")
        let line3 = lines.matching(NSPredicate(format: "label == %@", "Added, line 3")).firstMatch
        XCTAssertEqual(line3.frame.maxY, note.frame.minY, accuracy: 2, "the note is not under its line")
    }

    @MainActor
    func testShowsTheHeaderAndAuditsBothAppearances() throws {
        // A fresh launch for each appearance, so the audit never reads a
        // screen still changing colour (W2796).
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = openFile()

            XCTAssertEqual(app.staticTexts["diff-position"].label, "1 of 3")
            XCTAssertEqual(app.staticTexts["diff-language"].label, "Elixir")
            XCTAssertEqual(app.descendants(matching: .any)["diff-counts"].firstMatch.label, "3 lines added and 1 line removed")
            XCTAssertTrue(app.descendants(matching: .any)["diff-flagged"].firstMatch.exists, "the file is not flagged")
            XCTAssertEqual(app.descendants(matching: .any)["diff-file-note"].firstMatch.label, "Reviewer: The file has no tests yet.")
            try app.auditAccessibility(ignoringKnownIssues)
        }
    }

    @MainActor
    func testNextFileAndASwipePageThroughTheFiles() throws {
        let app = openFile()
        let position = app.staticTexts["diff-position"]

        app.buttons["diff-next"].tap()
        XCTAssertTrue(waitFor(position, label: "2 of 3"), "Next file did not show the second file")

        // The image has no diff, so the next file wraps to the flagged one.
        app.descendants(matching: .any)["diff-code"].firstMatch.swipeLeft()
        XCTAssertTrue(waitFor(position, label: "1 of 3"), "a swipe did not wrap to the first flagged file")

        app.descendants(matching: .any)["diff-code"].firstMatch.swipeRight()
        XCTAssertTrue(waitFor(position, label: "2 of 3"), "a swipe back did not show the previous file")

        app.buttons["diff-back"].tap()
        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 10), "Back to verdicts did not return")
    }

    /// Previous file and Next file page both ways with no swipe, so no file
    /// is reached by a swipe alone (W2819). The large review has fourteen
    /// files, the third with no diff to open, so Previous file from the first
    /// wraps to the last, where Next file would show the second.
    @MainActor
    func testPreviousAndNextFileButtonsPageWithoutASwipe() throws {
        let app = openFile(arguments: ["-StrideStubLargeReview"])
        let position = app.staticTexts["diff-position"]
        XCTAssertEqual(position.label, "1 of 14")

        let previous = app.buttons["diff-previous"]
        XCTAssertTrue(previous.waitForExistence(timeout: 10), "no Previous file button")
        XCTAssertEqual(previous.label, "Previous file")
        XCTAssertTrue(previous.isEnabled, "Previous file is off with other files to show")
        XCTAssertGreaterThanOrEqual(previous.frame.width, 44, "Previous file is narrower than a tap target")
        XCTAssertGreaterThanOrEqual(previous.frame.height, 44, "Previous file is shorter than a tap target")

        previous.tap()
        XCTAssertTrue(waitFor(position, label: "14 of 14"), "Previous file did not wrap to the last file")

        previous.tap()
        XCTAssertTrue(waitFor(position, label: "13 of 14"), "Previous file did not show the file before")

        app.buttons["diff-next"].tap()
        XCTAssertTrue(waitFor(position, label: "14 of 14"), "Next file did not show the file after")

        app.buttons["diff-next"].tap()
        XCTAssertTrue(waitFor(position, label: "1 of 14"), "Next file did not wrap to the first file")
    }

    /// A fast flick that starts on the code scrolls the screen. A slow drag
    /// scrolled even while the sideways swipe held up every fast flick, and so
    /// did a drag at XCUI's `.fast`; the flick here runs at 5000 points a
    /// second, which the old swipe stopped dead (W2797).
    @MainActor
    func testAFastFlickOnTheCodeScrolls() throws {
        let app = openFile(textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        let code = app.descendants(matching: .any)["diff-code"].firstMatch
        let position = app.staticTexts["diff-position"]
        let window = app.windows.firstMatch.frame
        // Lying down, as an iPad opens the file screen, the largest text's
        // header fills the 820-point window, so slow drags inside the
        // screen's scroll view first bring the code up to the window's
        // middle, each as long as what is left and 44 points more, since a
        // drag of a few points never scrolls, capped at 60% of the scroll
        // view (W2817).
        let scrollView = app.scrollViews.containing(.any, identifier: "diff-code").firstMatch
        XCTAssertTrue(scrollView.exists, "no scroll view holds the code")
        for _ in 0..<8 where code.frame.minY > window.midY {
            let left = min(code.frame.minY - window.midY + 44, scrollView.frame.height * 0.6)
            let from = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            let to = from.withOffset(CGVector(dx: 0, dy: -left))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.6)
        }
        XCTAssertLessThanOrEqual(code.frame.minY, window.midY, "the code was not brought up to the window's middle")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        // In the window's frame, not `start.screenPoint`, which stays in the
        // upright screen's coordinates while an iPad lies on its side, as it
        // does to open the file screen (W2817).
        let startPoint = CGPoint(x: window.minX + window.width * 0.5, y: window.minY + window.height * 0.75)
        XCTAssertTrue(code.frame.contains(startPoint), "the flick does not start on the code")
        let before = position.frame.minY

        start.press(forDuration: 0, thenDragTo: end, withVelocity: XCUIGestureVelocity(5000), thenHoldForDuration: 0)

        XCTAssertLessThan(position.frame.minY, before - window.height * 0.3, "a fast flick on the code did not scroll")
    }

    /// At the largest text, in German, where labels run longest, the buttons
    /// follow the diff instead of being pinned over it, each on its own line
    /// with Previous file in words, and every line wraps.
    @MainActor
    func testFitsTheLargestTextInGerman() throws {
        let app = openFile(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        try app.auditAccessibility(ignoringKnownIssues)
        let back = app.buttons["diff-back"]
        XCTAssertTrue(back.exists, "no Back to verdicts button")
        let code = app.descendants(matching: .any)["diff-code"].firstMatch
        app.scroll(untilHittable: back, to: 0.1)
        XCTAssertTrue(back.isHittable, "the buttons after the diff were not reached")
        XCTAssertLessThanOrEqual(code.frame.maxY, back.frame.minY, "the buttons are not after the diff")

        let previous = app.buttons["diff-previous"]
        let next = app.buttons["diff-next"]
        XCTAssertEqual(previous.label, "Vorherige Datei")
        XCTAssertEqual(next.label, "Nächste Datei")
        XCTAssertLessThanOrEqual(back.frame.maxY, previous.frame.minY, "Previous file is not on its own line under Back to verdicts")
        XCTAssertLessThanOrEqual(previous.frame.maxY, next.frame.minY, "Next file is not on its own line under Previous file")
        let scrollView = app.scrollViews.containing(.any, identifier: "diff-code").firstMatch
        let part = app.scroll(next, intoAuditedPartOf: scrollView)
        XCTAssertTrue(part.contains(next.frame), "the last button was not brought into the audited part")
        try app.auditAccessibility(skipping: .dynamicType, ignoringKnownIssues)
    }

    /// At the default text, in German, the pinned bar keeps its three buttons
    /// side by side inside the window, Previous file a tap target wide and
    /// Next file on one line: its height is the arrow-only button's, which a
    /// second line would pass.
    @MainActor
    func testThePinnedBarFitsGermanAtTheDefaultText() throws {
        let app = openFile(locale: "de")
        assertPinnedBarSideBySide(in: app)
        let previous = app.buttons["diff-previous"]
        let next = app.buttons["diff-next"]
        XCTAssertLessThanOrEqual(next.frame.height, previous.frame.height + 2, "Next file wraps onto a second line")
        try app.auditAccessibility(ignoringKnownIssues)
    }

    /// At the largest text below the accessibility sizes, the last at which
    /// the bar stays pinned, its three German buttons are still side by side
    /// inside the window; the worded ones may take a second line there.
    /// The file's place is measured at the default text first and must
    /// draw taller here, which proves the launch took the size: a size name
    /// UIKit does not know launches at the default text, and the first
    /// draft of this test passed one (W2819 skill review).
    @MainActor
    func testThePinnedBarFitsGermanAtTheLargestPinnedText() throws {
        let placeAtDefault = openFile(locale: "de").staticTexts["diff-position"]
        XCTAssertTrue(placeAtDefault.waitForExistence(timeout: 10), "no file place at the default text")
        let defaultHeight = placeAtDefault.frame.height

        let app = openFile(locale: "de", textSize: "UICTContentSizeCategoryXXXL")
        assertPinnedBarSideBySide(in: app)
        let place = app.staticTexts["diff-position"]
        XCTAssertTrue(place.waitForExistence(timeout: 10), "no file place at the larger text")
        XCTAssertGreaterThan(
            place.frame.height, defaultHeight,
            "the file's place is \(place.frame.height) points tall, no taller than at the default text: the text size did not take"
        )
        try app.auditAccessibility(ignoringKnownIssues)
    }

    /// The pinned bar's three buttons read in German, sit side by side
    /// inside the window without running under each other, and Previous
    /// file, drawn as an arrow alone, is a tap target wide and tall.
    @MainActor
    private func assertPinnedBarSideBySide(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch.frame
        let back = app.buttons["diff-back"]
        let previous = app.buttons["diff-previous"]
        let next = app.buttons["diff-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "no Next file button", file: file, line: line)
        XCTAssertEqual(back.label, "Zurück zu den Urteilen", file: file, line: line)
        XCTAssertEqual(previous.label, "Vorherige Datei", file: file, line: line)
        XCTAssertEqual(next.label, "Nächste Datei", file: file, line: line)
        // Side by side only from 375 points (`DiffBarLayout.sideBySideWidth`);
        // the message keeps the measured width, which shows how near a
        // narrow display is to stacking the bar.
        let bar = app.anyElement("diff-bottom-bar")
        XCTAssertGreaterThanOrEqual(
            bar.frame.width, 375, "the pinned bar is \(Int(bar.frame.width)) points wide, narrower than a bar side by side",
            file: file, line: line
        )

        XCTAssertEqual(
            back.frame.midY, previous.frame.midY, accuracy: 2, "Back to verdicts and Previous file are not side by side",
            file: file, line: line
        )
        XCTAssertEqual(
            previous.frame.midY, next.frame.midY, accuracy: 2, "Previous file and Next file are not side by side",
            file: file, line: line
        )
        XCTAssertGreaterThanOrEqual(back.frame.minX, window.minX, "Back to verdicts starts outside the window", file: file, line: line)
        XCTAssertLessThanOrEqual(back.frame.maxX, previous.frame.minX, "Back to verdicts runs under Previous file", file: file, line: line)
        XCTAssertLessThanOrEqual(previous.frame.maxX, next.frame.minX, "Previous file runs under Next file", file: file, line: line)
        XCTAssertLessThanOrEqual(next.frame.maxX, window.maxX, "Next file ends outside the window", file: file, line: line)
        XCTAssertGreaterThanOrEqual(previous.frame.width, 44, "Previous file is narrower than a tap target", file: file, line: line)
        XCTAssertGreaterThanOrEqual(previous.frame.height, 44, "Previous file is shorter than a tap target", file: file, line: line)
    }

    /// The content under the bars, which iOS fades on purpose, and an
    /// iPad sidebar row, as the other screens' tests ignore them, the
    /// title, which is the file's name, and the flagged pill, a diff line
    /// and the header's counts on an iPad and the bar's buttons on iOS 26,
    /// whose contrast the audit misjudges.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnSidebarRow || issue.isFileNameTitle || issue.isOnFlaggedPill
            || issue.isOnDiffLineOnIPad || issue.isOnDiffCountsOnIPad || issue.isOnReviewContrastMisjudgedOnIOS26
    }

    /// Opens the flagged file on its own screen. An iPad shows a review's
    /// files beside its spec in a regular window (`ReviewWorkspaceUITests`,
    /// W2817) and this screen only in a compact one, so on an iPad the test
    /// lays it on its side with `-StrideStubNarrowLyingDown`, which lays the
    /// shell out compact there, and turns it back after.
    @MainActor
    private func openFile(locale: String = "en", textSize: String? = nil, arguments: [String] = []) -> XCUIApplication {
        let isPad = XCUIApplication().isPad
        if isPad {
            layOnItsSide()
        }
        let app = launchIntoReview(locale: locale, textSize: textSize, arguments: arguments + (isPad ? ["-StrideStubNarrowLyingDown"] : []))
        openFlaggedFile(app)
        return app
    }
}
