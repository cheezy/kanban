import Foundation

/// A column's cards as the Boards tab shows them (W3033): each goal with
/// tasks on the loaded pages heads them as one section at the place of its
/// first task, its tasks under it in their column order, and a task with no
/// goal, or whose goal the pages did not name, stays alone in its place.
/// It is built again from every card and goal the pages brought, so a later
/// page's task joins its goal's section rather than heading a second one.
struct BoardColumnSections: Equatable, Sendable {
    struct Section: Identifiable, Equatable, Sendable {
        enum ID: Hashable, Sendable {
            case goal(Int)
            case task(Int)
        }

        let id: ID
        /// The goal heading the section, or nil for a task with no goal.
        let goal: BoardGoalContent?
        fileprivate(set) var tasks: [BoardCardContent]

        /// A goal's tasks sit indented under its card.
        var indentsTasks: Bool { goal != nil }
    }

    /// One row of the column's list, as the view draws it: a goal's card, or
    /// a task's card and whether it sits under a goal.
    enum Row: Identifiable, Equatable, Sendable {
        case goal(BoardGoalContent)
        case task(BoardCardContent, underGoal: Bool)

        /// How far a goal's tasks sit in from its card.
        static let goalTaskIndent: Double = 16

        var id: Section.ID {
            switch self {
            case .goal(let goal): .goal(goal.id)
            case .task(let card, _): .task(card.id)
            }
        }

        /// The task's card, or nil for a goal's card.
        var card: BoardCardContent? {
            switch self {
            case .task(let card, _): card
            case .goal: nil
            }
        }

        /// How far the row sits in from the column's edge.
        var indent: Double {
            switch self {
            case .task(_, underGoal: true): Self.goalTaskIndent
            case .goal, .task: 0
            }
        }
    }

    let sections: [Section]

    /// The sections as one list of rows: each goal's card, then its tasks.
    let rows: [Row]

    /// Groups `cards`, in their column order, under the `goals` that name
    /// them. A goal named twice, as two pages can, keeps the later page's
    /// counts; a goal with no card on the pages heads nothing.
    init(cards: [BoardCardContent], goals: [BoardGoalContent]) {
        let goalsByID = Dictionary(goals.map { ($0.id, $0) }, uniquingKeysWith: { _, later in later })
        var sections: [Section] = []
        var sectionOfGoal: [Int: Int] = [:]

        for card in cards {
            guard let goalID = card.parentID, let goal = goalsByID[goalID] else {
                sections.append(Section(id: .task(card.id), goal: nil, tasks: [card]))
                continue
            }

            if let index = sectionOfGoal[goalID] {
                sections[index].tasks.append(card)
            } else {
                sectionOfGoal[goalID] = sections.count
                sections.append(Section(id: .goal(goalID), goal: goal, tasks: [card]))
            }
        }

        self.sections = sections
        rows = sections.flatMap { section in
            let goal = section.goal.map { [Row.goal($0)] } ?? []
            return goal + section.tasks.map { Row.task($0, underGoal: section.indentsTasks) }
        }
    }

    /// The ids of the goals heading a section, in the column's order: the
    /// goals the column shows a card for.
    var goalIDs: [Int] {
        sections.compactMap(\.goal?.id)
    }

    /// The ids of `goalID`'s cards on the loaded pages.
    func taskIDs(of goalID: Int) -> Set<Int> {
        Set(sections.first { $0.id == .goal(goalID) }?.tasks.map(\.id) ?? [])
    }
}
