import SwiftUI

/// How the signed-in app is laid out for the window's width (design 5.4): the
/// phone's tab bar in a compact width, and a sidebar in a regular one. The
/// switch follows the width, not the device, so an iPad in a narrow split
/// view, Slide Over or a narrow Stage Manager window gets the tab bar.
enum ShellLayout: Equatable, Sendable {
    /// The tab bar: a compact width, or one the system has not told yet.
    case tabs
    /// The sidebar, with the Agents tab as a list and a detail.
    case sidebar

    /// Only a regular width gets the sidebar, so an unknown width gets the
    /// tab bar, which fits any width.
    init(sizeClass: UserInterfaceSizeClass?) {
        self = sizeClass == .regular ? .sidebar : .tabs
    }

    /// Whether `tab` shows as a list column and a detail column beside the
    /// sidebar: only the Agents tab, and only beside a sidebar.
    func showsStatusColumns(on tab: AppTab) -> Bool {
        self == .sidebar && tab == .agents
    }

    /// Whether `tab` shows as the review queue beside the review workspace,
    /// the spec beside the diff (design TabletReview): only the Review tab,
    /// and only beside a sidebar.
    func showsReviewColumns(on tab: AppTab) -> Bool {
        self == .sidebar && tab == .review
    }

    /// Whether a two-column tab's first screen shows its navigation bar:
    /// only while the sidebar is hidden, since the bar then holds the button
    /// that brings it back. Elsewhere the bar would sit over the screen's
    /// own title and its corner buttons.
    func showsDetailBar(_ columns: NavigationSplitViewVisibility) -> Bool {
        self == .sidebar && columns == .detailOnly
    }

    /// The columns the Agents tab shows for a window of `size`: all three
    /// when it is wider than tall, and the list and the detail when it is
    /// upright, with the sidebar folded behind the list's button, so each
    /// column keeps a readable width. `.automatic` would show the detail
    /// alone upright, and a split view left at `.doubleColumn` kept the
    /// sidebar hidden after the iPad turned on some runs and not others.
    static func statusColumns(for size: CGSize) -> NavigationSplitViewVisibility {
        size.width > size.height ? .all : .doubleColumn
    }

    /// Whether the status list column shows its navigation bar: whenever the
    /// sidebar is not beside it, since the button that brings the sidebar
    /// back is in that bar.
    func showsListBar(_ columns: NavigationSplitViewVisibility) -> Bool {
        self == .sidebar && columns != .all
    }
}
