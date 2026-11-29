import Foundation
import StrideKit

/// What the Goal screen shows of one goal: a header that reads as the
/// goal's row on its target does, the agents who worked on it, the target
/// it is part of, and its tasks in five groups, in the web's order (Backlog,
/// Ready, Doing, Review, Done) whatever order the server sends them in.
struct GoalDetailContent: Hashable, Sendable {
    /// The identifier, title, board and progress, built as the Target
    /// screen's goal row is, so "4/9" matches that row.
    let header: TargetGoalRow
    let agents: [AgentAvatarContent]
    /// The target's name, when the goal has one.
    let target: String?
    let groups: [GoalTaskGroup]

    /// The design shows at most three avatars; the names line lists all.
    static let avatarLimit = 3

    init(_ detail: Components.Schemas.MeGoalDetail) {
        let goal = detail.goal
        header = TargetGoalRow(goal)
        agents = detail.agents.filter { !$0.isEmpty }.map { AgentAvatarContent(name: $0) }
        target = goal.target?.name
        groups = Self.groups(of: detail)
    }

    /// One group per column, in the web's order. A column the server leaves
    /// out shows empty, and a status the app does not know is dropped.
    private static func groups(of detail: Components.Schemas.MeGoalDetail) -> [GoalTaskGroup] {
        let boardID = detail.goal.board.id
        let byColumn = Dictionary(
            detail.groups.compactMap { group in column(of: group).map { ($0, group.tasks) } },
            uniquingKeysWith: { first, _ in first }
        )

        return BoardColumn.allCases.map { column in
            GoalTaskGroup(
                column: column,
                rows: (byColumn[column] ?? []).map { GoalTaskRow($0, column: column, boardID: boardID) },
                archivedDone: detail.archivedDone
            )
        }
    }

    private static func column(of group: Components.Schemas.MeGoalTaskGroup) -> BoardColumn? {
        let status = group.status.value1?.rawValue ?? group.status.value2
        return BoardColumn.allCases.first { $0.rawValue.lowercased() == status }
    }

    var identifier: String { header.card.identifier }

    /// "G88 · Mobile": the identifier, then the goal's board.
    var identifierLine: String { "\(header.card.identifier) · \(header.board)" }

    /// The first three avatars, as the design shows them.
    var avatars: [AgentAvatarContent] { Array(agents.prefix(Self.avatarLimit)) }

    /// "Claude, Codex and Cursor", in the locale's list style, or nil when no
    /// agent has worked on the goal.
    func agentNames(in locale: Locale) -> String? {
        guard !agents.isEmpty else { return nil }

        return agents.map(\.name).formatted(.list(type: .and, width: .standard).locale(locale))
    }

    /// "Part of 1.0 launch", or nil for a goal with no target.
    var partOf: LocalizedStringResource? {
        target.map { .goalPartOf(target: $0) }
    }
}
