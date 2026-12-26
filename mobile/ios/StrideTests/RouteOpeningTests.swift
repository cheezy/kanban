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
    private static let review = ["kind": "review_requested", "task_id": "4812", "board_id": "55"]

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
            (UNNotificationDefaultActionIdentifier, Route?.some(.review(TaskTarget(taskID: 4812, boardID: 55), from: .push))),
            (UNNotificationDismissActionIdentifier, nil),
        ]
    )
    func delivered(action: String, expected: Route?) async {
        let inbox = RouteInbox()
        let delegate = StrideAppDelegate()
        delegate.receiveRoute = { inbox.receive($0) }

        await delegate.opened(action: action, userInfo: ["kind": "review_requested", "task_id": "4812", "board_id": "55"])

        #expect(inbox.take() == expected)
    }

    @Test("dismissing a notification opens nothing")
    func dismissed() {
        #expect(StrideAppDelegate.route(for: UNNotificationDismissActionIdentifier, userInfo: Self.review) == nil)
    }

    @Test("the delegate takes the opened notifications from launch")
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
