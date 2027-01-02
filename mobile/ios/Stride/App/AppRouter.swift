import Foundation
import Observation
import StrideKit

/// Where the shell is: the selected tab, each tab's stack of pushed screens,
/// the sheet a corner button opened, the avatar's name, the Now screen's
/// decisions, whose waiting count is the Now badge, and the Review queue.
@MainActor
@Observable
final class AppRouter {
    private(set) var selectedTab: AppTab = .now

    /// Each tab's stack, kept while another tab is selected. A screen that
    /// leaves its stack drops the model `screenModels` kept for it.
    var paths = TabPaths() {
        didSet { screenModels.keep(paths) }
    }

    /// The review and file screens' models, kept across a fold.
    @ObservationIgnored private(set) var screenModels = ScreenModels()

    var sheet: ShellSheet?

    /// The Request changes sheet every review opens through, which the shell
    /// shows outside the layout switch, so a fold keeps it open (D492).
    let changesPresenter = RequestChangesPresenter()

    /// The Request changes sheet shown, which the shell presents through
    /// `changesPresenter`; only a review opens one.
    var changesSheet: RequestChangesModel? { changesPresenter.sheet }

    /// The signed-in person, for the avatar. Nil until `/api/me` answers.
    private(set) var person: AgentAvatarContent?

    /// The Now screen's decisions, whose waiting count is the Now badge.
    let now: NowModel

    /// The Now cards' buttons, with their sheets and notices.
    let nowActions: NowActions

    /// The Review tab's queue of pending reviews.
    let reviews: ReviewQueueModel

    /// The Boards tab: every board the person can see, one column at a time.
    let boards: BoardsModel

    /// The Agents tab: the person's agents, the open goals they work on and
    /// the goals whose after-goal step failed, and their targets.
    let agents: AgentsModel

    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let cache: Cache?
    @ObservationIgnored private let connectivity: Connectivity
    /// Signs approvals; nil where the device cannot approve.
    @ObservationIgnored private let approvals: (any ApprovalSigning)?
    /// The board the last new task was saved to, forgotten at sign-out.
    @ObservationIgnored private let lastCaptureBoard: LastCaptureBoard

    /// Sends the device's push token; forgotten at sign-out.
    @ObservationIgnored private let push: PushRegistration?
    /// Sends the device's time zone when it changed; forgotten at sign-out.
    @ObservationIgnored private let zone: DeviceZone?
    /// iOS's notification permission and push token.
    @ObservationIgnored private let pushAuthorizer: (any PushAuthorizing)?
    /// Whether the notifications prompt was answered on this device.
    @ObservationIgnored private let notifyPrompt: NotifyPromptState
    /// The Keychain's sign-in, which Sign out of this device clears.
    @ObservationIgnored private let signInStore: (any SignInStoring)?
    /// The notes typed on review notifications that were not sent.
    @ObservationIgnored let keptNotes: KeptReviewNotes?

    /// The live updates, which connect again each time the app comes back.
    @ObservationIgnored private let live: LiveChannel?

    /// Bumped by every sign-out, so an answer that set out before one is dropped.
    @ObservationIgnored private var session = 0
    /// The shell is the screen, so somebody is signed in.
    @ObservationIgnored private var showsShell = false
    /// The app is in the background: from `sceneChanged(to:)` to
    /// `cameToFront()`.
    @ObservationIgnored var isInTheBack = false
    /// Settings' Sign out is on its way, and the shell still shows.
    @ObservationIgnored private var isSigningOut = false

    #if DEBUG
    /// A screen a debug build shows the first time the shell appears
    /// (`StubOpenTask`, `StubTarget`, `StubGoal` or `StubOpenReview`): one
    /// pushed at launch would be cleared when the Sign in screen shows.
    @ObservationIgnored var launchRoute: (route: AppRoute, tab: AppTab)?
    /// A sheet a debug build shows the first time the shell appears
    /// (`StubOpenSettings`).
    @ObservationIgnored var launchSheet: ShellSheet?
    /// Whether the launch route's review opens its Request changes sheet on
    /// its first load that can take changes (`StubOpenReview.changes` and
    /// `.kept`).
    @ObservationIgnored var launchRequestChanges = false
    #endif

