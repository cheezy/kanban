import XCTest

/// Promoting Backlog cards to Ready on the Boards tab, which a stub sign-in
/// fills from the boards fixture: the Mobile board, whose Backlog the person
/// may change, and the promote answer that moved one task and found one
/// already in Ready.
final class PromoteUITests: XCTestCase {
    /// Picking two cards shows the bar, the switch turns on, Move moves them
    /// and the notice says what moved; the audit passes with the bar showing
    /// in both appearances, each on a fresh launch, and picking every card
    /// counts all five.
    @MainActor
    func testMovesTwoTasksToReady() throws {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
        for next in [appearance == .dark ? XCUIDevice.Appearance.light : .dark, appearance] {
            XCUIDevice.shared.appearance = next
            let app = openBoards()

            XCTAssertTrue(app.staticTexts["board-promote-heading"].exists, "no heading over the Backlog")
            XCTAssertFalse(app.buttons["board-promote-move"].exists, "Move shows with nothing picked")

            // Not counted here: the iPhone Duo's outer display holds four of
            // the five at once (W2972). BoardsUITests counts the cards while
            // scrolling, and picking every card below makes "Move 5".
            let picks = app.buttons.matching(identifier: "board-card-pick")
            XCTAssertEqual(picks.element(boundBy: 0).label, "Select D431")
            picks.element(boundBy: 0).tap()
            picks.element(boundBy: 1).tap()
            XCTAssertTrue(picks.element(boundBy: 0).isSelected, "the first card is not picked")

            let move = app.buttons["board-promote-move"]
            XCTAssertTrue(move.waitForExistence(timeout: 5), "no Move button")
            XCTAssertEqual(move.label, "Move 2 to Ready")
            XCTAssertTrue(move.isEnabled, "Move cannot be tapped")
            try app.auditAccessibility { self.ignoringKnownIssues($0) || $0.isOnLazyCard || $0.isOnSidebarSettingsPushedOut }
            guard next == appearance else {
                // Every card, the last ones scrolled to past the bar, and
                // clear of it: one under the bar is still hittable (W2972).
                let bar = app.descendants(matching: .any)["board-promote-bar"].firstMatch
                for identifier in ["W2715", "W2716", "W2720"] {
                    let pick = picks.matching(NSPredicate(format: "label == %@", "Select \(identifier)")).firstMatch
                    app.scroll(untilHittable: pick, clearOf: bar)
                    pick.tap()
                    XCTAssertTrue(pick.wait(for: \.isSelected, toEqual: true, timeout: 5), "\(identifier) is not picked")
                }
                XCTAssertTrue(move.wait(for: \.label, toEqual: "Move 5 to Ready", timeout: 5), "not every card is picked")
                continue
            }

            let review = app.switches["board-promote-review"]
            XCTAssertEqual(review.value as? String, "0")
            // The switch's own thumb, at the row's trailing end.
            review.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: review)
            XCTAssertEqual(XCTWaiter.wait(for: [on], timeout: 5), .completed, "the switch did not turn on")

            move.tap()
            let notice = app.staticTexts["board-promote-notice"]
            XCTAssertTrue(notice.waitForExistence(timeout: 10), "no notice after Move")
            XCTAssertEqual(notice.label, "Moved 1 task to Ready. 1 was already in Ready.")
            XCTAssertTrue(move.waitForNonExistence(timeout: 5), "the bar stayed after the move")
            XCTAssertFalse(picks.element(boundBy: 0).isSelected, "a moved card stayed picked")
        }
    }

    /// At the largest text in German the bar sits at the end of the cards,
    /// its buttons stacked, rather than pinned over them, and the audit
    /// passes.
    @MainActor
    func testTheBarSitsAfterTheCardsAtTheLargestText() throws {
        let app = openBoards(locale: "de", textSize: "UICTContentSizeCategoryAccessibilityXXXL")

        let pick = app.buttons.matching(identifier: "board-card-pick").firstMatch
        app.scroll(untilHittable: pick)
        pick.tap()
        XCTAssertTrue(pick.wait(for: \.isSelected, toEqual: true, timeout: 5), "the card is not picked")

        let move = app.buttons["board-promote-move"]
        XCTAssertTrue(move.waitForExistence(timeout: 5), "no Move button")
        XCTAssertEqual(move.label, "1 nach Bereit verschieben")
        // Inline, the bar is past the last card, so it is not on the screen
        // with the first.
        XCTAssertFalse(move.isHittable, "the bar is pinned over the cards")
        app.scroll(untilHittable: move)
        // The lazy list has let go of the top cards by now, so the last card
        // it still holds is the column's last.
        let cards = app.buttons.matching(identifier: "board-card")
        XCTAssertGreaterThan(cards.count, 0, "no card above the bar")
        let last = cards.element(boundBy: cards.count - 1)
        XCTAssertGreaterThan(move.frame.minY, last.frame.maxY, "the bar is not after the cards")
        let clear = app.buttons["board-promote-clear"]
        // Stacked, Clear above Move, not side by side.
        XCTAssertLessThanOrEqual(clear.frame.maxY, move.frame.minY, "the buttons are not stacked")
        try app.auditAccessibility {
            self.ignoringKnownIssues($0) || $0.isBoardColumnLabelClipped || $0.isLazyRowPastTopEdgeOnIPad
        }
    }

    /// A board the person may only read shows its Backlog with no checks, no
    /// heading and no bar.
    @MainActor
    func testAReadOnlyBoardHasNoChecks() throws {
        let app = openBoards()
        XCTAssertTrue(app.buttons["board-card-pick"].firstMatch.exists, "the Mobile board has no checks")

        app.buttons["board-picker"].firstMatch.tap()
        pickerRow(app, "Partner launch").tap()
        let picker = app.buttons["board-picker"].firstMatch
        XCTAssertTrue(picker.wait(for: \.label, toEqual: "Partner launch", timeout: 10), "Partner launch did not show")
        XCTAssertTrue(app.buttons["board-card"].firstMatch.waitForExistence(timeout: 10), "no cards on Partner launch")

        XCTAssertFalse(app.buttons["board-card-pick"].firstMatch.exists, "a read-only board's card has a check")
        XCTAssertFalse(app.staticTexts["board-promote-heading"].exists, "a read-only board has the promote heading")
        XCTAssertFalse(app.descendants(matching: .any)["board-promote-bar"].exists, "a read-only board has the bar")
    }

    /// As `BoardsUITests` ignores them: the short mono identifier, the
    /// iPad's sidebar rows, the chips' counts, the content under the bars,
    /// and the iPad's misjudged initials badge and label chip.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isUnderBarsContrast || issue.isOnSegmentCount || issue.isOnCardMonoText || issue.isOnSidebarRow
            || issue.isOnBoardsSmallTextOnIPad
    }
}
