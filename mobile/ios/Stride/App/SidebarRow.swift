/// One row of the iPad's sidebar, as the TabletReview artboard draws it.
enum SidebarRow: Identifiable, Equatable, Sendable {
    /// A tab, with the count its badge shows (zero shows none).
    case tab(AppTab, count: Int, isSelected: Bool)
    /// One of the person's boards, under Boards, by the name the server gave.
    case board(id: Int, name: String, isSelected: Bool)
    /// Settings, with the person's avatar.
    case settings(person: AgentAvatarContent)

    var id: SidebarItem {
        switch self {
        case .tab(let tab, _, _): .tab(tab)
        case .board(let id, _, _): .board(id)
        case .settings: .settings
        }
    }

    var isSelected: Bool {
        switch self {
        case .tab(_, _, let isSelected), .board(_, _, let isSelected): isSelected
        case .settings: false
        }
    }
}
