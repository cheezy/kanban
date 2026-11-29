import Foundation
import StrideKit

/// One column of a goal's tasks on the Goal screen: its name, dot and count,
/// then its rows, or the line that says it has none. Done ends with how many
/// of the goal's done tasks are archived, which stay on the web.
struct GoalTaskGroup: Identifiable, Hashable, Sendable {
    let column: BoardColumn
    let rows: [GoalTaskRow]
    /// The goal's archived done tasks, only on Done and only above none.
    let archivedCount: Int?

    var id: BoardColumn { column }

    init(column: BoardColumn, rows: [GoalTaskRow], archivedDone: Int = 0) {
        self.column = column
        self.rows = rows
        archivedCount = column == .done && archivedDone > 0 ? archivedDone : nil
    }

    var showsEmpty: Bool { rows.isEmpty }

    /// "goal-group-review", which the UI tests find the group by.
    var identifier: String { "goal-group-\(column.rawValue.lowercased())" }

    /// The colour of the group's dot, the column's status colour.
    var tone: StatusTone {
        switch column {
        case .backlog: .backlog
        case .ready: .ready
        case .doing: .doing
        case .review: .review
        case .done: .done
        }
    }

    /// How many tasks the group shows, in the locale's digits.
    func count(in locale: Locale) -> String {
        rows.count.formatted(.number.locale(locale))
    }

    /// "2 archived" under Done, or nil.
    var archivedLine: LocalizedStringResource? {
        archivedCount.map { .goalArchivedCount(count: $0) }
    }
}
