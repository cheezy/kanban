extension AppRouter {
    /// The iPad sidebar's rows, from the selected tab, the Now badge, the
    /// person's boards and the board shown.
    var sidebar: SidebarContent {
        SidebarContent(
            selectedTab: selectedTab,
            nowCount: badge(for: .now),
            groups: boards.groups,
            selectedBoardID: boards.selectedBoardID,
            person: person ?? AgentAvatarContent(name: "", isPerson: true)
        )
    }

    /// The Agents tab's stack as the iPad's status columns. Setting it
    /// writes the stack back, so a phone and an iPad share one selection.
    var statusColumns: StatusColumns {
        get { StatusColumns(path: paths[.agents]) }
        set { paths[.agents] = newValue.path }
    }

    /// Opens what a sidebar row names.
    func open(_ item: SidebarItem) {
        switch item {
        case .tab(let tab): select(tab)
        case .board(let boardID): openBoard(boardID)
        case .settings: showSettings()
        }
    }
}
