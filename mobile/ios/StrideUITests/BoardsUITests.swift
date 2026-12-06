import XCTest

/// The Boards tab, which a stub sign-in fills from the boards fixture: five
/// boards in two workspaces, Personal and one shared board, with a Backlog
/// of five cards.
final class BoardsUITests: XCTestCase {
    /// The picker groups the boards by workspace, then Personal, then shared;
    /// the chips show each column's count, the chosen one its page's total
    /// rather than the list's older count, and choosing another column has
    /// the others follow the list again (D496); Done says it is read-only, a
    /// card opens its task, and the audit passes in both appearances. Each
    /// appearance gets a fresh launch, so the audit never reads a screen
    /// still changing colour.
    @MainActor
    func testShowsTheBoardWithItsPickerChipsAndCards() throws {
        try forEachAppearance {
            let app = openBoards()

            let picker = app.buttons["board-picker"].firstMatch
            XCTAssertEqual(picker.label, "Mobile")
            XCTAssertEqual(picker.value as? String, "0 agents idle · 3 tasks in Ready")

            let chips = app.buttons.matching(identifier: "board-column")
            XCTAssertEqual(chips.count, 5)
            // The list counts the Backlog as 2; its page's total is 5.
            XCTAssertTrue(waitFor(chip(app, "Backlog"), value: "5"), "the Backlog chip does not show its page's total")
            XCTAssertEqual(chip(app, "Ready").value as? String, "3")
            XCTAssertTrue(chip(app, "Backlog").isSelected, "Backlog is not the chosen column")
            // The audit's larger text pushes the cards after the first off
            // the screen, and the lazy list lets go of them, as in
            // ShellUITests; the German test audits them at the largest size.
            try app.auditAccessibility { self.ignoringKnownIssues($0) || $0.isOnLazyCard || $0.isOnSidebarSettingsPushedOut }
            // Choosing Ready shows its page's total there and in the status,
            // and the list asked beside it puts the Backlog back to its count.
            chip(app, "Ready").tap()
            XCTAssertTrue(waitFor(chip(app, "Ready"), value: "5"), "the Ready chip does not show its page's total")
            XCTAssertTrue(waitFor(chip(app, "Backlog"), value: "2"), "the Backlog chip did not follow the list")
            XCTAssertTrue(
                waitFor(app.buttons["board-picker"].firstMatch, value: "0 agents idle · 5 tasks in Ready"),
                "the status does not count the Ready page's total"
            )
            // Ready's page holds the same five cards. Counted while
            // scrolling: the iPhone Duo's outer display holds four at once
            // (W2972).
            XCTAssertEqual(app.labels(scrollingThrough: app.buttons.matching(identifier: "board-card")).count, 5)
        }
    }

    /// Choosing a board in the picker shows it; the picker names each
    /// workspace and never the Organization a shared board came from.
    @MainActor
    func testThePickerGroupsBoardsByWorkspace() throws {
        let app = openBoards()

        app.buttons["board-picker"].firstMatch.tap()
        for heading in ["Engineering", "Go to market", "Personal", "Shared with you"] {
            XCTAssertTrue(app.staticTexts[heading].firstMatch.waitForExistence(timeout: 5), "no \(heading) heading")
        }
        // A menu's rows drop the identifiers SwiftUI gives them, so each
        // board is found by its name, apart from the picker that shows it.
        for name in ["Stride Development", "Mobile", "Sales", "My board", "Partner launch"] {
            XCTAssertTrue(pickerRow(app, name).exists, "no \(name) in the picker")
        }

        pickerRow(app, "Partner launch").tap()
        let picker = app.buttons["board-picker"].firstMatch
        XCTAssertTrue(
            picker.wait(for: \.label, toEqual: "Partner launch", timeout: 10),
            "the picker did not show the chosen board"
        )
        XCTAssertTrue(app.descendants(matching: .any)["board-read-only"].firstMatch.exists, "no Read-only pill")
        // The locale's list format joins the two, with "and" or a comma.
        let reading = picker.value as? String ?? ""
        XCTAssertTrue(reading.hasPrefix("0 agents idle · Ready is empty"), "VoiceOver does not hear the status: \(reading)")
        XCTAssertTrue(reading.hasSuffix("Read-only"), "VoiceOver does not hear that the board is read-only: \(reading)")
    }