    init(
        api: (any StrideAPI)?,
        live: LiveChannel? = nil,
        agentsLive: (any LiveUpdating)? = nil,
        cache: Cache? = nil,
        connectivity: Connectivity = .system,
        approvals: (any ApprovalSigning)? = nil,
        lastCaptureBoard: LastCaptureBoard? = nil,
        push: PushRegistration? = nil,
        zone: DeviceZone? = nil,
        pushAuthorizer: (any PushAuthorizing)? = nil,
        notifyPrompt: NotifyPromptState? = nil,
        signInStore: (any SignInStoring)? = nil,
        keptNotes: KeptReviewNotes? = nil,
        reloadWidgets: @escaping @Sendable () -> Void = {}
    ) {
        self.api = api
        self.signInStore = signInStore
        self.keptNotes = keptNotes
        self.push = push
        self.zone = zone
        self.pushAuthorizer = pushAuthorizer
        // Unless told otherwise, a router has had its prompt answered, so
        // only the app and the tests that ask for it show the prompt.
        self.notifyPrompt = notifyPrompt ?? NotifyPromptState(answered: true)
        self.approvals = approvals
        self.lastCaptureBoard = lastCaptureBoard ?? LastCaptureBoard()
        self.live = live
        self.cache = cache
        self.connectivity = connectivity
        now = NowModel(api: api, cache: cache, live: live, connectivity: connectivity, reloadWidgets: reloadWidgets)
        nowActions = NowActions(api: api, now: now)
        reviews = ReviewQueueModel(api: api, cache: cache, live: live, connectivity: connectivity)
        boards = BoardsModel(api: api, cache: cache, connectivity: connectivity)
        // A stub with no socket sends the agents' updates itself (`StubAgents`).
        agents = AgentsModel(api: api, cache: cache, live: agentsLive ?? live, connectivity: connectivity)
    }

    /// The model for one review's screen on `tab`, which reads the same API
    /// and cache as the queue. The screen keeps it while the review is on
    /// the tab's stack, so a fold keeps a Request changes draft. One opened
    /// in the background, as when the server answers a notification's route
    /// after the person left, is read again at the front like the rest.
    func reviewModel(for taskID: Int, on tab: AppTab) -> ReviewModel {
        screenModels.review(taskID, on: tab, in: paths) {
            let flow = api.flatMap { api in approvals.map { ApproveFlow(api: api, signer: $0) } }
            let review = ReviewModel(
                taskID: taskID,
                api: api,
                cache: cache,
                connectivity: connectivity,
                approvals: flow,
                presenter: changesPresenter,
                keptNotes: keptNotes
            )
            if isInTheBack { review.wentToTheBack() }
            return review
        }
    }

    /// After an approval on `tab`: replaces the review `taskID` with the next
    /// one in the queue, after it and round to the start, or goes back when it
    /// was the last. The queue is fetched again, since it left it.
    func openNextReview(after taskID: Int, on tab: AppTab) {
        let ids = reviews.rows.compactMap(\.taskID)
        let start = ids.firstIndex(of: taskID).map { $0 + 1 } ?? 0
        let next = (ids[start...] + ids[..<start]).first { $0 != taskID }

        replaceReview(taskID, with: next, on: tab)
        Task { await reviews.load() }
    }

    /// Puts the review `next`, or nothing, in place of the review `taskID`
    /// when that is the top of `tab`'s stack, in one change of the stack,
    /// which drops the models kept for the review it takes away; when
    /// another route is on top, `next` is pushed over it and nothing goes.
    func replaceReview(_ taskID: Int, with next: Int?, on tab: AppTab) {
        var path = paths[tab]
        if path.last == .review(taskID) { path.removeLast() }
        if let next { path.append(.review(next)) }
        paths[tab] = path
    }

    /// The iPad review workspace's model for `taskID`: the review screen's
    /// own model, so a change of width keeps a Request changes draft, and the
    /// files it shows beside the spec, on the same API and cache. The
    /// workspace keeps it while the review is selected (W2817).
    func reviewWorkspaceModel(for taskID: Int) -> ReviewWorkspaceModel {
        let review = reviewModel(for: taskID, on: .review)
        let (api, cache, connectivity) = (api, cache, connectivity)
        return screenModels.workspace(taskID, in: paths) {
            ReviewWorkspaceModel(review: review) { target in
                DiffModel(target: target, api: api, cache: cache, connectivity: connectivity)
            }
        }
    }

