import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// Which screen the app shows, and how the shell's tabs, stacks and badge move.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AppRouterTests {
    private static let storeURL = URL(string: "https://apps.apple.com/app/stride")!

    @Test(
        "signed out shows Sign in",
        arguments: [
            SignInPhase.signedOut(nil), .signedOut(.network), .signedOut(.failed), .signingIn, .locked,
        ]
    )
    func signedOutShowsSignIn(phase: SignInPhase) {
        #expect(RootScreen(storeURL: nil, phase: phase) == .signIn)
        #expect(RootScreen(storeURL: Self.storeURL, phase: phase) == .updateRequired(Self.storeURL))
    }

    @Test("the shell shows only once the plan includes the app or the server could not say")
    func shellNeedsAccess() {
        #expect(RootScreen(storeURL: nil, phase: .starting) == .waiting)
        #expect(RootScreen(storeURL: nil, phase: .signedIn(.checking)) == .waiting)
        #expect(RootScreen(storeURL: nil, phase: .signedIn(.unlocked)) == .shell)
        #expect(RootScreen(storeURL: nil, phase: .signedIn(.unknown)) == .shell)
        #expect(RootScreen(storeURL: nil, phase: .signedIn(.locked)) == .signIn)
        #expect(RootScreen(storeURL: Self.storeURL, phase: .signedIn(.unlocked)) == .updateRequired(Self.storeURL))
    }

    @Test("selecting a tab resets its stack")
    func selectingResetsStack() {
        let router = AppRouter(api: nil)
        router.push(.task(TaskTarget(taskID: 1, boardID: 7)), on: .now)
        router.push(.task(TaskTarget(taskID: 2, boardID: 7)), on: .now)

        router.select(.now)

        #expect(router.selectedTab == .now)
        #expect(router.paths[.now] == [])
    }

    @Test("switching tabs keeps each tab's stack")
    func switchingKeepsStacks() {
        let router = AppRouter(api: nil)
        router.push(.goal(4790), on: .now)

        router.select(.boards)
        #expect(router.selectedTab == .boards)
        #expect(router.paths[.now] == [.goal(4790)])

        router.select(.now)
        #expect(router.paths[.now] == [.goal(4790)])
    }

    @Test("a route pushed on a background tab waits there")
    func pushOnBackgroundTab() {
        let router = AppRouter(api: nil)
        router.push(.board("7"), on: .boards)

        #expect(router.selectedTab == .now)
        #expect(router.paths[.boards] == [.board("7")])
        #expect(router.paths[.now].isEmpty)
    }

    @Test("a board id that is not a number leaves the Boards tab on its first screen")
    func showIgnoresBadBoardID() {
        let router = AppRouter(api: nil)
        router.push(.task(TaskTarget(taskID: 1, boardID: 7)), on: .boards)

        router.show(.board("not-a-board", column: .ready), on: .boards)

        #expect(router.selectedTab == .boards)
        #expect(router.paths[.boards].isEmpty)
        #expect(router.boards.selectedBoardID == nil)
        #expect(router.boards.column == .backlog)
    }

    @Test("a board the router opens, from a Now card or a link, asks for the list beside its column")
    func routerBoardAsksForList() async throws {
        let heard = HeardRequests()
        let list = Operations.ListMyBoards.id
        let asked = { (operation: String) in heard.operations.filter { $0 == operation }.count }
        // The second list names Sales "Sales Team", so the test can wait for
        // that list's answer to land rather than for its request to set out.
        let fixtures = try FixtureAPI.boardsAcrossWorkspaces
        let renamed = try BoardFixtures.listData { boards in
            let sales = try #require(boards.firstIndex { $0["id"] as? Int == 14 })
            boards[sales]["name"] = "Sales Team"
        }
        let router = AppRouter(api: heard.fixtures(replacing: fixtures, answering: { id in
            id == list && heard.operations.filter { $0 == list }.count >= 2 ? renamed : nil
        }).client)

        router.openBoard(13)
        await waitUntil { router.boards.header != nil && router.boards.hasColumnAnswer }
        #expect(asked(list) == 1)
        #expect(asked(Operations.GetMyBoardColumn.id) == 1)
        // Mobile's list counts Backlog as 2; its page's total is 5.
        #expect(router.boards.header?.count(of: .backlog) == 5)

        router.show(.board("14", column: .ready), on: .boards)
        await waitUntil { router.boards.header?.name == "Sales Team" && router.boards.hasColumnAnswer }
        #expect(asked(list) == 2)
        #expect(asked(Operations.GetMyBoardColumn.id) == 2)
        // Sales' list counts Ready as 1; its page's total is 5.
        #expect(router.boards.header?.count(of: .ready) == 5)
        #expect(router.boards.header?.count(of: .doing) == 2)
    }

    @Test("a deep link opens its tab from the first screen")
    func showOpensTab() {
        let router = AppRouter(api: nil)
        router.push(.task(TaskTarget(taskID: 1, boardID: 7)), on: .review)

        router.show(.task(TaskTarget(taskID: 9, boardID: 7)), on: .review)

        #expect(router.selectedTab == .review)
        #expect(router.paths[.review] == [.task(TaskTarget(taskID: 9, boardID: 7))])
    }

    @Test("the Now badge shows the decisions count")
    func nowBadgeShowsWaiting() async {
        let router = AppRouter(api: FixtureAPI().client)

        await router.refresh()

        // The fixture's summary says 4 are waiting, though it lists 5 items.
        #expect(router.badge(for: .now) == 4)
        #expect(AppTab.allCases.filter { $0 != .now }.allSatisfy { router.badge(for: $0) == 0 })
        #expect(router.person == AgentAvatarContent(name: "Alex Example", isPerson: true))

        // Nothing waiting is a count of zero, which the tab bar and the
        // sidebar both hide.
        let data = Data(#"{"data": {"items": [], "summary": {"waiting": 0, "held_up": 0, "agents_working": 0}}}"#.utf8)
        let empty = AppRouter(api: FixtureAPI(replacing: [Operations.ListMyDecisions.id: data]).client)
        await empty.refresh()

        #expect(empty.person != nil, "the refresh did not run")
        #expect(empty.badge(for: .now) == 0)
    }

    @Test("at launch the router asks the stub's fixtures, else the client it is given")
    func launchPicksClient() async {
        let stubbed = AppRouter.atLaunch(arguments: ["Stride", "-StrideStubSignIn", "allow"], api: nil)
        await stubbed.refresh()
        #expect(stubbed.badge(for: .now) == 4)

        let given = AppRouter.atLaunch(arguments: ["Stride"], api: FixtureAPI().client)
        await given.refresh()
        #expect(given.badge(for: .now) == 4)
        #expect(given.person != nil)

        // With no client there is nothing to ask, so the shell stays empty.
        let none = AppRouter.atLaunch(arguments: ["Stride"], api: nil)
        await none.refresh()
        #expect(none.badge(for: .now) == 0)
        #expect(none.person == nil)
    }

    @Test("a stub task opens on Boards once signed in, and only once")
    func stubTaskOpensAfterSignIn() {
        let arguments = ["Stride", "-StrideStubSignIn", "allow", "-StrideStubOpenTask", "comments"]
        let router = AppRouter.atLaunch(arguments: arguments, api: nil)

        // The Sign in screen clears the shell, and the task waits through it.
        router.follow(.signIn)
        #expect(router.paths[.boards].isEmpty)
        router.follow(.shell)

        let target = TaskTarget(taskID: 4812, boardID: 55, opensAtComments: true)
        #expect(router.selectedTab == .boards)
        #expect(router.paths[.boards] == [.task(target)])

        // Back on the shell later, the task is not pushed again.
        router.select(.now)
        router.follow(.shell)
        #expect(router.selectedTab == .now)
        #expect(router.paths[.boards] == [.task(target)])
    }

    @Test("each stub task answers from its own fixtures", arguments: StubTaskExpectation.all)
    func stubTaskStates(_ expected: StubTaskExpectation) async throws {
        let stub = try #require(StubOpenTask(arguments: ["Stride", "-StrideStubOpenTask", expected.argument]))
        let model = TaskDetailModel(
            target: stub.target,
            api: FixtureAPI(replacing: stub.replacements, statuses: stub.statuses).client
        )
        await model.load()

        #expect(stub.target.opensAtComments == false)
        #expect(model.state == expected.state)
        #expect(model.content?.isArchived == expected.isArchived)
        #expect(model.content?.hasMoreComments == expected.hasMoreComments)
        #expect(model.content?.criteria.isEmpty == expected.criteriaEmpty)
    }

    @Test("a stub task needs a known state after its argument")
    func stubTaskNeedsState() {
        #expect(StubOpenTask(arguments: ["Stride", "-StrideStubOpenTask"]) == nil)
        #expect(StubOpenTask(arguments: ["Stride", "-StrideStubOpenTask", "other"]) == nil)
        #expect(StubOpenTask(arguments: ["Stride"]) == nil)
    }

    @Test("coming back connects the live updates again")
    func refreshResumesLive() async {
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let live = LiveChannel(
            socketToken: {
                asked.withLock { $0 += 1 }
                return .unavailable
            },
            connect: { _ in
                Issue.record("an unavailable answer never connects")
                return IdleConnection()
            },
            pause: { _ in },
            signOut: {}
        )
        let router = AppRouter(api: nil, live: live)
        let updates = await live.updates(of: .inbox)

        await waitUntil { asked.withLock { $0 } == 1 }
        await router.refresh()
        await waitUntil { asked.withLock { $0 } == 2 }
        // The channel runs only while someone listens.
        withExtendedLifetime(updates) {}

        #expect(asked.withLock { $0 } == 2)
    }

    // MARK: The push token on the way back to the front

    /// A router signed in on a device whose prompt is answered, with the
    /// launch's own look at iOS's permission over.
    private static func signedIn(
        _ authorizer: RecordingPushAuthorizing,
        api: (any StrideAPI)? = nil,
        store: (any SignInStoring)? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async -> AppRouter {
        let router = AppRouter(
            api: api,
            pushAuthorizer: authorizer,
            notifyPrompt: NotifyPromptState(answered: true),
            signInStore: store
        )
        router.follow(.shell)
        let launch: [RecordingPushAuthorizing.Step] = authorizer.current == .allowed ? [.check, .register] : [.check]
        await waitUntil(sourceLocation: sourceLocation) { authorizer.steps == launch }
        return router
    }

    @Test("coming back to the front with notifications newly allowed asks for the push token", arguments: [PushPermission.refused, .neverAsked])
    func comingBackAllowed(from before: PushPermission) async {
        let authorizer = RecordingPushAuthorizing(current: before, answer: before)
        let router = await Self.signedIn(authorizer)

        // The person allowed them in iOS Settings.
        authorizer.current = .allowed
        await router.cameToFront()

        #expect(authorizer.steps == [.check, .check, .register])
        #expect(router.sheet == nil)
    }

    @Test("coming back to the front reads the person again beside the push token")
    func comingBackRefreshes() async {
        let authorizer = RecordingPushAuthorizing(isGranted: true)
        let heard = HeardRequests()
        let router = await Self.signedIn(authorizer, api: heard.fixtures().client)
        #expect(heard.operations.isEmpty)

        await router.cameToFront()

        #expect(heard.operations.contains(Operations.GetMe.id))
        #expect(router.person != nil)
        #expect(authorizer.steps == [.check, .register, .check, .register])
    }

    @Test("coming back to the front with no allowance asks for nothing", arguments: [PushPermission.refused, .neverAsked])
    func comingBackNotAllowed(permission: PushPermission) async {
        let authorizer = RecordingPushAuthorizing(current: permission, answer: .allowed)
        let router = await Self.signedIn(authorizer)

        await router.cameToFront()

        // Neither the person nor the token, and the prompt stays closed.
        #expect(authorizer.steps == [.check, .check])
        #expect(router.sheet == nil)
    }

    @Test("coming back to the front at Sign in asks for nothing", arguments: [RootScreen.signIn, .waiting])
    func comingBackSignedOut(screen: RootScreen) async {
        let authorizer = RecordingPushAuthorizing(isGranted: true)
        let router = await Self.signedIn(authorizer)
        router.follow(screen)

        await router.cameToFront()

        #expect(authorizer.steps == [.check, .register])
    }

    @Test("coming back to the front before anybody signed in asks for nothing")
    func comingBackBeforeSignIn() async {
        let authorizer = RecordingPushAuthorizing(isGranted: true)
        let router = AppRouter(api: nil, pushAuthorizer: authorizer, notifyPrompt: NotifyPromptState(answered: true))

        await router.cameToFront()

        #expect(authorizer.steps.isEmpty)
    }

    @Test("coming back to the front with the prompt open leaves the token to its Turn on")
    func comingBackToThePrompt() async {
        let authorizer = RecordingPushAuthorizing(isGranted: true)
        let router = AppRouter(api: nil, pushAuthorizer: authorizer, notifyPrompt: NotifyPromptState())
        router.follow(.shell)

        await router.cameToFront()

        #expect(authorizer.steps.isEmpty)
        #expect(router.sheet == .notify)
    }

    @Test("a sign-out while iOS answers a way back asks for no push token")
    func comingBackThenSignedOut() async {
        let gate = RequestGate()
        let authorizer = RecordingPushAuthorizing(current: .refused, answer: .refused)
        let router = await Self.signedIn(authorizer)
        authorizer.current = .allowed
        authorizer.readGate = gate
        defer { gate.open() }

        let comingBack = Task { await router.cameToFront() }
        await gate.untilHeld()
        router.follow(.signIn)
        gate.open()
        await comingBack.value

        #expect(authorizer.steps == [.check, .check])
    }

    @Test("coming back to the front while signing out asks for no push token")
    func comingBackWhileSigningOut() async {
        let gate = RequestGate()
        let authorizer = RecordingPushAuthorizing(isGranted: true)
        let api = FixtureAPI(hold: { id in
            if id == Operations.SignOutCurrentDevice.id { await gate.wait() }
        }).client
        let router = await Self.signedIn(authorizer, api: api, store: MemorySignInStore(signedIn: true))
        defer { gate.open() }

        let signingOut = Task { await router.settingsModel().signOut() }
        await gate.untilHeld()
        await router.cameToFront()
        #expect(authorizer.steps == [.check, .register])
        gate.open()
        await signingOut.value
        // Cleared, and the app has not yet moved to Sign in.
        await router.cameToFront()

        #expect(authorizer.steps == [.check, .register, .unregister])
    }

    @Test("a sign-out that starts while iOS answers a way back asks for no push token")
    func signOutWhileComingBack() async {
        let gate = RequestGate()
        let authorizer = RecordingPushAuthorizing(current: .refused, answer: .refused)
        let router = await Self.signedIn(authorizer, store: MemorySignInStore(signedIn: true))
        authorizer.current = .allowed
        authorizer.readGate = gate
        defer { gate.open() }

        let comingBack = Task { await router.cameToFront() }
        await gate.untilHeld()
        await router.settingsModel().signOut()
        gate.open()
        await comingBack.value

        #expect(authorizer.steps == [.check, .check, .unregister])
    }

    @Test("coming back after a sign-out the Keychain refused asks for the push token again")
    func comingBackAfterRefusedSignOut() async {
        let authorizer = RecordingPushAuthorizing(isGranted: true)
        let router = await Self.signedIn(authorizer, store: RefusingSignInStore())
        await router.settingsModel().signOut()

        await router.cameToFront()

        #expect(authorizer.steps == [.check, .register, .unregister, .check, .register])
    }

    @Test("the next sign-in asks for the push token after a sign-out")
    func nextSignInAfterSignOut() async {
        let authorizer = RecordingPushAuthorizing(isGranted: true)
        let router = await Self.signedIn(authorizer, store: MemorySignInStore(signedIn: true))
        await router.settingsModel().signOut()
        router.follow(.signIn)

        router.follow(.shell)
        await waitUntil { authorizer.steps.suffix(3) == [.unregister, .check, .register] }

        #expect(authorizer.steps == [.check, .register, .unregister, .check, .register])
    }

    @Test("an answer that arrives after a sign-out asks for no push token", arguments: [false, true])
    func answerAfterSignOut(signsInAgain: Bool) async {
        let gate = RequestGate()
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        authorizer.askGate = gate
        let router = await Self.signedIn(authorizer)
        let model = router.settingsModel()
        await model.notificationAccess.read()
        defer { gate.open() }

        // The server ended the sign-in, so the app shows Sign in under
        // iOS's prompt, and perhaps the next person's shell.
        let asking = Task { await model.turnOnNotifications() }
        await gate.untilHeld()
        router.follow(.signIn)
        if signsInAgain {
            router.follow(.shell)
            await waitUntil { authorizer.steps.count(where: { $0 == .check }) == 3 }
        }
        gate.open()
        await asking.value
        // Kept: the models hold the router weakly.
        withExtendedLifetime(router) {}

        #expect(authorizer.steps.contains(.ask))
        #expect(authorizer.steps.contains(.register) == false)
    }

    @Test("a sign-out closes the live updates and drops their state")
    func signOutForgetsLive() async {
        let live = LiveChannel(
            socketToken: { .failed },
            connect: { _ in
                Issue.record("a failed answer never connects")
                return IdleConnection()
            },
            pause: { _ in try await Task.sleep(for: .seconds(3600)) },
            signOut: {}
        )
        let router = AppRouter(api: nil, live: live)
        let updates = await live.updates(of: .inbox)
        await Self.waitFor { await live.current == .waiting }

        router.follow(.signIn)

        await Self.waitFor { await live.isRunning == false }
        withExtendedLifetime(updates) {}
        #expect(await live.isRunning == false)
        #expect(await live.current == .idle)
    }

    @Test("a failed answer keeps what the shell shows")
    func failedRefreshKeepsState() async {
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let router = AppRouter(api: FixtureAPI(isOffline: { isOffline.withLock { $0 } }).client)
        await router.refresh()

        // The device goes offline and the app becomes active again.
        isOffline.withLock { $0 = true }
        await router.refresh()

        #expect(router.badge(for: .now) == 4)
        #expect(router.person == AgentAvatarContent(name: "Alex Example", isPerson: true))

        let unreachable: Set = [Operations.GetMe.id, Operations.ListMyDecisions.id]
        let offline = AppRouter(api: FixtureAPI(unreachable: unreachable).client)
        await offline.refresh()

        #expect(offline.badge(for: .now) == 0)
        #expect(offline.person == nil)
    }

    @Test("signing out from any tab clears the shell", arguments: AppTab.allCases)
    func signOutClears(tab: AppTab) async {
        let router = AppRouter(api: FixtureAPI().client)
        await router.refresh()
        router.select(tab)
        router.push(.task(TaskTarget(taskID: 1, boardID: 7)), on: tab)
        router.showSettings()

        router.follow(.signIn)

        #expect(router.selectedTab == .now)
        #expect(router.paths.isEmpty)
        #expect(router.sheet == nil)
        #expect(router.person == nil)
        #expect(router.badge(for: .now) == 0)
    }

    @Test("a refresh loads the Review queue, and a sign-out clears it")
    func refreshLoadsReviewQueue() async {
        let router = AppRouter(api: FixtureAPI().client)
        #expect(router.reviews.state == .loading)

        await router.refresh()
        #expect(router.reviews.rows.map(\.id) == ["review-4812", "review-4818", "review-4821"])

        router.follow(.signIn)
        #expect(router.reviews.rows.isEmpty)
        #expect(router.reviews.state == .loading)
    }

    @Test("an answer that set out before a sign-out is dropped")
    func lateAnswerDropped() async {
        let router = AppRouter(api: FixtureAPI().client)

        // The refresh runs until it waits on the server, then the sign-out
        // lands before the answers do.
        let refresh = Task { await router.refresh() }
        await Task.yield()
        router.follow(.signIn)
        await refresh.value

        #expect(router.person == nil)
        #expect(router.badge(for: .now) == 0)
    }

    @Test("the shell keeps its state while it is the screen")
    func shellKeepsState() async {
        let router = AppRouter(api: FixtureAPI().client)
        await router.refresh()
        router.select(.agents)

        router.follow(.shell)

        #expect(router.selectedTab == .agents)
        #expect(router.badge(for: .now) == 4)
    }

    @Test("Next opens the next review in the queue, wrapping round")
    func nextReview() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        await router.reviews.load()
        try #require(router.reviews.rows.compactMap(\.taskID) == [4812, 4818, 4821])

        router.push(.review(4812), on: .review)
        router.openNextReview(after: 4812, on: .review)
        #expect(router.paths[.review] == [.review(4818)])

        router.openNextReview(after: 4821, on: .review)
        #expect(router.paths[.review] == [.review(4818), .review(4812)])
    }

    @Test("Next on the last review left closes it")
    func nextReviewOnLast() async throws {
        let only = try JSONSerialization.data(withJSONObject: ["data": [[String: Any]]()])
        let router = AppRouter(api: FixtureAPI(replacing: [Operations.ListMyReviews.id: only]).client)
        await router.reviews.load()

        router.push(.review(4812), on: .review)
        router.openNextReview(after: 4812, on: .review)

        #expect(router.paths[.review].isEmpty)
    }

    /// The close already left the stack and the kept models empty, so they
    /// are preconditions; the sign-out is what forgets the empty queue, and
    /// the workspace then asks for a pick rather than showing either the
    /// decided review or an empty queue from the last sign-in.
    @Test("a sign-out after the workspace closed a decided review leaves no review")
    func signOutAfterTheDecidedReviewClosed() async throws {
        let queue = try ReviewQueueSwitch(holding: [4812])
        let api = FixtureAPI(answering: { id in queue.answer(id) })
        let router = AppRouter(api: api.client, approvals: StubApprovalSigning.match)
        await router.reviews.load()
        router.select(.review)
        router.selectReview(4812)
        let review = router.reviewModel(for: 4812, on: .review)
        await review.load()
        await review.approve(web: StubWebAuthenticator(outcome: .allow))
        try #require(review.isDecided)
        try queue.empty()
        await router.reviews.load()
        router.closeDecidedReviewIfQueueEmpty()
        try #require(router.reviewDetail == .empty)
        try #require(router.paths.isEmpty)
        try #require(router.screenModels.count == 0)

        router.follow(.signIn)

        #expect(router.reviews.state == .loading)
        #expect(router.reviewDetail == .pick)
        #expect(router.paths.isEmpty)
        #expect(router.closableDecidedReview == nil)
        #expect(router.screenModels.count == 0)
    }

    @Test("the corner buttons open New task and Settings")
    func cornerButtons() {
        let router = AppRouter(api: nil)

        router.showNewTask()
        #expect(router.sheet == .newTask)

        router.showSettings()
        #expect(router.sheet == .settings)
    }

    @Test("tab paths start empty and count as empty once every stack is popped")
    func tabPaths() {
        var paths = TabPaths()
        #expect(paths.isEmpty)
        #expect(AppTab.allCases.allSatisfy { paths[$0].isEmpty })

        paths[.agents] = [.task(TaskTarget(taskID: 1, boardID: 7))]
        #expect(paths.isEmpty == false)
        #expect(paths[.agents] == [.task(TaskTarget(taskID: 1, boardID: 7))])

        paths[.agents] = []
        #expect(paths.isEmpty)
    }

    @Test("every tab has its own title and symbol")
    func tabsDiffer() {
        #expect(Set(AppTab.allCases.map(\.systemImage)).count == AppTab.allCases.count)
        #expect(AppTab.allCases.map { $0.title.resolved(in: Locale(identifier: "en")) } == ["Now", "Review", "Boards", "Agents"])
        #expect(AppTab.allCases.map { $0.title.resolved(in: Locale(identifier: "de")) } == ["Jetzt", "Überprüfung", "Boards", "Agenten"])
    }

    /// Support's `waitUntil` for a condition that awaits.
    private static func waitFor(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async -> Bool) async {
        for _ in 0..<500 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(await condition(), "timed out", sourceLocation: sourceLocation)
    }
}

/// What a `-StrideStubOpenTask` state shows once loaded; nil where the
/// screen shows no task.
struct StubTaskExpectation: Sendable, CustomTestStringConvertible {
    let argument: String
    let state: TaskScreenState
    let isArchived: Bool?
    let hasMoreComments: Bool?
    let criteriaEmpty: Bool?

    var testDescription: String { argument }

    static let all = [
        StubTaskExpectation(argument: "top", state: .task, isArchived: false, hasMoreComments: false, criteriaEmpty: false),
        StubTaskExpectation(argument: "archived", state: .task, isArchived: true, hasMoreComments: true, criteriaEmpty: false),
        StubTaskExpectation(argument: "bare", state: .task, isArchived: false, hasMoreComments: false, criteriaEmpty: true),
        StubTaskExpectation(argument: "gone", state: .gone, isArchived: nil, hasMoreComments: nil, criteriaEmpty: nil),
    ]
}
