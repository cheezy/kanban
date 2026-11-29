import Foundation
import StrideKit

/// One task of a goal, as its row on the Goal screen shows it: the
/// identifier, the title, the agent on it and how long it has been in its
/// column. A task in Review opens its review when the server says it is a
/// pending review the person can decide; every other task opens the
/// read-only task (design 6.18).
struct GoalTaskRow: Identifiable, Hashable, Sendable {
    let id: Int
    let identifier: String
    let title: String
    let agent: AgentAvatarContent?
    let column: BoardColumn
    /// When the task entered its column.
    let since: Date
    let route: AppRoute

    init(_ task: Components.Schemas.MeGoalTask, column: BoardColumn, boardID: Int) {
        id = task.id
        identifier = task.identifier
        title = task.title
        agent = task.agent.flatMap { $0.isEmpty ? nil : AgentAvatarContent(name: $0) }
        self.column = column
        since = task.inColumnSince
        route = Self.route(for: task, in: column, boardID: boardID)
    }

    /// The review only for a Review task that needs one and that the API
    /// says the person can review; the read-only task otherwise.
    private static func route(
        for task: Components.Schemas.MeGoalTask,
        in column: BoardColumn,
        boardID: Int
    ) -> AppRoute {
        if column == .review, task.needsReview, task.reviewable {
            return .review(task.id)
        }
        return .task(TaskTarget(taskID: task.id, boardID: boardID))
    }

    /// How long the task has been in its column at `now`, in its largest
    /// unit: "2h" when `width` is narrow, "2 hours" when it is wide.
    func age(at now: Date, in locale: Locale, width: Duration.UnitsFormatStyle.UnitWidth = .narrow) -> String {
        ElapsedTime.text(since: since, at: now, in: locale, width: width)
    }

    /// "In Doing for 2 hours", which VoiceOver reads for the short time.
    func ageReading(at now: Date, in locale: Locale) -> String {
        LocalizedStringResource.goalTaskInColumn(
            column: column.label.resolved(in: locale),
            time: age(at: now, in: locale, width: .wide)
        )
        .resolved(in: locale)
    }
}
