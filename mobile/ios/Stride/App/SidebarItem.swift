/// What a row of the iPad's sidebar opens: a tab, one board on the Boards
/// tab, or Settings.
enum SidebarItem: Hashable, Sendable {
    case tab(AppTab)
    case board(Int)
    case settings
}
