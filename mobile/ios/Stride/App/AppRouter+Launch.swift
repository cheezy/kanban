import Foundation
import StrideKit

extension AppRouter {
    /// The app's one client, or the fixtures in a debug build that signs in
    /// through the stub, which has no server to ask and keeps nothing in the
    /// cache, with boards across two workspaces, Personal and a shared one
    /// (`FixtureAPI.boardsAcrossWorkspaces`), a review too large for a phone
    /// when asked (`StubLargeReview`), or one a tablet may approve, no review
    /// at all, or one until it is decided (`StubReviewWorkspace`,
    /// `StubLastReviewQueue`), an agent in each state its pill can say
    /// (`StubAgents`), or idle agents not seen for a day (`StubOlderAgents`),
    /// a task to open once signed in (`StubOpenTask`), an empty column, a board
    /// that goes or a goal whose tasks a promote moves (`StubBoards`), a target
    /// to open in each of its states (`StubTarget`), a Targets list with a
    /// target that does not open (`StubTargets`), a goal to open in each of its
    /// states (`StubGoal`), the queue's first review, alone or with its Request
    /// changes sheet, empty or with a note kept from a notification
    /// (`StubOpenReview`), the Settings sheet once signed in
    /// (`StubOpenSettings`), the Goals list's filters, or every one empty
    /// (`StubGoals`), the New task sheet offline or with its title refused
    /// (`StubCapture`), the notifications prompt with each of iOS's
    /// answers, or answered with Not now (`StubNotify`), and the Settings
    /// sheet's failed, offline and plan states (`StubSettings`), its changes
    /// kept by a stand-in server (`SettingsFixtureServer`) and its Sign out
    /// clearing the stub's store, each review decision refused as needing a
    /// plan, refused with another 403 or answered 404 (`StubPlanRequired`),
    /// and a request for changes held on its way until the device turns and
    /// back (`StubHoldDecision`).
    static func atLaunch(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        api: (any StrideAPI)? = StrideApp.api,
        live: LiveChannel? = StrideApp.live,
        cache: Cache? = StrideApp.cache,
        store: AuthStore? = StrideApp.authStore
    ) -> AppRouter {
        #if DEBUG
        if StubSignIn(arguments: arguments) != nil {
            let task = StubOpenTask(arguments: arguments)
            let stubBoards = StubBoards(arguments: arguments)
            let target = StubTarget(arguments: arguments)
            let goal = StubGoal(arguments: arguments)
            let boards = (try? FixtureAPI.boardsAcrossWorkspaces) ?? [:]
            let replacements = boards
                .merging(StubLargeReview.replacements(arguments: arguments)) { _, replacement in replacement }
                .merging(StubReviewWorkspace.replacements(arguments: arguments)) { _, replacement in replacement }
                .merging(task?.replacements ?? [:]) { _, replacement in replacement }
                .merging(stubBoards?.replacements ?? [:]) { _, replacement in replacement }
                .merging(target?.replacements ?? [:]) { _, replacement in replacement }
                .merging(StubTargets(arguments: arguments)?.replacements ?? [:]) { _, replacement in replacement }
                .merging(goal?.replacements ?? [:]) { _, replacement in replacement }
                .merging(StubOlderAgents.replacements(arguments: arguments)) { _, replacement in replacement }
            let boardsAnswer = StubBoards.pathAnswer(arguments: arguments)
            let captureAnswer = StubCapture.pathAnswer(arguments: arguments)
            let targetAnswer = StubTarget.pathAnswer(arguments: arguments)
            let goalAnswer = StubGoal.pathAnswer(arguments: arguments)
            let goalsAnswer = StubGoals.pathAnswer(arguments: arguments)
            let notifyAnswer = StubNotify.pathAnswer(arguments: arguments)
            let settingsAnswer = StubSettings.pathAnswer(arguments: arguments)
            let planAnswer = StubPlanRequired.pathAnswer(arguments: arguments)
            let settings = (try? FixtureAPI.notificationSettings()).map(SettingsFixtureServer.init)
            let lastReview = StubReviewWorkspace.lastReviewQueue(arguments: arguments)
            let agents = StubAgents(arguments: arguments)
            let fixtures = FixtureAPI(
                replacing: replacements,
                statuses: task?.statuses ?? [:],
                unreachable: StubSettings.unreachable(arguments: arguments),
                answering: { id in settings?.answer(id) ?? lastReview?.answer(id) ?? agents?.answer(id) },
                answeringPath: { id, path in
                    boardsAnswer(id, path) ?? captureAnswer(id, path) ?? targetAnswer(id, path) ?? goalAnswer(id, path)
                        ?? goalsAnswer(id, path) ?? notifyAnswer(id, path) ?? settingsAnswer(id, path)
                        ?? planAnswer(id, path)
                },
                onRequest: { id, _, body in
                    settings?.receive(id, body: body)
                    lastReview?.receive(id)
                },
                hold: StubHoldDecision.hold(arguments: arguments)
            )
            let notify = StubNotify(arguments: arguments)
            let review = StubOpenReview(arguments: arguments)
            let push = PushRegistration(api: fixtures.client, environment: .sandbox, memory: InMemoryPushTokenMemory())
            let router = AppRouter(
                api: fixtures.client,
                agentsLive: agents,
                connectivity: StubSettings.isOffline(arguments: arguments)
                    ? .offline : StubCapture.connectivity(arguments: arguments),
                approvals: StubApprovalSigning(arguments: arguments),
                push: push,
                pushAuthorizer: StubPushAuthorizing(
                    permission: notify == nil ? .refused : .neverAsked,
                    answer: notify?.answer ?? .refused
                ) {
                    // A made-up token, which the fixtures take.
                    Task { await push.register(token: Data([0x5A, 0x7E, 0x00, 0x01])) }
                },
                notifyPrompt: NotifyPromptState(answered: notify?.showsPrompt != true),
                signInStore: StubSignIn.store,
                keptNotes: review?.keptNotes()
            )
            router.launchRoute = task.map { (.task($0.target), .boards) }
                ?? target.map { _ in (.target(StubTarget.targetID), .agents) }
                ?? goal.map { _ in (.goal(StubGoal.goalID), .agents) }
                ?? review.map { _ in (.review(StubOpenReview.taskID), .review) }
            router.launchRequestChanges = review?.opensRequestChanges ?? false
            router.launchSheet = StubOpenSettings.isRequested(in: arguments) ? .settings : nil
            return router
        }
        #endif

        return AppRouter(
            api: api,
            live: live,
            cache: cache,
            approvals: approvals(store: store, api: api),
            lastCaptureBoard: LastCaptureBoard(defaults: .standard),
            push: StrideApp.push,
            zone: StrideApp.zone,
            pushAuthorizer: SystemPushAuthorizing(),
            notifyPrompt: NotifyPromptState(defaults: .standard),
            signInStore: store,
            keptNotes: StrideApp.keptNotes,
            reloadWidgets: WidgetReload.decisions
        )
    }

    /// The device's signer, which has a new key made through the same sign-in
    /// the Sign in screen uses.
    private static func approvals(store: AuthStore?, api: (any StrideAPI)?) -> (any ApprovalSigning)? {
        guard let store, let api else { return nil }

        let services = SignInServices(
            store: store,
            api: api,
            keyMaker: SecureEnclaveKeyMaker(),
            device: .current(),
            zone: StrideApp.zone
        )
        return DeviceApprovalSigning(store: store, services: services)
    }
}

#if DEBUG
extension AppRouter {
    /// Shows the launch route and the launch sheet once, the first time the
    /// shell appears. A review route can also ask its model, the one its
    /// screen or the iPad's workspace will show, to open Request changes
    /// once it loads. The sheet never replaces one already open, as the
    /// notifications prompt.
    func showLaunchRoute() {
        if let launch = launchRoute {
            launchRoute = nil
            show(launch.route, on: launch.tab)
            if case .review(let taskID) = launch.route, launchRequestChanges {
                reviewModel(for: taskID, on: launch.tab).askForRequestChanges()
            }
            launchRequestChanges = false
        }
        if let launch = launchSheet {
            launchSheet = nil
            if sheet == nil { sheet = launch }
        }
    }
}
#endif
