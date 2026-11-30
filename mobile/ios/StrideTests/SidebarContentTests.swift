import Testing

@testable import Stride

/// The iPad sidebar's rows, and what a row opens.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SidebarContentTests {
    private static let person = AgentAvatarContent(name: "Ada Lovelace", isPerson: true)
    private static let groups = [
        BoardGroup(kind: .workspace(id: 1, name: "Engineering"), boards: [.init(id: 7, name: "Mobile"), .init(id: 8, name: "Web")]),
        BoardGroup(kind: .personal, boards: [.init(id: 9, name: "Mobile")]),
    ]

    private static func content(
        selectedTab: AppTab = .now,
        nowCount: Int = 0,
        groups: [BoardGroup] = groups,
        selectedBoardID: Int? = nil
    ) -> SidebarContent {
        SidebarContent(
            selectedTab: selectedTab,
            nowCount: nowCount,
            groups: groups,
            selectedBoardID: selectedBoardID,
            person: person
        )
    }

    @Test("lists the tabs with each board under Boards, then Settings")
    func rowOrder() {
        let content = Self.content()

        #expect(content.rows.map(\.id) == [
            .tab(.now), .tab(.review), .tab(.boards), .board(7), .board(8), .board(9), .tab(.agents),
        ])
        #expect(content.settings == .settings(person: Self.person))
    }

    @Test("boards of the same name keep their own rows")
    func sameNamedBoards() {
        let boards = Self.content().rows.compactMap { row -> String? in
            if case .board(_, let name, _) = row { name } else { nil }
        }

        #expect(boards == ["Mobile", "Web", "Mobile"])
    }

    @Test("with no boards, Agents follows Boards")
    func noBoards() {
        #expect(Self.content(groups: []).rows.map(\.id) == [.tab(.now), .tab(.review), .tab(.boards), .tab(.agents)])
    }

    @Test("only Now has a count", arguments: [0, 4])
    func onlyNowCounts(count: Int) {
        let counts = Self.content(nowCount: count).rows.compactMap { row -> Int? in
            if case .tab(_, let count, _) = row { count } else { nil }
        }

        #expect(counts == [count, 0, 0, 0])
    }

    @Test("the selected tab's row is selected", arguments: AppTab.allCases)
    func selectedTab(tab: AppTab) {
        let selected = Self.content(selectedTab: tab).rows.filter(\.isSelected).map(\.id)

        #expect(selected == [.tab(tab)])
    }

    @Test("on Boards the board shown is selected in place of the tab")
    func shownBoardSelected() {
        let selected = Self.content(selectedTab: .boards, selectedBoardID: 8).rows.filter(\.isSelected).map(\.id)

        #expect(selected == [.board(8)])
    }

    @Test("a board shown on another tab, or one not listed, selects only the tab")
    func boardNotShown() {
        let elsewhere = Self.content(selectedTab: .agents, selectedBoardID: 8).rows.filter(\.isSelected).map(\.id)
        let unlisted = Self.content(selectedTab: .boards, selectedBoardID: 99).rows.filter(\.isSelected).map(\.id)

        #expect(elsewhere == [.tab(.agents)])
        #expect(unlisted == [.tab(.boards)])
    }

    // MARK: Opening a row

    @Test("a tab row selects the tab")
    func openTab() {
        let router = AppRouter(api: nil)

        router.open(.tab(.review))

        #expect(router.selectedTab == .review)
    }

    @Test("a board row opens the board on Backlog from the Boards tab's first screen")
    func openBoard() {
        let router = AppRouter(api: nil)
        router.push(.task(TaskTarget(taskID: 1, boardID: 7)), on: .boards)

        router.open(.board(8))

        #expect(router.selectedTab == .boards)
        #expect(router.paths[.boards].isEmpty)
        #expect(router.boards.selectedBoardID == 8)
        #expect(router.boards.column == .backlog)
    }

    @Test("the board already shown keeps its column")
    func openShownBoard() {
        let router = AppRouter(api: nil)
        router.show(.board("7", column: .doing), on: .boards)

        router.open(.board(7))
        #expect(router.boards.column == .doing)

        router.open(.board(8))
        #expect(router.boards.column == .backlog)
    }

    @Test("the Settings row opens Settings")
    func openSettings() {
        let router = AppRouter(api: nil)

        router.open(.settings)

        #expect(router.sheet == .settings)
    }

    @Test("a pick in the status list replaces what the detail showed")
    func listPickReplacesDetail() {
        let router = AppRouter(api: nil)
        router.selectStatus(.target(5))
        router.push(.goal(4790), on: .agents)
        router.push(.task(TaskTarget(taskID: 31, boardID: 7)), on: .agents)

        router.selectStatus(.goal(12))

        #expect(router.statusColumns == StatusColumns(path: [.goal(12)]))
    }

    @Test("a link to a goal lands as the status selection")
    func linkLandsAsSelection() {
        let router = AppRouter(api: nil)

        router.show(.goal(4790), on: .agents)

        #expect(router.selectedTab == .agents)
        #expect(router.statusColumns.selection == .goal(4790))
    }

    @Test("signing out clears the status selection")
    func signOutClears() {
        let router = AppRouter(api: nil)
        router.selectStatus(.target(5))
        router.push(.task(TaskTarget(taskID: 31, boardID: 7)), on: .agents)

        router.follow(.signIn)

        #expect(router.statusColumns == StatusColumns(path: []))
    }
}
