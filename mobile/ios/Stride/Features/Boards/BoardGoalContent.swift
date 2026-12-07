import Foundation
import StrideKit

/// What a goal card in a board's column shows (W3033): the goal's identifier,
/// title and how many of its tasks are done, as the web board's goal card
/// does. The column page names only the goals of its own cards.
struct BoardGoalContent: Identifiable, Equatable, Sendable {
    let id: Int
    let identifier: String
    let title: String
    let done: Int
    let total: Int

    init(id: Int, identifier: String, title: String, done: Int, total: Int) {
        self.id = id
        self.identifier = identifier
        self.title = title
        self.done = done
        self.total = total
    }

    init(_ goal: Components.Schemas.MeColumnGoal) {
        self.init(id: goal.id, identifier: goal.identifier, title: goal.title, done: goal.done, total: goal.total)
    }

    /// The done of total the card shows: "2/7".
    func fraction(in locale: Locale) -> String {
        LocalizedStringResource.goalProgressFraction(done: done, count: total).resolved(in: locale)
    }

    /// What VoiceOver reads for the card, as one element: "Goal G88, Ship
    /// the Stride app, 2 of 7 done".
    func reading(in locale: Locale) -> String {
        let progress = LocalizedStringResource.progressDone(done: done, count: total).resolved(in: locale)
        return LocalizedStringResource.boardsGoalCard(identifier: identifier, title: title, progress: progress)
            .resolved(in: locale)
    }
}
