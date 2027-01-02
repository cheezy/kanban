import Foundation
import StrideKit

/// One goal of a target, as its row on the Target screen shows it: the goal
/// card's identifier, title, progress and counts, the goal's board, and a
/// pill for a failed hook or a completed goal. It opens the goal's Goal
/// status screen.
struct TargetGoalRow: Identifiable, Hashable, Sendable {
    let id: Int
    let card: GoalCardContent
    let board: String
    /// The server says the goal is completed.
    let isDone: Bool

    init(_ goal: Components.Schemas.MeGoal) {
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
            waitingOnYou: goal.waitingOnYou,
            hookFailed: goal.hookFailed
        )
        board = goal.board.name
        isDone = Self.isDone(goal.status.value1?.rawValue ?? goal.status.value2)
    }

    /// Whether a goal's status is completed. Every other status, one this
    /// build does not know too, is an open goal, as the server's Open filter
    /// has it.
    static func isDone(_ status: String?) -> Bool { status == "completed" }

    var route: AppRoute { .goal(id) }

    /// The pill at the end of the title line: a failed hook first, as the
    /// design puts it, then Done. Nil shows the done fraction instead.
    var badge: (label: LocalizedStringResource, tone: StatusTone)? {
        if card.hookFailed { return (GoalCardPill.hookFailed.label, GoalCardPill.hookFailed.tone) }
        if isDone { return (.goalDone, .done) }
        return nil
    }

    /// "1 waiting on you · 2 in progress" under the bar, or nil when neither
    /// is above none. The failed hook is the badge, so it is not repeated.
    func note(in locale: Locale) -> String? {
        let parts = card.pills
            .filter { $0 != .hookFailed }
            .map { $0.label.resolved(in: locale) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "4/9", which the bar reads in full to VoiceOver.
    func fraction(in locale: Locale) -> String {
        LocalizedStringResource.goalProgressFraction(done: card.progress.done, count: card.progress.total)
            .resolved(in: locale)
    }
}