    /// The model for one read-only task's screen, on the same API and cache.
    func taskModel(for target: TaskTarget) -> TaskDetailModel {
        TaskDetailModel(target: target, api: api, cache: cache, connectivity: connectivity)
    }

    /// The model for one target's screen, on the same API and cache.
    func targetModel(for targetID: Int) -> TargetModel {
        TargetModel(targetID: targetID, api: api, cache: cache, connectivity: connectivity)
    }

    /// The model for one goal's screen, on the same API and cache.
    func goalModel(for goalID: Int) -> GoalModel {
        GoalModel(goalID: goalID, api: api, cache: cache, connectivity: connectivity)
    }

    /// Opens the Goals side of the Agents tab from its first screen, for a
    /// target the server will not show the person, or a goal that is gone.
    func showGoals() {
        show(.goals)
    }

    /// Opens the Targets side of the Agents tab from its first screen, for a
    /// link to a target the person does not own.
    func showTargets() {
        show(.targets)
    }

    private func show(_ side: AgentsSide) {
        selectedTab = .agents
        paths[.agents] = []
        agents.side = side
    }

    /// The model for one review file's screen on `tab`, on the same API and
    /// cache. The screen keeps it while the file is on the tab's stack, so a
    /// fold keeps the file it paged to.
    func diffModel(for target: ReviewFileTarget, on tab: AppTab) -> DiffModel {
        screenModels.file(target, on: tab, in: paths) {
            DiffModel(target: target, api: api, cache: cache, connectivity: connectivity)
        }
    }

    /// The model for the New task sheet, on the same API and cache, which
    /// opens on the board last saved to.
    func captureModel() -> CaptureModel {
        CaptureModel(api: api, cache: cache, connectivity: connectivity, lastBoard: lastCaptureBoard)
    }

    /// After a task was saved: the Boards tab asks for its counts again.
    func captureSaved() {
        let boards = boards
        Task { await boards.load() }
    }

    // MARK: Tabs

    /// Selects `tab`. Selecting the tab already selected takes it back to its
    /// first screen, as a second tap on a tab does on iOS; the other tabs keep
    /// their stacks.
    func select(_ tab: AppTab) {
        if tab == selectedTab {
            paths[tab] = []
        } else {
            selectedTab = tab
        }
    }

    /// Opens what was picked in the Agents tab's list. A target or goal takes
    /// the place of what was open: on a phone it is pushed over the list, and
    /// on an iPad it fills the detail column beside it. An agent's task is
    /// pushed on a phone too, and on an iPad shows as the sheet over the
    /// detail column, which keeps what it showed.
    func selectStatus(_ route: AppRoute) {
        if case .task(let target) = route {
            statusColumns.sheetTask = target
        } else {
            paths[.agents] = [route]
        }
    }

    /// Opens `boardID` on the Boards tab's first screen, on the column it
    /// shows when it is the board already shown, or else on Backlog.
    func openBoard(_ boardID: Int) {
        selectedTab = .boards
        paths[.boards] = []
        let column = boardID == boards.selectedBoardID ? boards.column : .backlog
        guard boards.select(boardID: boardID, column: column) else { return }

        let boards = boards
        Task { await boards.loadSelected() }
    }

    /// Pushes `route` onto `tab`'s stack without leaving the selected tab.
    func push(_ route: AppRoute, on tab: AppTab) {
        paths[tab].append(route)
    }

    /// Opens `route` on `tab` from its first screen, as a deep link does. A
    /// board opens on the Boards tab's own first screen, which shows one
    /// board at a time, rather than on a screen pushed after it. A board id
    /// that is not a number names no board, so the tab stays as it was.
    func show(_ route: AppRoute, on tab: AppTab) {
        selectedTab = tab
        if tab == .boards, case .board(let id, let column) = route {
            paths[tab] = []
            guard let boardID = Int(id), boards.select(boardID: boardID, column: column ?? .backlog) else { return }

            let boards = boards
            Task { await boards.loadSelected() }
        } else {
            paths[tab] = [route]
        }
    }

