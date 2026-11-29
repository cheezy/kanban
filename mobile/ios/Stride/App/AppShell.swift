import StrideKit
import SwiftUI

/// The signed-in app: a tab bar in a compact width, and a sidebar in a regular
/// one, so an iPad in a narrow split view gets the phone's tab bar. New task
/// and the avatar sit in the top corner of Now on a phone, and above the
/// sidebar's tabs on an iPad, where every tab can reach them.
struct AppShell: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var columns = NavigationSplitViewVisibility.all

    @Bindable var router: AppRouter

    var body: some View {
        Group {
            // Only a regular width gets the sidebar; a compact or unknown
            // width gets the tabs.
            if sizeClass == .regular {
                sidebar
            } else {
                tabs
            }
        }
        .tint(ColorToken.strideOrangeInk.color)
        .sheet(item: $router.sheet, content: sheet)
        .task(id: scenePhase) {
            if scenePhase == .active { await router.refresh() }
        }
        .task {
            await withDiscardingTaskGroup { group in
                group.addTask { await router.now.observe() }
                group.addTask { await router.reviews.observe() }
                group.addTask { await router.boards.observe() }
                group.addTask { await router.agents.observe() }
            }
        }
    }

    /// New task's own sheet, the notifications prompt, or the corner sheet
    /// still to be built.
    @ViewBuilder
    private func sheet(_ sheet: ShellSheet) -> some View {
        switch sheet {
        case .newTask:
            CaptureView(model: router.captureModel(), saved: router.captureSaved)
        case .settings:
            ShellSheetView(sheet: sheet)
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

    private var sidebar: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(AppTab.allCases, rowContent: sidebarRow)
            .safeAreaInset(edge: .top) {
                ShellCornerButtons(router: router)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 16)
            }
            .navigationTitle(Text(.signInTitle))
        } detail: {
            // Once the sidebar is hidden, the button that brings it back is in
            // the detail column's bar, which shows only then.
            stack(for: router.selectedTab, showsCornerButtons: false)
                .id(router.selectedTab)
                .environment(\.showsDetailBar, columns == .detailOnly)
        }
    }

    /// A sidebar row is a button that draws its own selection, as the design
    /// does: stride-orange-ink on stride-orange-soft, which reaches 4.5:1 in
    /// both themes. The list's own selection fills the row with the tint and
    /// draws white text on it when the sidebar has focus, which fails in dark,
    /// where the tint is light. The count is a pill of ink on surface, and
    /// VoiceOver reads it as the tab's value, as it reads a badge, rather than
    /// as an element after it.
    private func sidebarRow(_ tab: AppTab) -> some View {
        let count = router.badge(for: tab)
        let isSelected = tab == router.selectedTab
        return Button {
            router.select(tab)
        } label: {
            HStack {
                Label(tab.title, systemImage: tab.systemImage)
                    .accessibilityIdentifier("sidebar-tab-title")
                Spacer()
                if count > 0 {
                    Text(count, format: .number)
                        .textStyle(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(ColorToken.ink.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(ColorToken.surface.color, in: Capsule())
                        .accessibilityHidden(true)
                        .accessibilityIdentifier("sidebar-count")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle((isSelected ? ColorToken.strideOrangeInk : ColorToken.ink).color)
        .listRowBackground(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.lg)
                .fill(isSelected ? ColorToken.strideOrangeSoft.color : .clear)
                .padding(.horizontal, 10)
        )
        .accessibilityValue(count > 0 ? Text(count, format: .number) : Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("sidebar-tab")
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
            ReviewView(model: router.reviewModel(for: taskID)) {
                router.openNextReview(after: taskID, on: tab)
            }
            .id(taskID)
        case .reviewFile(let target):
            DiffView(model: router.diffModel(for: target))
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
            GoalView(model: router.goalModel(for: goalID)) {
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
            AgentsView(model: router.agents)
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
