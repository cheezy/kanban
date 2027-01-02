import Foundation

/// The idle agents not seen for as long as the server lists one, which stand
/// under one line at the end of Working now.
struct OlderAgents: Equatable, Sendable {
    let rows: [AgentRow]
    /// The server's hours (`idle_hours`), never the app's own.
    let hours: Int

    /// "Show 2 not seen in 24 hours", open or closed.
    var line: LocalizedStringResource { .agentsNotSeen(count: rows.count, hours: String(hours)) }

    /// What VoiceOver says after the line: whether its list is open.
    static func value(isOpen: Bool) -> LocalizedStringResource {
        isOpen ? .agentsNotSeenExpanded : .agentsNotSeenCollapsed
    }

    /// The chevron before the line: down over an open list.
    static func chevron(isOpen: Bool) -> String {
        isOpen ? "chevron.down" : "chevron.right"
    }
}