    /// The count a tab's badge shows, where zero hides it. Only Now has one.
    func badge(for tab: AppTab) -> Int {
        tab == .now ? now.summary.waiting : 0
    }

    // MARK: Corner buttons

    /// Follows a Now card's action: pushes or opens its screen, and returns
    /// the address of a web page for the caller to open.
    func open(_ destination: NowDestination) -> URL? {
        switch destination {
        case .push(let route):
            push(route, on: .now)
            return nil
        case .show(let route, let tab):
            show(route, on: tab)
            return nil
        case .web(let url):
            return url
        }
    }

    // MARK: Routes

    /// Opens what a push, a widget tap or a link asked for, once the server
    /// has said whether it still applies, and returns the address of a web
    /// page for the caller to open. Nothing opens when a sign-out came
    /// first or the caller was cancelled.
    func open(_ route: Route) async -> URL? {
        let asked = session
        let destination = await RouteResolver(api: api).destination(for: route)
        guard asked == session, !Task.isCancelled else { return nil }

        let page = open(destination: destination)
        openKeptNote(of: route, at: destination)
        return page
    }

    /// Opens `destination` from its tab's first screen. A corner button's
    /// sheet closes so the screen shows, except New task, which keeps the
    /// person's draft. A review's Request changes sheet closes too, or it
    /// would stay over the new screen, or over none once the review leaves
    /// its stack, unless it is still sending, when its Cancel is off too, so
    /// its answer is not lost. The presenter holds its review while it
    /// shows, so the review closes it when the changes land, and a refusal
    /// shows in the sheet with Send and Cancel working. A Now card's reply
    /// or hook attempt, which the shell presents too, closes the same way,
    /// and a reply on its way stays until the server answers.
    func open(destination: RouteDestination) -> URL? {
        if sheet != .newTask { sheet = nil }
        if changesSheet?.isSending != true { closeChangesSheet() }
        if nowActions.sheet?.isSending != true { nowActions.sheet = nil }
        switch destination {
        case .now(let cardID):
            selectedTab = .now
            paths[.now] = []
            now.focus(on: cardID)
            // The list may not hold the card yet when the push came while
            // the app was away.
            if let cardID, !now.cards.contains(where: { $0.id == cardID }) {
                let now = now
                Task { await now.load() }
            }
        case .screen(let route, let tab):
            show(route, on: tab)
        case .tab(let tab):
            selectedTab = tab
            paths[tab] = []
        case .agents(let side):
            show(side)
        case .web(let url):
            return StrideWeb.onWeb(url)
        }
        return nil
    }

    func showNewTask() {
        sheet = .newTask
    }

    func showSettings() {
        sheet = .settings
    }

    /// The model for the Settings sheet, whose Sign out clears the push
    /// token, revokes the device and wipes the cache, the kept review notes
    /// and the Keychain, and whose Turn on notifications asks for no push token
    /// once one starts.
    func settingsModel() -> SettingsModel {
        SettingsModel(
            api: api,
            cache: cache,
            connectivity: connectivity,
            signOut: DeviceSignOut(
                api: api,
                push: push,
                authorizer: pushAuthorizer,
                cache: cache,
                store: signInStore,
                keptNotes: keptNotes
            ),
            notificationAccess: NotificationAccess(authorizer: pushAuthorizer, isSignedIn: sessionCheck()),
            signingOut: { [weak self] in self?.isSigningOut = $0 }
        )
    }

    // MARK: Notifications

    /// The model for the notifications prompt, which closes the prompt once
    /// it is answered, unless a sign-out came first.
    func notifyPromptModel() -> NotifyPromptModel {
        let isSignedIn = sessionCheck()
        return NotifyPromptModel(
            api: api,
            authorizer: pushAuthorizer,
            state: notifyPrompt,
            done: { [weak self] in
                guard let self, isSignedIn(), sheet == .notify else { return }

                sheet = nil
            },
            isSignedIn: isSignedIn
        )
    }

    /// Whether the session open now still is, and no sign-out is on its way,
    /// for an answer that may arrive after one.
    private func sessionCheck() -> @MainActor () -> Bool {
        let asked = session
        return { [weak self] in
            guard let self else { return false }

            return session == asked && isSigningOut == false
        }
    }

