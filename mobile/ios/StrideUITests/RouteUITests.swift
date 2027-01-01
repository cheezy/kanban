import XCTest

/// Links that open the app, handed over at launch by a stub sign-in
/// (`-StrideStubOpenURL`) the way iOS hands over a universal link, since a
/// simulator cannot fetch the site file. Each goes through the app's inbox,
/// its check against the server and the router.
final class RouteUITests: XCTestCase {
    private static let server = "https://www.stridelikeaboss.com"

    /// A task's link opens its review on the Review tab, since the fixture's
    /// review is pending.
    @MainActor
    func testAUniversalLinkOpensTheReview() throws {
        let app = launchSignedIn(arguments: ["-StrideStubOpenURL", Self.server + "/boards/55/tasks/4812/edit"])

        XCTAssertTrue(app.staticTexts["review-title"].waitForExistence(timeout: 30), "the review did not open")
        // An upright iPad folds the sidebar away on Review.
        app.revealSidebar()
        XCTAssertTrue(app.tabControl("Review").isSelected, "not on the Review tab")
    }

    /// A mention's link, to one of the task's comments, opens the read-only
    /// task at its comments.
    @MainActor
    func testAMentionsLinkOpensTheTaskAtItsComments() throws {
        let app = launchSignedIn(arguments: ["-StrideStubOpenURL", Self.server + "/boards/55/tasks/4812/edit#comment-7"])

        let comment = app.descendants(matching: .any)["task-comment"].firstMatch
        XCTAssertTrue(comment.waitForExistence(timeout: 30), "the task did not open at its comments")
        XCTAssertTrue(app.windows.firstMatch.frame.intersects(comment.frame), "the screen did not open at the comments")
    }
}
