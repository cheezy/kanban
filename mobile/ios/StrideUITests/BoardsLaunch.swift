import XCTest

extension XCTestCase {
    /// Opens the Boards tab, with a `-StrideStubBoards` state when given, and
    /// waits for the element with the identifier `showing`: a card unless said.
    @MainActor
    func openBoards(
        locale: String = "en",
        textSize: String? = nil,
        stub: String? = nil,
        showing identifier: String = "board-card"
    ) -> XCUIApplication {
        let app = launchSignedIn(
            locale: locale,
            textSize: textSize,
            arguments: stub.map { ["-StrideStubBoards", $0] } ?? []
        )
        let tab = app.tabControl("Boards")
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Boards tab")
        tab.tap()
        let picker = app.buttons["board-picker"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 30), "the board did not show")
        XCTAssertTrue(
            app.descendants(matching: .any)[identifier].firstMatch.waitForExistence(timeout: 30),
            "\(identifier) did not show"
        )
        return app
    }

    /// The board picker's row for the board called `name`. A menu's rows drop
    /// the identifiers SwiftUI gives them, so it is found by its name, apart
    /// from the picker that shows it (W2803).
    @MainActor
    func pickerRow(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "label == %@ AND NOT (identifier IN %@)", name, ["board-picker", "sidebar-board"])
        ).firstMatch
    }

    /// The column chip called `label`, such as "Backlog".
    @MainActor
    func chip(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "board-column", label)).firstMatch
    }

    /// The card of the task `identifier`, which its label starts with.
    @MainActor
    func card(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "board-card", identifier))
            .firstMatch
    }
}
