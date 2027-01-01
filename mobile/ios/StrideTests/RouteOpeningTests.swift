import Foundation
import os
import Testing
import UserNotifications

@testable import Stride
@testable import StrideKit

/// How a checked route opens in the shell: the router opens its screen from
/// its tab's first screen, Now scrolls to its card, the inbox keeps a route
/// until the shell takes it, and the delegate hands over an opened
/// notification's route.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RouteOpeningTests {
    private nonisolated static let review = ["kind": "review_requested", "task_id": "4812", "board_id": "55"]
    private nonisolated static let reviewRoute = Route.review(TaskTarget(taskID: 4812, boardID: 55), from: .push)
    // A note typed on a review, and the notice of one that was not sent, are in
    // `ReplyOpeningTests`.

    // MARK: The router

    @Test("a screen opens on its tab from the tab's first screen")
    func screen() {
        let router = AppRouter(api: FixtureAPI().client)
        router.push(.goal(1), on: .agents)

        #expect(router.open(destination: .screen(.target(3), on: .agents)) == nil)

        #expect(router.selectedTab == .agents)
        #expect(router.paths[.agents] == [.target(3)])
    }

    @Test("a tab opens at its first screen")
    func tab() {
        let router = AppRouter(api: FixtureAPI().client)
        router.push(.review(4812), on: .review)

        #expect(router.open(destination: .tab(.review)) == nil)

        #expect(router.selectedTab == .review)
        #expect(router.paths[.review].isEmpty)
    }

    @Test("a target the person does not own opens Targets from a link, Goals from a push", arguments: [AgentsSide.targets, .goals])
    func agentsSide(side: AgentsSide) {
        let router = AppRouter(api: FixtureAPI().client)
        router.push(.target(3), on: .agents)

        #expect(router.open(destination: .agents(side)) == nil)

        #expect(router.selectedTab == .agents)
        #expect(router.paths[.agents].isEmpty)
        #expect(router.agents.side == side)
    }

    @Test("a waiting agent's push opens the agents, whichever side showed last", arguments: [AgentsSide.targets, .goals])
    func waitingAgent(last: AgentsSide) {
        let router = AppRouter(api: FixtureAPI().client)
        router.agents.side = last
        router.push(.target(3), on: .agents)

        #expect(router.open(destination: .agents(.agents)) == nil)

        #expect(router.selectedTab == .agents)
        #expect(router.paths[.agents].isEmpty)
        #expect(router.agents.side == .agents)
    }

    /// Where the app is when the person opens the notification.
    enum Arrival: CaseIterable, Sendable {
        /// Running, or back from the background, on another tab.
        case running
        /// Not running: the delegate has the route before the shell shows.
        case closed
        /// Running on the Sign in screen, so the route waits for the sign-in.
        case signedOut
    }

    @Test("both kinds open Agents", arguments: ["agent_hook_failed", "agent_silent"], Arrival.allCases)
    func bothKindsOpenAgents(kind: String, arrival: Arrival) async throws {
        let heard = HeardRequests()
        let inbox = RouteInbox()
        let router = AppRouter(api: heard.fixtures().client)
        router.agents.side = .targets
        switch arrival {
        case .running:
            router.follow(.shell)
            router.push(.review(4812), on: .review)
            router.push(.target(3), on: .agents)
        case .closed:
            break
        case .signedOut:
            router.follow(.signIn)
        }

        let push = ["kind": kind, "route": "agents", "task_id": "4812", "board_id": "55"]
        await open([(UNNotificationDefaultActionIdentifier, push)], into: inbox)
        // The shell takes the route once it shows.
        router.follow(.shell)
        let route = try #require(inbox.take())
        #expect(route == .agents)
        #expect(await router.open(route) == nil)

        #expect(router.selectedTab == .agents)
        #expect(router.paths[.agents].isEmpty)
        #expect(router.agents.side == .agents)
        // Opening it only shows a screen: the server was asked nothing.
        #expect(heard.operations.isEmpty)
    }

    @Test("both kinds open Agents whatever else the push carries", arguments: ["agent_hook_failed", "agent_silent"])
    func bothKindsWithoutATask(kind: String) {
        #expect(Route(push: ["kind": kind]) == .agents)
        #expect(Route(push: ["kind": kind, "task_id": "x4812", "board_id": "-1"]) == .agents)
        #expect(Route(push: ["kind": kind, "route": "boards"]) == .agents)
    }

    @Test("Now opens at its top on the card, with every kind shown")
    func nowOnCard() async {
        let router = AppRouter(api: FixtureAPI().client)
        await router.now.load()
        router.select(.boards)
        router.push(.review(4812), on: .now)
        router.now.filter = .reviews

        #expect(router.open(destination: .now(focus: "claim_expired-4814")) == nil)

        #expect(router.selectedTab == .now)
        #expect(router.paths[.now].isEmpty)
        #expect(router.now.filter == .all)
        #expect(router.now.scrollTarget == "claim_expired-4814")
    }

    @Test("Now on a card it does not hold yet asks for the list again, and scrolls once it shows")
    func nowLoadsTheCard() async {
        let heard = HeardRequests()
        let router = AppRouter(api: heard.fixtures().client)

        _ = router.open(destination: .now(focus: "claim_expired-4814"))
        #expect(router.now.scrollTarget == nil)

        await waitUntil { router.now.cards.isEmpty == false }

        #expect(heard.operations == [Operations.ListMyDecisions.id])
        #expect(router.now.scrollTarget == "claim_expired-4814")
    }

    @Test("a web page comes back for the caller to open, marked to stay on the web")
    func web() throws {
        let router = AppRouter(api: FixtureAPI().client)
        let page = try #require(URL(string: "https://www.stridelikeaboss.com/boards/7/settings"))

        #expect(router.open(destination: .web(page)) == StrideWeb.onWeb(page))
        #expect(router.selectedTab == .now)
    }

    @Test("a route closes Settings and the notifications prompt, and keeps a New task draft")
    func sheets() {
        let router = AppRouter(api: FixtureAPI().client)

        router.showSettings()
        _ = router.open(destination: .tab(.agents))
        #expect(router.sheet == nil)

        router.sheet = .notify
        _ = router.open(destination: .tab(.agents))
        #expect(router.sheet == nil)

        router.showNewTask()
        _ = router.open(destination: .tab(.review))
        #expect(router.sheet == .newTask)
        #expect(router.selectedTab == .review)
    }

    @Test("a route opens what the server says still applies")
    func routeChecked() async {
        let router = AppRouter(api: FixtureAPI().client)

        #expect(await router.open(Route(push: Self.review)) == nil)

        #expect(router.selectedTab == .review)
        #expect(router.paths[.review] == [.review(4812)])
    }

    @Test("a route whose check outlives a sign-out opens nothing")
    func routeAfterSignOut() async {
        let gate = DispatchSemaphore(value: 0)
        let asked = OSAllocatedUnfairLock(initialState: false)
        let api = FixtureAPI(isOffline: {
            asked.withLock { $0 = true }
            gate.wait()
            return false
        })
        let router = AppRouter(api: api.client)

        let opening = Task { await router.open(Route(push: Self.review)) }
        do {
            defer { gate.signal() }
            await waitUntil { asked.withLock { $0 } }
            router.follow(.signIn)
        }

        #expect(await opening.value == nil)
        #expect(router.selectedTab == .now)
        #expect(router.paths.isEmpty)
    }

    @Test("a route whose check a newer route cancelled opens nothing")
    func routeCancelled() async {
        let gate = DispatchSemaphore(value: 0)
        let asked = OSAllocatedUnfairLock(initialState: false)
        let api = FixtureAPI(isOffline: {
            asked.withLock { $0 = true }
            gate.wait()
            return false
        })
        let router = AppRouter(api: api.client)

        let opening = Task { await router.open(Route(push: Self.review)) }
        do {
            defer { gate.signal() }
            await waitUntil { asked.withLock { $0 } }
            opening.cancel()
        }

        #expect(await opening.value == nil)
        #expect(router.selectedTab == .now)
        #expect(router.paths.isEmpty)
    }

    // MARK: Now's focus

    @Test("the focused card is the scroll target only while the list shows it, until the screen has scrolled")
    func focus() async {
        let model = NowModel(api: FixtureAPI().client)
        model.focus(on: "hook_failed-4815")
        #expect(model.scrollTarget == nil)

        await model.load()
        #expect(model.scrollTarget == "hook_failed-4815")

        model.focusShown()
        #expect(model.focusedCardID == nil)
        #expect(model.scrollTarget == nil)
    }

    @Test("Now at its top keeps the filter, and forgetting drops the focus")
    func focusNone() async {
        let model = NowModel(api: FixtureAPI().client)
        await model.load()
        model.filter = .problems

        model.focus(on: nil)
        #expect(model.filter == .problems)

        model.focus(on: "released-9001")
        model.forget()
        #expect(model.focusedCardID == nil)
    }

    // MARK: The inbox

    @Test("a route is taken once, and the same route asked for again opens again")
    func inbox() {
        let inbox = RouteInbox()
        #expect(inbox.take() == nil)

        inbox.receive(.reviewQueue)
        let first = inbox.latest?.number
        #expect(inbox.take() == .reviewQueue)
        #expect(inbox.take() == nil)
        // Taking leaves the latest delivery, which the shell's task follows.
        #expect(inbox.latest?.number == first)

        inbox.receive(.reviewQueue)
        #expect(inbox.latest?.number != first)
        #expect(inbox.take() == .reviewQueue)
    }

    @Test("only the latest route waits for the shell")
    func inboxKeepsLatest() {
        let inbox = RouteInbox()

        inbox.receive(.agents)
        inbox.receive(.reviewQueue)

        #expect(inbox.take() == .reviewQueue)
        #expect(inbox.take() == nil)
    }

    @Test("a link on the table waits for the shell, and nothing comes back for the browser")
    func inboxLink() throws {
        let inbox = RouteInbox()
        let link = try #require(URL(string: "https://www.stridelikeaboss.com/review"))

        #expect(inbox.receive(url: link) == nil)

        #expect(inbox.take() == .reviewQueue)
    }

    @Test("a Stride page the app cannot show comes back marked for the browser, and waits for nothing")
    func inboxWebPage() throws {
        let inbox = RouteInbox()
        let page = try #require(URL(string: "https://www.stridelikeaboss.com/users/settings"))
        let marked = try #require(URL(string: "https://www.stridelikeaboss.com/users/settings?web=1"))

        #expect(inbox.receive(url: page) == marked)

        #expect(inbox.latest == nil)
        #expect(inbox.take() == nil)
    }

    @Test("another site's address comes back as nothing and waits for nothing")
    func inboxOtherSite() throws {
        let inbox = RouteInbox()
        let other = try #require(URL(string: "https://example.org/review"))

        #expect(inbox.receive(url: other) == nil)

        #expect(inbox.latest == nil)
    }

    // MARK: The notification delegate

    @Test(
        "a tap on the banner and its Open action open the push's screen",
        arguments: [UNNotificationDefaultActionIdentifier, NotificationCategories.openAction]
    )
    func opened(action: String) {
        #expect(StrideAppDelegate.route(for: action, userInfo: Self.review) == .review(TaskTarget(taskID: 4812, boardID: 55), from: .push))
    }

    @Test(
        "an opened notification's route reaches the inbox, and a dismissed one's does not",
        arguments: [
            (UNNotificationDefaultActionIdentifier, Route?.some(reviewRoute)),
            (UNNotificationDismissActionIdentifier, nil),
        ]
    )
    func delivered(action: String, expected: Route?) async {
        let inbox = RouteInbox()

        await open([(action, Self.review)], into: inbox)

        #expect(inbox.take() == expected)
    }

    @Test("dismissing a notification opens nothing")
    func dismissed() {
        #expect(StrideAppDelegate.route(for: UNNotificationDismissActionIdentifier, userInfo: Self.review) == nil)
    }

    // MARK: The system's callback (D606)

    @Test("The completion runs on the main thread after a tap on the banner")
    func completionAfterTap() async {
        let steps = await steps(opening: [(UNNotificationDefaultActionIdentifier, Self.review)])

        #expect(steps == [.route(Self.reviewRoute), .finished(onMainThread: true)])
    }

    @Test("The completion runs on the main thread after the Open action")
    func completionAfterOpenAction() async {
        let steps = await steps(opening: [(NotificationCategories.openAction, Self.review)])

        #expect(steps == [.route(Self.reviewRoute), .finished(onMainThread: true)])
    }

    @Test(
        "The completion runs on the main thread, and no route is delivered, after a dismissal",
        arguments: [UNNotificationDismissActionIdentifier, "approve", ""]
    )
    func completionAfterDismissal(action: String) async {
        let steps = await steps(opening: [(action, Self.review)])

        #expect(steps == [.finished(onMainThread: true)])
    }

    /// The delegate method iOS itself calls, with a response like its own: the
    /// `async` form of that method passes every other test here, and finished
    /// on a background thread, which closed the app on every tap.
    @Test(
        "iOS's call for an opened notification is answered once, on the main thread",
        arguments: [
            (UNNotificationDefaultActionIdentifier, [Step.route(reviewRoute), .finished(onMainThread: true)]),
            (NotificationCategories.openAction, [.route(reviewRoute), .finished(onMainThread: true)]),
            (UNNotificationDismissActionIdentifier, [.finished(onMainThread: true)]),
        ]
    )
    func systemCall(action: String, expected: [Step]) async throws {
        let log = OSAllocatedUnfairLock<[Step]>(initialState: [])
        let delegate = StrideAppDelegate()
        delegate.receiveRoute = { route in log.withLock { $0.append(.route(route)) } }
        let response = try #require(NotificationResponseCoder.response(action: action, push: Self.review))
        let center: any UNUserNotificationCenterDelegate = delegate

        center.userNotificationCenter?(.current(), didReceive: response) { @Sendable in
            log.withLock { $0.append(.finished(onMainThread: Thread.isMainThread)) }
        }
        await settle(log, responses: 1)

        #expect(log.withLock { $0 } == expected)
    }

    @Test(
        "The completion runs exactly once for each response",
        arguments: [
            [UNNotificationDefaultActionIdentifier],
            [UNNotificationDefaultActionIdentifier, UNNotificationDismissActionIdentifier],
            [NotificationCategories.openAction, UNNotificationDefaultActionIdentifier, UNNotificationDismissActionIdentifier],
        ]
    )
    func completionOnce(actions: [String]) async {
        let steps = await steps(opening: actions.map { ($0, Self.review) })

        #expect(steps.count { $0 == .finished(onMainThread: true) } == actions.count)
        #expect(steps.contains(.finished(onMainThread: false)) == false)
    }

    @Test(
        "The completion still runs when the push carries no usable route, and Now opens at its top",
        arguments: [
            ["kind": "goal_archived", "task_id": "61"],
            ["kind": "review_requested", "task_id": "4812"],
            ["kind": "review_requested", "task_id": "-4812", "board_id": "55"],
            ["task_id": "4812", "board_id": "55"],
        ]
    )
    func completionWithoutUsableRoute(push: [String: String]) async {
        let steps = await steps(opening: [(UNNotificationDefaultActionIdentifier, push)])

        #expect(steps == [.route(.now(card: nil)), .finished(onMainThread: true)])
    }

    @Test(
        "The completion still runs when the push data is empty, and Now opens at its top",
        arguments: [UNNotificationDefaultActionIdentifier, NotificationCategories.openAction]
    )
    func completionWithEmptyData(action: String) async {
        let steps = await steps(opening: [(action, [:])])

        #expect(steps == [.route(.now(card: nil)), .finished(onMainThread: true)])
    }

    @Test(
        "The completion still runs when a push with no usable route is dismissed, and no route is delivered",
        arguments: [[:], ["kind": "goal_archived"], ["kind": "review_requested", "task_id": "x4812", "board_id": "55"]]
    )
    func completionAfterDismissalWithoutRoute(push: [String: String]) async {
        let steps = await steps(opening: [(UNNotificationDismissActionIdentifier, push)])

        #expect(steps == [.finished(onMainThread: true)])
    }

    @Test(
        "The route reaches the inbox before the completion runs",
        arguments: [UNNotificationDefaultActionIdentifier, NotificationCategories.openAction]
    )
    func routeBeforeCompletion(action: String) async throws {
        let inbox = RouteInbox()

        let steps = await open([(action, Self.review)], into: inbox)

        let route = try #require(steps.firstIndex(of: .route(Self.reviewRoute)))
        let finished = try #require(steps.firstIndex(of: .finished(onMainThread: true)))
        #expect(route < finished)
        #expect(inbox.take() == Self.reviewRoute)
    }

    @Test(
        "Two responses one after the other deliver both routes in order and finish both callbacks",
        arguments: [
            (["kind": "goal_completed", "task_id": "61"], Route.goal(61, boardID: nil)),
            (["kind": "agent_waiting"], .agents),
            (review, reviewRoute),
        ]
    )
    func twoResponses(second: [String: String], expected: Route) async {
        let tap = UNNotificationDefaultActionIdentifier

        let steps = await steps(opening: [(tap, Self.review), (tap, second)])

        #expect(steps == [
            .route(Self.reviewRoute), .finished(onMainThread: true),
            .route(expected), .finished(onMainThread: true),
        ])
    }

    @Test("A route delivered before the shell shows is still there when the shell asks for it")
    func routeBeforeShell() async {
        let inbox = RouteInbox()

        await open([(UNNotificationDefaultActionIdentifier, Self.review)], into: inbox)

        #expect(inbox.latest?.number == 1)
        #expect(inbox.take() == Self.reviewRoute)
        #expect(inbox.take() == nil)
    }

    @Test("A dismissal before the shell shows leaves the tapped notification's route waiting")
    func dismissalBeforeShell() async {
        let inbox = RouteInbox()

        await open(
            [(UNNotificationDefaultActionIdentifier, Self.review), (UNNotificationDismissActionIdentifier, ["kind": "agent_waiting"])],
            into: inbox
        )

        #expect(inbox.take() == Self.reviewRoute)
    }

    @Test("Of two notifications opened before the shell shows, the later one's route waits")
    func twoBeforeShell() async {
        let inbox = RouteInbox()

        await open(
            [(UNNotificationDefaultActionIdentifier, ["kind": "agent_waiting"]), (NotificationCategories.openAction, Self.review)],
            into: inbox
        )

        #expect(inbox.take() == Self.reviewRoute)
        #expect(inbox.take() == nil)
    }

    /// What the delegate does for an opened notification.
    enum Step: Equatable, Sendable {
        case route(Route)
        case finished(onMainThread: Bool)
    }

    /// What the delegate did, in order, for notifications opened one after the
    /// other. It is called from a background thread, so a step on the main
    /// thread is the delegate's own doing.
    private func steps(
        opening responses: [(action: String, push: [String: String])],
        sourceLocation: SourceLocation = #_sourceLocation
    ) async -> [Step] {
        await open(responses, sourceLocation: sourceLocation) { _ in }
    }

    /// Opens the notifications with `inbox` taking their routes, as the app's
    /// inbox does before its shell shows, and answers what the delegate did.
    @discardableResult
    private func open(
        _ responses: [(action: String, push: [String: String])],
        into inbox: RouteInbox,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async -> [Step] {
        await open(responses, sourceLocation: sourceLocation) { inbox.receive($0) }
    }

    private func open(
        _ responses: [(action: String, push: [String: String])],
        sourceLocation: SourceLocation,
        receive: @escaping @MainActor (Route) -> Void
    ) async -> [Step] {
        let log = OSAllocatedUnfairLock<[Step]>(initialState: [])
        let delegate = StrideAppDelegate()
        delegate.receiveRoute = { route in
            receive(route)
            log.withLock { $0.append(.route(route)) }
        }

        await Task.detached {
            for response in responses {
                delegate.opened(action: response.action, userInfo: response.push) {
                    log.withLock { $0.append(.finished(onMainThread: Thread.isMainThread)) }
                }
            }
        }.value
        await settle(log, responses: responses.count, sourceLocation: sourceLocation)

        return log.withLock { $0 }
    }

    /// Waits for each response to finish, then gives a second call of a
    /// completion, which would be a fault, the time to show.
    private func settle(
        _ log: OSAllocatedUnfairLock<[Step]>,
        responses: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await waitUntil(sourceLocation: sourceLocation) {
            log.withLock { steps in
                steps.count { if case .finished = $0 { true } else { false } } >= responses
            }
        }
        for _ in 0..<100 { await Task.yield() }
    }

    @Test("The app delegate is the notification centre's delegate once launch ends")
    func delegateAtLaunch() {
        let center = UNUserNotificationCenter.current()
        let previous = center.delegate
        defer { center.delegate = previous }
        let delegate = StrideAppDelegate()
        delegate.registerCategories = { _ in }

        _ = delegate.application(.shared, didFinishLaunchingWithOptions: nil)

        #expect(center.delegate === delegate)
    }
}
