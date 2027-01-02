import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// Where a push tap, a widget tap and a web link open (design section 6.20):
/// the route each one names, and the screen it opens once the server has
/// said whether it still applies, against the fixtures.
@Suite(.timeLimit(.minutes(1)))
struct RouteResolverTests {
    private static let server = "https://www.stridelikeaboss.com"
    private static let notFound = Data(#"{"error": "Not Found"}"#.utf8)
    /// The 403 of a person or board whose plan does not include the app.
    private static let planRequired = Data(#"{"error": "plan_required", "feature": "mobile_app", "message": "The Stride app is available to boards in an Organization."}"#.utf8)

    /// The body the contract gives a refusal of this status.
    private static func refusal(_ status: Int) -> Data {
        status == 403 ? planRequired : notFound
    }

    private static func link(_ path: String) throws -> URL {
        try #require(URL(string: server + path))
    }

    private static func destination(_ route: Route?, api: FixtureAPI = FixtureAPI()) async throws -> RouteDestination {
        let route = try #require(route)
        return await RouteResolver(api: api.client).destination(for: route)
    }

    /// The fixtures with each of `operations` answering 404, or `status`.
    private static func answering(_ operations: [String], status: Int = 404) -> FixtureAPI {
        FixtureAPI(
            replacing: Dictionary(uniqueKeysWithValues: operations.map { ($0, refusal(status)) }),
            statuses: Dictionary(uniqueKeysWithValues: operations.map { ($0, status) })
        )
    }

    // MARK: Pushes

    @Test(
        "each push event opens its screen",
        arguments: [
            (["kind": "review_requested", "task_id": "4812", "board_id": "55"], RouteDestination.screen(.review(4812), on: .review)),
            (["kind": "task_unclaimed", "task_id": "4813", "board_id": "12"], .now(focus: "released-9001")),
            (["kind": "claim_expired", "task_id": "4814", "board_id": "12"], .now(focus: "claim_expired-4814")),
            (["kind": "after_goal_failed", "task_id": "4815", "board_id": "12"], .now(focus: "hook_failed-4815")),
            (["kind": "task_reviewed", "task_id": "4812", "board_id": "55"], .screen(.task(TaskTarget(taskID: 4812, boardID: 55)), on: .boards)),
            (["kind": "goal_completed", "task_id": "61", "board_id": "12"], .screen(.goal(61), on: .agents)),
            (["kind": "target_status_changed", "target_id": "3", "task_id": "61"], .screen(.target(3), on: .agents)),
            (
                ["kind": "mentioned", "task_id": "4812", "board_id": "55", "comment_id": "7"],
                .screen(.task(TaskTarget(taskID: 4812, boardID: 55, opensAtComments: true)), on: .boards)
            ),
            (["kind": "agent_waiting", "route": "agents", "task_id": "4812", "board_id": "55"], .agents(.agents)),
            (["kind": "agent_hook_failed", "route": "agents", "task_id": "4812", "board_id": "55"], .agents(.agents)),
            (["kind": "agent_silent", "route": "agents", "task_id": "4812", "board_id": "55"], .agents(.agents)),
            (["kind": "quiet_hours_summary", "route": "now"], .now(focus: nil)),
        ]
    )
    func pushEvents(keys: [String: String], expected: RouteDestination) async throws {
        #expect(try await Self.destination(Route(push: keys)) == expected)
    }

    @Test(
        "a push this build cannot follow opens Now",
        arguments: [
            ["kind": "goal_archived", "task_id": "61"],
            ["task_id": "4812", "board_id": "55"],
            ["kind": "review_requested", "task_id": "4812"],
            ["kind": "review_requested", "task_id": "x4812", "board_id": "55"],
            ["kind": "review_requested", "task_id": "-4812", "board_id": "55"],
            ["kind": "target_status_changed", "task_id": "61"],
        ]
    )
    func unknownPush(keys: [String: String]) {
        #expect(Route(push: keys) == .now(card: nil))
    }

    @Test("a push's keys that are not strings name nothing")
    func pushKeysNotStrings() {
        let userInfo: [AnyHashable: Any] = ["kind": "review_requested", "task_id": 4812, "board_id": 55, "aps": ["alert": "Hi"]]

        #expect(Route(push: userInfo) == .now(card: nil))
    }

    @Test("a decided review opens the read-only task")
    func decidedReview() async throws {
        let api = Self.answering([Operations.GetMyReview.id])
        let route = Route(push: ["kind": "review_requested", "task_id": "4812", "board_id": "55"])

        let destination = try await Self.destination(route, api: api)

        #expect(destination == .screen(.task(TaskTarget(taskID: 4812, boardID: 55, alreadyDecided: true)), on: .boards))
    }

    @Test(
        "a cleared card opens the task, or the goal for a failed goal hook",
        arguments: [
            (["kind": "task_unclaimed", "task_id": "77", "board_id": "12"], RouteDestination.screen(.task(TaskTarget(taskID: 77, boardID: 12)), on: .boards)),
            (["kind": "claim_expired", "task_id": "77", "board_id": "12"], .screen(.task(TaskTarget(taskID: 77, boardID: 12)), on: .boards)),
            (["kind": "after_goal_failed", "task_id": "77", "board_id": "12"], .screen(.goal(77), on: .agents)),
            (["kind": "claim_expired", "task_id": "77"], .now(focus: nil)),
        ]
    )
    func clearedCard(keys: [String: String], expected: RouteDestination) async throws {
        #expect(try await Self.destination(Route(push: keys)) == expected)
    }

    @Test("a card of another kind for the same task is not the push's card")
    func cardKindMatters() async throws {
        // The Review card is for 4812; a claim-expired push for 4812 finds no card.
        let route = Route(push: ["kind": "claim_expired", "task_id": "4812", "board_id": "55"])

        #expect(try await Self.destination(route) == .screen(.task(TaskTarget(taskID: 4812, boardID: 55)), on: .boards))
    }

    @Test("target pushes open the Goals list for anyone who may not view the target")
    func targetPushNotFound() async throws {
        let route = Route(push: ["kind": "target_status_changed", "target_id": "3"])

        #expect(try await Self.destination(route, api: Self.answering([Operations.GetMyTarget.id])) == .agents(.goals))
    }

    // MARK: The widget

    @Test("the small widget opens Now, and a row what its push opens")
    func widget() async throws {
        let keys = ["kind": "claim_expired", "task_id": "4814", "board_id": "12"]

        #expect(Route(url: WidgetLink.now) == .now(card: nil))
        #expect(Route(url: WidgetLink.decision(keys)) == Route(push: keys))
        // Only a decision's address opens what its keys name.
        let other = try #require(URL(string: "stride-widget://now?kind=claim_expired&task_id=4814&board_id=12"))
        #expect(Route(url: other) == .now(card: nil))
        #expect(try await Self.destination(Route(url: WidgetLink.decision(keys))) == .now(focus: "claim_expired-4814"))
    }

    // MARK: Links

    @Test(
        "each web path in the table opens its screen",
        arguments: [
            ("/review", RouteDestination.tab(.review)),
            ("/review?task=4812", .tab(.review)),
            ("/boards/55/tasks/4812/edit", .screen(.review(4812), on: .review)),
            ("/boards/55/tasks/4812/edit#comment-7", .screen(.task(TaskTarget(taskID: 4812, boardID: 55, opensAtComments: true)), on: .boards)),
            ("/boards/55/tasks/4812/edit#history", .screen(.review(4812), on: .review)),
            ("/boards/12/goals/61", .screen(.goal(61), on: .agents)),
            ("/targets/3", .screen(.target(3), on: .agents)),
            ("/boards/12", .screen(.board("12"), on: .boards)),
            ("/agents", .agents(.agents)),
        ]
    )
    func webPaths(path: String, expected: RouteDestination) async throws {
        #expect(try await Self.destination(Route(url: Self.link(path))) == expected)
    }

    @Test(
        "other paths stay in the browser",
        arguments: [
            "/", "/reviews", "/review/", "/agents/", "/agents/7", "/boards", "/boards/", "/boards/new",
            "/boards/7/", "/boards//7", "/boards/7/settings", "/boards/7/goals/new", "/boards/7/goals/9/",
            "/boards/7/goals/9/edit", "/boards/7/tasks/9", "/boards/7/tasks/9/edit/", "/boards/+7", "/boards/7a",
            "/boards/0", "/targets", "/targets/new", "/targets/archived", "/targets/7/edit", "/users/settings",
            "/boards/7/tasks/9/edit?web=1", "/review?task=9&web=1", "/agents?web=1", "/boards/7?web=1", "/targets/3?web=1",
            // A sign-in callback that comes outside its browser window.
            "/oauth/callback", "/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
        ]
    )
    func otherPaths(path: String) async throws {
        let url = try Self.link(path)

        #expect(Route(url: url) == .web(url))
        #expect(try await Self.destination(Route(url: url)) == .web(url))
    }

    @Test(
        "another site's address and another scheme name nothing, so the app opens nothing",
        arguments: [
            "https://stride.example/review",
            "https://www.stridelikeaboss.com.evil.example/review",
            "https://user:secret@www.stridelikeaboss.com/review",
            "http://www.stridelikeaboss.com/review",
            "com.stridelikeaboss.app:/oauth/callback",
        ]
    )
    func otherSites(address: String) throws {
        let url = try #require(URL(string: address))

        #expect(Route(url: url) == nil)
    }

    @Test("a target push and link open the Target screen for a read-only viewer")
    func targetForViewer() async throws {
        let api = FixtureAPI(replacing: try FixtureAPI.targetForViewer)
        let push = Route(push: ["kind": "target_status_changed", "target_id": "3"])

        #expect(try await Self.destination(push, api: api) == .screen(.target(3), on: .agents))
        #expect(try await Self.destination(Route(url: Self.link("/targets/3")), api: api) == .screen(.target(3), on: .agents))
    }

    @Test("target links open Targets for anyone who may not view the target")
    func targetLinkNotFound() async throws {
        let api = Self.answering([Operations.GetMyTarget.id])

        #expect(try await Self.destination(Route(url: Self.link("/targets/3")), api: api) == .agents(.targets))
    }

    @Test("a task link that is no pending review opens the read-only task")
    func taskLinkNotPending() async throws {
        let api = Self.answering([Operations.GetMyReview.id])
        let url = try Self.link("/boards/55/tasks/4812/edit")

        #expect(try await Self.destination(Route(url: url), api: api) == .screen(.task(TaskTarget(taskID: 4812, boardID: 55)), on: .boards))
    }

    @Test(
        "a task link the app cannot show opens its page on the web",
        arguments: [
            (Operations.GetMyTask.id, 404),
            (Operations.GetMyTask.id, 403),
        ]
    )
    func taskLinkOnWeb(operation: String, status: Int) async throws {
        let api = FixtureAPI(
            replacing: [Operations.GetMyReview.id: Self.notFound, operation: Self.refusal(status)],
            statuses: [Operations.GetMyReview.id: 404, operation: status]
        )
        let url = try Self.link("/boards/55/tasks/4812/edit#comment-7")

        #expect(try await Self.destination(Route(url: url), api: api) == .web(StrideWeb.task(boardID: 55, taskID: 4812)))
    }

    @Test("a task link on a board outside the plan opens its page on the web, a review push its review")
    func reviewOutsidePlan() async throws {
        let heard = HeardRequests()
        let api = heard.fixtures(
            replacing: [Operations.GetMyReview.id: Self.planRequired],
            statuses: [Operations.GetMyReview.id: 403]
        )

        let link = try await Self.destination(Route(url: Self.link("/boards/55/tasks/4812/edit")), api: api)
        #expect(link == .web(StrideWeb.task(boardID: 55, taskID: 4812)))
        #expect(heard.operations == [Operations.GetMyReview.id])

        let push = try await Self.destination(Route(push: ["kind": "review_requested", "task_id": "4812", "board_id": "55"]), api: api)
        #expect(push == .screen(.review(4812), on: .review))
    }

    @Test("an archived task's link opens its page on the web")
    func archivedTaskLink() async throws {
        let api = FixtureAPI(
            replacing: (try FixtureAPI.archivedTask).merging([Operations.GetMyReview.id: Self.notFound]) { $1 },
            statuses: [Operations.GetMyReview.id: 404]
        )

        let destination = try await Self.destination(Route(url: Self.link("/boards/55/tasks/4812/edit")), api: api)

        #expect(destination == .web(StrideWeb.task(boardID: 55, taskID: 4812)))
    }

    @Test("an archived task's push opens it in the app, which says it was archived")
    func archivedTaskPush() async throws {
        let api = FixtureAPI(replacing: try FixtureAPI.archivedTask)
        let route = Route(push: ["kind": "task_reviewed", "task_id": "4812", "board_id": "55"])

        #expect(try await Self.destination(route, api: api) == .screen(.task(TaskTarget(taskID: 4812, boardID: 55)), on: .boards))
    }

    @Test("a goal link that is gone or outside the plan opens its page on the web", arguments: [404, 403])
    func goalLinkOnWeb(status: Int) async throws {
        let api = Self.answering([Operations.GetMyGoal.id], status: status)

        let destination = try await Self.destination(Route(url: Self.link("/boards/12/goals/61")), api: api)

        #expect(destination == .web(StrideWeb.goal(boardID: 12, goalID: 61)))
    }

    @Test("a goal push opens the goal unchecked, whose screen says when it is gone")
    func goalPushUnchecked() async throws {
        let heard = HeardRequests()
        let route = Route(push: ["kind": "goal_completed", "task_id": "61", "board_id": "12"])

        let destination = try await Self.destination(route, api: heard.fixtures())

        #expect(destination == .screen(.goal(61), on: .agents))
        #expect(heard.operations.isEmpty)
    }

    @Test("a board link outside the person's boards opens its page on the web")
    func boardLinkOnWeb() async throws {
        #expect(try await Self.destination(Route(url: Self.link("/boards/99"))) == .web(StrideWeb.board(id: 99)))
    }

    // MARK: No answer

    @Test(
        "a check that cannot reach the server opens the screen unchecked",
        arguments: [
            (["kind": "review_requested", "task_id": "4812", "board_id": "55"], RouteDestination.screen(.review(4812), on: .review)),
            (["kind": "claim_expired", "task_id": "4814", "board_id": "12"], .now(focus: nil)),
            (["kind": "target_status_changed", "target_id": "3"], .screen(.target(3), on: .agents)),
        ]
    )
    func offlinePush(keys: [String: String], expected: RouteDestination) async throws {
        #expect(try await Self.destination(Route(push: keys), api: FixtureAPI(isOffline: { true })) == expected)
    }

    @Test(
        "a link whose check cannot reach the server opens the screen unchecked",
        arguments: [
            ("/boards/55/tasks/4812/edit", RouteDestination.screen(.review(4812), on: .review)),
            ("/boards/55/tasks/4812/edit#comment-7", .screen(.task(TaskTarget(taskID: 4812, boardID: 55, opensAtComments: true)), on: .boards)),
            ("/boards/12/goals/61", .screen(.goal(61), on: .agents)),
            ("/boards/99", .screen(.board("99"), on: .boards)),
            ("/targets/3", .screen(.target(3), on: .agents)),
        ]
    )
    func offlineLink(path: String, expected: RouteDestination) async throws {
        #expect(try await Self.destination(Route(url: Self.link(path)), api: FixtureAPI(isOffline: { true })) == expected)
    }

    @Test("a decided review's task whose check cannot reach the server opens unchecked")
    func taskLinkOfflineAfterReview() async throws {
        let api = FixtureAPI(
            replacing: [Operations.GetMyReview.id: Self.notFound],
            statuses: [Operations.GetMyReview.id: 404],
            unreachable: [Operations.GetMyTask.id]
        )

        let destination = try await Self.destination(Route(url: Self.link("/boards/55/tasks/4812/edit")), api: api)

        #expect(destination == .screen(.task(TaskTarget(taskID: 4812, boardID: 55)), on: .boards))
    }

    @Test("without a client every route opens its screen unchecked")
    func noClient() async {
        let resolver = RouteResolver(api: nil)

        #expect(await resolver.destination(for: .board(99)) == .screen(.board("99"), on: .boards))
        #expect(await resolver.destination(for: .now(card: .init(kind: .released, taskID: 4813, boardID: 12))) == .now(focus: nil))
    }
}
