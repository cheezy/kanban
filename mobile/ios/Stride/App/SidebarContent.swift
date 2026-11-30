/// The rows of the iPad's sidebar (the TabletReview artboard): Now, Review,
/// Boards with each of the person's boards under it and Agents, then, in a
/// group of its own at the end, Settings with the person's avatar.
struct SidebarContent: Equatable, Sendable {
    /// The tabs, with the boards under Boards.
    let rows: [SidebarRow]
    /// Settings, the last row.
    let settings: SidebarRow

    /// The boards come in the board picker's order, workspace by workspace,
    /// so each workspace's boards stay together; the picker keeps the
    /// workspaces' names. One row is selected: the board shown while the
    /// Boards tab is selected, or else the selected tab. Only Now has a
    /// count.
    init(
        selectedTab: AppTab,
        nowCount: Int,
        groups: [BoardGroup],
        selectedBoardID: Int?,
        person: AgentAvatarContent
    ) {
        let boards = groups.flatMap(\.boards)
        let shownBoard = selectedTab == .boards ? boards.first { $0.id == selectedBoardID }?.id : nil

        func tab(_ tab: AppTab) -> SidebarRow {
            .tab(
                tab,
                count: tab == .now ? nowCount : 0,
                isSelected: tab == selectedTab && shownBoard == nil
            )
        }

        rows = [tab(.now), tab(.review), tab(.boards)]
            + boards.map { .board(id: $0.id, name: $0.name, isSelected: $0.id == shownBoard) }
            + [tab(.agents)]
        settings = .settings(person: person)
    }
}
