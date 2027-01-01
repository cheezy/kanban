import StrideKit
import SwiftUI

/// The signed-in app: a tab bar in a compact width, and a sidebar in a regular
/// one (design 5.4), so an iPad in a narrow split view, Slide Over or a narrow
/// Stage Manager window gets the phone's tab bar. Beside the sidebar the
/// Agents tab is a list and a detail, with a task as a sheet over the detail,
/// and the Review tab is the queue beside the review workspace.
/// New task and the avatar sit in the top corner of Now on a phone; on an iPad
/// New task sits above the sidebar's rows, where every tab can reach it, and
/// the person's avatar is the sidebar's Settings row.
struct AppShell: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var columns = NavigationSplitViewVisibility.all

    @Bindable var router: AppRouter

    var body: some View {
        Group {
            switch ShellLayout(sizeClass: sizeClass) {
            case .tabs:
                tabs
            case .sidebar:
                sidebarLayout
            }
        }
        .tint(ColorToken.strideOrangeInk.color)
        .sheet(item: $router.sheet, content: sheet)
        // A review's Request changes sheet, here rather than on the review
        // screen, which a fold builds again (D492).
        .requestChangesSheet(router.changesPresenter)
        // A Now card's reply or hook attempt, here for the same reason: a
        // fold builds the Now screen again (W2974 review).
        .nowSheet(router.nowActions)
        // Initial too: a sign-in can finish, and show the shell, after the
        // person left the app.
        .onChange(of: scenePhase, initial: true) { router.sceneChanged(to: scenePhase) }
        .task(id: scenePhase) {
            if scenePhase == .active { await router.cameToFront() }
        }
        .task {
            await withDiscardingTaskGroup { group in
                group.addTask { await router.now.observe() }
                group.addTask { await router.reviews.observe() }
                group.addTask { await router.boards.observe() }
                group.addTask { await router.agents.observe() }
                group.addTask { await router.followDeviceZone() }
            }
        }
    }

    /// New task's sheet, Settings, or the notifications prompt.
    @ViewBuilder
    private func sheet(_ sheet: ShellSheet) -> some View {
        switch sheet {
        case .newTask:
            CaptureView(model: router.captureModel(), saved: router.captureSaved)
        case .settings:
            SettingsView(model: router.settingsModel())
        case .notify:
            NotifyPromptView(model: router.notifyPromptModel())
        }
    }

    private var tabs: some View {
        TabView(selection: selection) {
            ForEach(AppTab.allCases) { tab in
                stack(for: tab, showsCornerButtons: tab == .now)
                    .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                    .badge(router.badge(for: tab))
                    .tag(tab)
            }
        }
    }

    /// The Agents tab as three columns, every other tab as two. Status
    /// selection lives in the Agents tab's path, so it survives a change of
    /// width: the tab bar shows it as pushed screens.
    @ViewBuilder
    private var sidebarLayout: some View {
        if ShellLayout.sidebar.showsStatusColumns(on: router.selectedTab) {
            StatusSplitView {
                sidebar
            } list: {
                AgentsView(model: router.agents, open: router.selectStatus)
            } detail: {
                statusDetail
            }
        } else if ShellLayout.sidebar.showsReviewColumns(on: router.selectedTab) {
            StatusSplitView(listWidth: .reviewQueue) {
                sidebar
            } list: {
                ReviewQueueView(model: router.reviews, selectedID: router.reviewColumns.selection, select: router.selectReview)
            } detail: {
                reviewDetail
            }
        } else {
            NavigationSplitView(columnVisibility: $columns) {
                sidebar
            } detail: {
                // Once the sidebar is hidden, the button that brings it back
                // is in the detail column's bar, which shows only then.
                stack(for: router.selectedTab, showsCornerButtons: false)
                    .id(router.selectedTab)
                    .environment(\.showsDetailBar, ShellLayout.sidebar.showsDetailBar(columns))
            }
        }
    }

    private var sidebar: some View {
        ShellSidebar(content: router.sidebar, open: router.open) {
            ShellCornerButtons(router: router, showsAvatar: false)
        }
    }

    /// The target or goal picked in the list, the screens opened from it, and
    /// a task as a sheet over them.
    private var statusDetail: some View {
        NavigationStack(path: $router.statusColumns.detailPath) {
            Group {
                if let selection = router.statusColumns.selection {
                    destination(for: selection, on: .agents)
                } else {
                    StatusDetailPlaceholder()
                }
            }
            .navigationDestination(for: AppRoute.self) { route in
                destination(for: route, on: .agents)
            }
        }
        .sheet(item: $router.statusColumns.sheetTask) { target in
            TaskSheetView(model: router.taskModel(for: target))
                .id(target)
        }
    }

    /// The review picked in the queue, with its spec beside its diff, and
    /// the screens opened from it; a prompt to pick one until then.
    private var reviewDetail: some View {
        NavigationStack(path: $router.reviewColumns.detailPath) {
            Group {
                switch router.reviewDetail {
                case .review(let taskID):
                    // Keyed by the task, so Next, which picks another review,
                    // gets a new workspace rather than keeping this one's.
                    ReviewWorkspaceView(
                        model: router.reviewWorkspaceModel(for: taskID),
                        keys: router.reviewQueueKeys(for: taskID, on: .review)
                    ) {
                        router.openNextReview(after: taskID, on: .review)
                    }
                    .id(taskID)
                case .pick:
                    ReviewWorkspacePlaceholder(message: .reviewWorkspacePick, identifier: "review-workspace-pick")
                case .empty:
                    EmptyStateView(message: .reviewQueueEmpty, identifier: "review-workspace-empty")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(ColorToken.bg.color)
                }
            }
            .navigationDestination(for: AppRoute.self) { route in
                destination(for: route, on: .review)
            }
        }
        // Only the workspace beside the queue closes a review decided here
        // once the queue is empty; the phone's review screen, on the same
        // stack, keeps its toast and Next. `initial` closes one a fold into
        // the sidebar or a return to the Review tab finds already closable.
        .onChange(of: router.closableDecidedReview, initial: true) {
            router.closeDecidedReviewIfQueueEmpty()
        }
    }

    private func stack(for tab: AppTab, showsCornerButtons: Bool) -> some View {
        NavigationStack(path: $router.paths[tab]) {
            root(for: tab, showsCornerButtons: showsCornerButtons)
            .navigationDestination(for: AppRoute.self) { route in
                destination(for: route, on: tab)
            }
        }
    }

    /// The screen a route opens. The ones still to be built show the tab's
    /// title.
    @ViewBuilder
    private func destination(for route: AppRoute, on tab: AppTab) -> some View {
        switch route {
        case .review(let taskID):
            // Keyed by the task, so Next, which replaces this route with
            // another review at the same depth, gets a new model rather than
            // keeping this one's state.
            ReviewView(
                model: router.reviewModel(for: taskID, on: tab),
                keys: router.reviewQueueKeys(for: taskID, on: tab)
            ) {
                router.openNextReview(after: taskID, on: tab)
            }
            .id(taskID)
        case .reviewFile(let target):
            DiffView(model: router.diffModel(for: target, on: tab), keys: router.reviewFileKeys(for: target, on: tab))
        case .task(let target):
            // Keyed by the target, so another task at the same depth gets a
            // new model.
            TaskDetailView(model: router.taskModel(for: target))
                .id(target)
        case .target(let targetID):
            // Keyed by the target, so another target at the same depth gets
            // a new model.
            TargetView(model: router.targetModel(for: targetID)) {
                router.showGoals()
            }
            .id(targetID)
        case .goal(let goalID):
            // Keyed by the goal, so another goal at the same depth gets a
            // new model.
            GoalView(model: router.goalModel(for: goalID), open: { router.push($0, on: tab) }) {
                router.showGoals()
            }
            .id(goalID)
        default:
            TabRoot(tab: tab, isPushed: true)
        }
    }

    @ViewBuilder
    private func root(for tab: AppTab, showsCornerButtons: Bool) -> some View {
        switch tab {
        case .now:
            NowView(model: router.now, actions: router.nowActions, router: router, showsCornerButtons: showsCornerButtons)
        case .review:
            ReviewQueueView(model: router.reviews)
        case .boards:
            BoardsView(model: router.boards)
        case .agents:
            AgentsView(model: router.agents) { router.push($0, on: .agents) }
        }
    }

    /// The tab bar sets the selection again when the selected tab is tapped,
    /// which the router reads as going back to the tab's first screen.
    private var selection: Binding<AppTab> {
        Binding(get: { router.selectedTab }, set: { router.select($0) })
    }
}

#if DEBUG
#Preview("Light") {
    AppShell(router: AppRouter(api: FixtureAPI().client))
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    AppShell(router: AppRouter(api: FixtureAPI().client))
        .preferredColorScheme(.dark)
}
#endif
