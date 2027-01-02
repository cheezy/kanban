import SwiftUI
import Testing

@testable import Stride

/// Which layout the shell takes for the window's width (design 5.4), and how
/// the Agents tab's selection carries across a change of width.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SplitLayoutTests {
    @Test("regular width shows the sidebar")
    func regularWidthShowsTheSidebar() {
        let layout = ShellLayout(sizeClass: .regular)

        #expect(layout == .sidebar)
        #expect(layout.showsStatusColumns(on: .agents))
    }

    @Test("narrow split view uses the tab bar", arguments: [UserInterfaceSizeClass.compact, nil])
    func narrowSplitViewUsesTheTabBar(sizeClass: UserInterfaceSizeClass?) {
        let layout = ShellLayout(sizeClass: sizeClass)

        #expect(layout == .tabs)
        #expect(AppTab.allCases.allSatisfy { layout.showsStatusColumns(on: $0) == false })
    }

    @Test("only the Agents tab shows status columns beside the sidebar", arguments: AppTab.allCases)
    func onlyAgentsShowsColumns(tab: AppTab) {
        #expect(ShellLayout.sidebar.showsStatusColumns(on: tab) == (tab == .agents))
    }

    @Test("selection survives a size change")
    func selectionSurvivesASizeChange() {
        let router = AppRouter(api: nil)
        let task = TaskTarget(taskID: 31, boardID: 7)
        router.select(.agents)
        router.selectStatus(.target(5))
        router.push(.goal(4790), on: .agents)
        router.push(.task(task), on: .agents)

        // Beside the sidebar: the target in the detail column, the goal
        // pushed in it, and the task as a sheet over it.
        let columns = router.statusColumns
        #expect(columns.selection == .target(5))
        #expect(columns.detailPath == [.goal(4790)])
        #expect(columns.sheetTask == task)

        // The router keeps no layout of its own: narrowed to the tab bar,
        // the same routes are the phone's pushes, on the same tab, and
        // `StatusColumnsTests.roundTrip` reads them back as these columns.
        #expect(router.paths[.agents] == [.target(5), .goal(4790), .task(task)])
        #expect(router.selectedTab == .agents)
    }

    /// The iPad's columns change the Agents stack through the router, as the
    /// task sheet's Close and the detail's Back do, so the phone's stack
    /// after a narrowing matches what the columns last showed.
    @Test("closing the sheet or going back in a column writes the Agents stack")
    func columnsWriteTheStack() {
        let router = AppRouter(api: nil)
        let task = TaskTarget(taskID: 31, boardID: 7)
        router.selectStatus(.target(5))
        router.push(.goal(4790), on: .agents)
        router.push(.task(task), on: .agents)

        router.statusColumns.sheetTask = nil
        #expect(router.paths[.agents] == [.target(5), .goal(4790)])

        router.statusColumns.detailPath.removeAll()
        #expect(router.paths[.agents] == [.target(5)])
    }

    @Test("an agent's task opens over what the detail column shows, and a second one in its place")
    func taskKeepsTheDetail() {
        let router = AppRouter(api: nil)
        let first = TaskTarget(taskID: 31, boardID: 7)
        let second = TaskTarget(taskID: 32, boardID: 7)
        router.selectStatus(.target(5))
        router.push(.goal(4790), on: .agents)

        router.selectStatus(.task(first))
        #expect(router.paths[.agents] == [.target(5), .goal(4790), .task(first)])

        router.selectStatus(.task(second))
        #expect(router.statusColumns.selection == .target(5))
        #expect(router.statusColumns.detailPath == [.goal(4790)])
        #expect(router.statusColumns.sheetTask == second)
    }

    @Test("an agent's task is the one screen over the list while nothing else is open")
    func taskOverTheList() {
        let router = AppRouter(api: nil)
        let task = TaskTarget(taskID: 31, boardID: 7)

        router.selectStatus(.task(task))

        #expect(router.paths[.agents] == [.task(task)])
        #expect(router.statusColumns.selection == nil)
        #expect(router.statusColumns.detailPath.isEmpty)
    }

    @Test("a pushed screen on the phone is the detail's stack on the iPad")
    func phonePushesFillTheDetail() {
        let router = AppRouter(api: nil)
        router.select(.agents)
        router.push(.goal(4790), on: .agents)
        router.push(.review(88), on: .agents)

        #expect(router.statusColumns.selection == .goal(4790))
        #expect(router.statusColumns.detailPath == [.review(88)])
        #expect(router.statusColumns.sheetTask == nil)
    }

    /// The two columns start at `.all` and never hold `.automatic`, which
    /// SwiftUI's equality reads as `.detailOnly`.
    @Test(
        "the first screen's bar shows only while the sidebar is hidden",
        arguments: [
            (NavigationSplitViewVisibility.all, false),
            (.doubleColumn, false),
            (.detailOnly, true),
        ]
    )
    func detailBar(columns: NavigationSplitViewVisibility, shows: Bool) {
        #expect(ShellLayout.sidebar.showsDetailBar(columns) == shows)
        #expect(ShellLayout.tabs.showsDetailBar(columns) == false)
    }

    @Test(
        "the Agents tab shows three columns lying down and two upright",
        arguments: [
            (CGSize(width: 1180, height: 820), NavigationSplitViewVisibility.all),
            (CGSize(width: 820, height: 1180), .doubleColumn),
            (CGSize(width: 1000, height: 1000), .doubleColumn),
        ]
    )
    func statusColumnsFollowTheShape(size: CGSize, columns: NavigationSplitViewVisibility) {
        #expect(ShellLayout.statusColumns(for: size) == columns)
    }

    /// The split view shows what it reports, so the out-of-date report is
    /// taken first and the shape follows in the next update.
    @Test("an out-of-date first report gives way to the window's shape")
    func setUpReportGivesWay() {
        var visibility = StatusColumnVisibility(shape: .doubleColumn)
        visibility.windowTook(.all)

        visibility.columns = .doubleColumn
        #expect(visibility.columns == .doubleColumn)
        #expect(visibility.needsShape)

        visibility.applyShape()
        #expect(visibility.columns == .all)
        #expect(visibility.needsShape == false)
    }

    @Test("a first report that matches the window's shape needs nothing")
    func matchingReportNeedsNothing() {
        var visibility = StatusColumnVisibility(shape: .all)

        visibility.columns = .all

        #expect(visibility.columns == .all)
        #expect(visibility.needsShape == false)
    }

    /// An iOS that reports nothing while setting the split view up sends the
    /// person's tap first; it is not the columns the split view started with.
    @Test("a first tap of the sidebar button stands")
    func firstTapStands() {
        var visibility = StatusColumnVisibility(shape: .all)

        visibility.columns = .doubleColumn

        #expect(visibility.columns == .doubleColumn)
        #expect(visibility.needsShape == false)
    }

    /// The later choice is the columns the split view started with, which a
    /// first report would have counted as out of date.
    @Test("after the first report the sidebar button's choice stands")
    func laterReportsStand() {
        var visibility = StatusColumnVisibility(shape: .doubleColumn)
        visibility.windowTook(.all)
        visibility.columns = .all

        visibility.columns = .doubleColumn

        #expect(visibility.columns == .doubleColumn)
        #expect(visibility.needsShape == false)
    }

    @Test("turning the iPad shows the columns its new shape asks for")
    func turningResetsTheColumns() {
        var visibility = StatusColumnVisibility(shape: .all)
        visibility.columns = .all
        visibility.columns = .detailOnly

        visibility.windowTook(.doubleColumn)

        #expect(visibility.columns == .doubleColumn)
    }

    @Test(
        "the status list's bar shows unless all three columns do",
        arguments: [
            (NavigationSplitViewVisibility.all, false),
            (.doubleColumn, true),
            (.detailOnly, true),
        ]
    )
    func listBar(columns: NavigationSplitViewVisibility, shows: Bool) {
        #expect(ShellLayout.sidebar.showsListBar(columns) == shows)
        #expect(ShellLayout.tabs.showsListBar(columns) == false)
    }
}
