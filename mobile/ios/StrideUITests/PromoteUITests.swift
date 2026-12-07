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
        // The first appearance picks every card; the second, the current
        // one, moves two.
        var isFirstAppearance = true
        try forEachAppearance {
            defer { isFirstAppearance = false }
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
            if isFirstAppearance {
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
            } else {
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
        // Scrolled to its very end, this list's contrast audit ran out of
        // time (-56) on both tries in two iPad (A16, iOS 27.2) runs, as on
        // other long largest-text screens (W2807), so the audit runs with
        // the last card at the bottom of the audited part and the bar,
        // checked above by its label and frames, just below it (W3034).
        let list = app.scrollViews.containing(.any, identifier: "board-cards").firstMatch
        let lastCard = cards.matching(NSPredicate(format: "label == %@", last.label)).firstMatch
        let part = app.auditedPart(of: list)
        let start = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: lastCard.frame.midX, dy: part.minY + part.height * 0.2))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 0, dy: max(part.maxY - lastCard.frame.maxY - 20, 60))),
            withVelocity: .slow,
            thenHoldForDuration: 0.6
        )
        XCTAssertTrue(part.contains(lastCard.frame), "the last card is not in view for the audit")
        try app.auditAccessibility {
            self.ignoringKnownIssues($0) || $0.isBoardColumnLabelClipped || $0.isLazyRowPastTopEdgeOnIPad
        }
    }

    /// Picking the goal card picks every Backlog task under it: their checks
    /// show picked and cannot be unpicked alone, the bar counts the goal
    /// once, and the audit passes in both appearances, each on a fresh
    /// launch. Move then sends the goal, the notice counts its two tasks,
    /// and the goal card and its tasks leave the Backlog (W3034).
    @MainActor
    func testPickingAGoalMovesItsTasksToReady() throws {
        // The first appearance only picks; the second, the current one,
        // moves.
        var isFirstAppearance = true
        try forEachAppearance {
            defer { isFirstAppearance = false }
            let app = openBoards(stub: "goal", showing: "board-goal-pick")
            XCTAssertTrue(waitFor(chip(app, "Backlog"), value: "5"), "the Backlog chip does not count five")

            let goalPick = app.buttons["board-goal-pick"].firstMatch
            XCTAssertEqual(goalPick.label, "Select G88")
            XCTAssertFalse(goalPick.isSelected, "the goal starts picked")
            goalPick.tap()
            XCTAssertTrue(goalPick.wait(for: \.isSelected, toEqual: true, timeout: 5), "the goal is not picked")

            let picks = app.buttons.matching(identifier: "board-card-pick")
            let task = picks.matching(NSPredicate(format: "label == %@", "Select W2714")).firstMatch
            XCTAssertTrue(task.waitForExistence(timeout: 5), "no check on W2714")
            XCTAssertTrue(task.isSelected, "W2714 is not picked with its goal")
            XCTAssertFalse(task.isEnabled, "W2714 can be unpicked alone")
            let loose = picks.matching(NSPredicate(format: "label == %@", "Select D431")).firstMatch
            XCTAssertTrue(loose.waitForExistence(timeout: 5), "no check on D431")
            XCTAssertFalse(loose.isSelected, "a card with no goal was picked with the goal")
            XCTAssertTrue(loose.isEnabled, "a card with no goal cannot be picked")

            let move = app.buttons["board-promote-move"]
            XCTAssertTrue(move.waitForExistence(timeout: 5), "no Move button")
            XCTAssertEqual(move.label, "Move 1 to Ready")
            try app.auditAccessibility { self.ignoringKnownIssues($0) || $0.isOnLazyCard || $0.isOnSidebarSettingsPushedOut }

            if isFirstAppearance {
                // Picking the goal again lets its tasks go too.
                goalPick.tap()
                XCTAssertTrue(goalPick.wait(for: \.isSelected, toEqual: false, timeout: 5), "the goal stayed picked")
                XCTAssertTrue(task.wait(for: \.isSelected, toEqual: false, timeout: 5), "W2714 stayed picked")
                XCTAssertTrue(task.isEnabled, "W2714 cannot be picked once its goal is not")
                XCTAssertTrue(move.waitForNonExistence(timeout: 5), "the bar stayed with nothing picked")
            } else {
                move.tap()
                let notice = app.staticTexts["board-promote-notice"]
                XCTAssertTrue(notice.waitForExistence(timeout: 10), "no notice after Move")
                XCTAssertEqual(notice.label, "Moved 2 tasks to Ready.")
                XCTAssertTrue(waitFor(chip(app, "Backlog"), value: "3"), "the Backlog chip still counts the goal's tasks")
                XCTAssertTrue(goalPick.waitForNonExistence(timeout: 5), "the goal card stayed in the Backlog")
                XCTAssertFalse(card(app, "W2714").exists, "W2714 stayed in the Backlog")
                XCTAssertTrue(move.waitForNonExistence(timeout: 5), "the bar stayed after the move")
            }
        }
    }

    /// Goals that come to more than 100 tasks move nothing: the notice says
    /// so, and the goal stays picked for the person to put back.
    @MainActor
    func testAGoalTooLargeMovesNothingAndSaysSo() throws {
        try forEachAppearance {
            let app = openBoards(stub: "goal-too-large", showing: "board-goal-pick")
            let goalPick = app.buttons["board-goal-pick"].firstMatch
            goalPick.tap()
            XCTAssertTrue(goalPick.wait(for: \.isSelected, toEqual: true, timeout: 5), "the goal is not picked")
            let move = app.buttons["board-promote-move"]
            XCTAssertTrue(move.waitForExistence(timeout: 5), "no Move button")
            move.tap()

            let notice = app.staticTexts["board-promote-notice"]
            XCTAssertTrue(notice.waitForExistence(timeout: 10), "no notice after Move")
            XCTAssertEqual(
                notice.label,
                "The selected goals and tasks come to more than 100 tasks, so nothing moved."
            )
            XCTAssertTrue(goalPick.isSelected, "the goal was let go after a refusal")
            XCTAssertTrue(waitFor(chip(app, "Backlog"), value: "5"), "the Backlog lost a card though nothing moved")
            // The notice scrolls itself to the top of the screen, which takes
            // the column chips under the status bar; with the navigation bar
            // hidden nothing excuses them there, and the audit failed a chip
            // in dark on the iPhone 18 Pro. Back at the top of the list they
            // are audited in view, with the notice under them.
            let list = app.scrollViews.containing(.any, identifier: "board-cards").firstMatch
            let title = app.staticTexts["tab-title"]
            XCTAssertTrue(app.scroll(toTopOf: list, showing: title), "the list did not come back to its top")
            let backlog = chip(app, "Backlog")
            XCTAssertTrue(app.auditedPart(of: list).contains(backlog.frame), "the Backlog chip is not in view")
            XCTAssertGreaterThan(backlog.frame.minY, title.frame.maxY, "the chips are not under the title")
            XCTAssertTrue(notice.exists, "the notice went when the list scrolled back")
            try app.auditAccessibility {
                self.ignoringKnownIssues($0) || $0.isOnLazyCard || $0.isOnSidebarSettingsPushedOut
            }
        }
    }

    /// The goal card in a column other than Backlog has no check, as its
    /// tasks there have none.
    @MainActor
    func testAGoalCardOutsideBacklogHasNoCheck() throws {
        let app = openBoards(showing: "board-goal-pick")
        chip(app, "Ready").tap()
        XCTAssertTrue(chip(app, "Ready").wait(for: \.isSelected, toEqual: true, timeout: 10), "Ready did not show")
        let goal = app.descendants(matching: .any)["board-goal-card"].firstMatch
        XCTAssertTrue(goal.waitForExistence(timeout: 10), "no goal card in Ready")
        XCTAssertFalse(app.buttons["board-goal-pick"].firstMatch.exists, "the goal card in Ready has a check")
        XCTAssertFalse(app.buttons["board-card-pick"].firstMatch.exists, "a card in Ready has a check")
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
        XCTAssertTrue(
            app.descendants(matching: .any)["board-goal-card"].firstMatch.waitForExistence(timeout: 10),
            "no goal card on Partner launch"
        )

        XCTAssertFalse(app.buttons["board-card-pick"].firstMatch.exists, "a read-only board's card has a check")
        XCTAssertFalse(app.buttons["board-goal-pick"].firstMatch.exists, "a read-only board's goal card has a check")
        XCTAssertFalse(app.staticTexts["board-promote-heading"].exists, "a read-only board has the promote heading")
        XCTAssertFalse(app.descendants(matching: .any)["board-promote-bar"].exists, "a read-only board has the bar")
    }

    /// As `BoardsUITests` ignores them: the short mono identifier, the
    /// iPad's sidebar rows, the chips' counts, the content under the bars,
    /// and the iPad's misjudged initials badge and label chip.
    @MainActor
    private func ignoringKnownIssues(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.isKnownOnBoardsTab
    }
}
