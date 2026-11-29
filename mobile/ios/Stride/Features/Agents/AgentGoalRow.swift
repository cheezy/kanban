import Foundation
import StrideKit

/// An open goal an agent works on now, as its card shows it, and the id its
/// Goal status screen opens by.
struct AgentGoalRow: Identifiable, Hashable, Sendable {
    let id: Int
    let card: GoalCardContent

    init(_ goal: Components.Schemas.MeAgentGoal) {
        id = goal.id
        let counts = goal.counts
        card = GoalCardContent(
            identifier: goal.identifier,
            title: goal.title,
            progress: ProgressCounts(
                total: counts.total,
                done: counts.completed,
                review: counts.review,
                doing: counts.doing,
                blocked: counts.blocked
            ),
            // A task in Review waits on a person's review.
            waitingOnYou: counts.review,
            hookFailed: goal.hookFailed
        )
    }

    var route: AppRoute { .goal(id) }
}