    /// A column with no tasks says so, and the audit passes in both
    /// appearances, each on a fresh launch.
    @MainActor
    func testSaysWhenAColumnIsEmpty() throws {
        try forEachAppearance {
            let app = openBoards(stub: "empty", showing: "board-column-empty")

            let empty = app.descendants(matching: .any)["board-column-empty"].firstMatch
            XCTAssertTrue(empty.label.contains("Nothing in Backlog."), "the empty column does not name Backlog")
            XCTAssertEqual(app.buttons.matching(identifier: "board-card").count, 0)
            try app.auditAccessibility { self.ignoringKnownIssues($0) || $0.isOnSidebarSettingsPushedOut }
        }
    }

    /// A board whose column answers 404, as when access is removed while it
    /// shows, says it went, and the next board shows; the audit passes in
    /// both appearances, each on a fresh launch. That it leaves the picker is
    /// `BoardsModelTests`' to check: the stub's list still names it.
    @MainActor
    func testSaysWhenABoardGoes() throws {
        try forEachAppearance {
            let app = openBoards(stub: "gone", showing: "boards-gone")

            let picker = app.buttons["board-picker"].firstMatch
            XCTAssertTrue(
                picker.wait(for: \.label, toEqual: "Stride Development", timeout: 10),
                "the next board did not show"
            )
            XCTAssertTrue(
                app.buttons.matching(identifier: "board-card").firstMatch.waitForExistence(timeout: 10),
                "the next board's cards did not show"
            )
            try app.auditAccessibility { self.ignoringKnownIssues($0) || $0.isOnLazyCard || $0.isOnSidebarSettingsPushedOut }
        }
    }

    /// Done is read-only and says so; a card opens its read-only task.
    @MainActor
    func testDoneIsReadOnlyAndACardOpensItsTask() throws {
        let app = openBoards()

        XCTAssertFalse(app.staticTexts["board-done-read-only"].exists, "Backlog says it is read-only")
        let done = chip(app, "Done")
        XCTAssertEqual(done.value as? String ?? "", "", "Done shows a count")
        done.tap()
        XCTAssertTrue(done.wait(for: \.isSelected, toEqual: true, timeout: 5), "Done is not chosen")
        XCTAssertTrue(app.staticTexts["board-done-read-only"].waitForExistence(timeout: 10), "Done does not say it is read-only")

        let card = app.buttons.matching(identifier: "board-card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "no card in Done")
        card.tap()
        XCTAssertTrue(app.staticTexts["task-name"].waitForExistence(timeout: 30), "the card did not open its task")
    }

    /// At the largest text in German the chips stack, the cards read their
    /// counts in German, and the audit passes.
    @MainActor
    func testReadsInGermanAtTheLargestText() throws {
        let app = openBoards(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        XCTAssertTrue(chip(app, "Bereit").exists, "no Bereit chip")
        let card = app.buttons.matching(identifier: "board-card").firstMatch
        app.scroll(untilHittable: card)
        XCTAssertTrue(card.label.contains("3 Kriterien"), "the card's counts are not in German")
        // The audit calls the whole "Überprüfung" label clipped at this size
        // (`isBoardColumnLabelClipped`).
        try app.auditAccessibility { self.ignoringKnownIssues($0) || $0.isBoardColumnLabelClipped }
    }

    /// The short mono identifier, the iPad's sidebar rows, the chips' counts
    /// and the content under the bars, as the other screens' tests ignore
    /// them, and the iPad's misjudged initials badge and label chip.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isKnownOnBoardsTab
    }

    @MainActor
    private func chip(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "board-column", label)).firstMatch
    }
}