    /// Once the shell shows: the prompt, the first time on this device, and
    /// otherwise the push token.
    private func askForNotifications() {
        if notifyPrompt.isAnswered {
            Task { await requestPushToken() }
        } else {
            sheet = .notify
        }
    }

    /// Asks iOS for the push token when notifications are allowed, never the
    /// person: at every launch, as Apple asks, and when the app comes back
    /// to the front, since they may have allowed them in iOS Settings.
    /// `PushRegistration` sends it only when it has changed. Until the
    /// prompt is answered, its own Turn on asks instead, and a sign-out on
    /// its way asks for none, which would undo it.
    private func requestPushToken() async {
        let isSignedIn = sessionCheck()
        guard showsShell, isSignedIn(), notifyPrompt.isAnswered, let pushAuthorizer else { return }
        guard await pushAuthorizer.permission() == .allowed, isSignedIn() else { return }

        pushAuthorizer.registerForRemoteNotifications()
    }

    // MARK: Signing in and out

    /// Keeps the shell only while the shell is the screen. Any other screen
    /// clears everything the person saw, so a sign-out leaves nothing behind.
    func follow(_ screen: RootScreen) {
        showsShell = screen == .shell
        guard showsShell == false else {
            askForNotifications()
            #if DEBUG
            showLaunchRoute()
            #endif
            return
        }

        session += 1
        isSigningOut = false
        selectedTab = .now
        paths = TabPaths()
        sheet = nil
        closeChangesSheet()
        person = nil
        now.forget()
        nowActions.forget()
        reviews.forget()
        boards.forget()
        agents.forget()
        lastCaptureBoard.forget()
        // The live channels drop the last person's state too, and the next
        // sign-in, a new device on the server, sends the push token again
        // and its own time zone.
        let (live, push, zone) = (live, push, zone)
        Task {
            await live?.forget()
            await push?.forget()
            await zone?.forget()
        }
    }

    /// The app is at the front with the shell on screen: the reviews open when
    /// it went to the back, the push token, the device's time zone when it
    /// changed, and everything `refresh()` reads, which waits for none of them.
    func cameToFront() async {
        isInTheBack = false
        for review in openReviews { review.cameToTheFront() }
        async let token: Void = requestPushToken()
        async let changedZone: Void = tellDeviceZone()
        await refresh()
        await token
        await changedZone
    }

    /// Tells the server the device's time zone when it changed, while
    /// somebody is signed in and no sign-out is on its way. Once the server
    /// took it, the targets are read again: it works out their statuses and
    /// estimates in that zone, and a list asked for beside the send could
    /// still be in the old one.
    private func tellDeviceZone() async {
        let isSignedIn = sessionCheck()
        guard showsShell, isSignedIn() else { return }
        guard await zone?.tell() == true, isSignedIn() else { return }

        await agents.targets.load()
    }

    /// Tells the server the device's time zone each time the connection is
    /// there, the first time included, for as long as the shell shows, so a
    /// zone that changed or failed to go out while offline reaches it.
    func followDeviceZone() async {
        for await state in connectivity.states() where state == .online {
            await tellDeviceZone()
        }
    }

    /// Asks the server for the person's name, how much waits on them, the
    /// reviews in their queue, their boards, their agents, targets and goals, and
    /// connects the live updates again so each channel sends its full state. A
    /// failed answer leaves what the shell already shows.
    func refresh() async {
        await live?.resume()
        guard let api else { return }

        let asked = session
        async let me = Self.person(using: api)
        async let queue: Void = reviews.load()
        async let boardList: Void = boards.load()
        async let roster: Void = agents.load()
        async let targetList: Void = agents.targets.load()
        async let goalList: Void = agents.goalList.load()
        await now.load()
        await queue
        await boardList
        await roster
        await targetList
        await goalList
        let person = await me
        guard asked == session else { return }

        if let person { self.person = person }
    }

    private nonisolated static func person(using api: any StrideAPI) async -> AgentAvatarContent? {
        guard
            case .ok(let response) = try? await api.getMe(),
            let me = try? response.body.json.data
        else { return nil }

        return AgentAvatarContent(name: me.user.displayName, isPerson: true)
    }

}
