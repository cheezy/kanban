import Foundation
import StrideKit

/// The three filters of the Goals list, in the order its bar shows them:
/// the goals still open (the default), the done ones, and the open ones
/// outside every target.
enum GoalsFilter: String, CaseIterable, Identifiable, Sendable {
    case open
    case done
    case noTarget

    var id: Self { self }

    var label: LocalizedStringResource {
        switch self {
        case .open: .goalsFilterOpen
        case .done: .goalDone
        case .noTarget: .goalsNoTarget
        }
    }

    /// The filter as `GET /api/me/goals` names it.
    var query: Operations.ListMyGoals.Input.Query.FilterPayload {
        switch self {
        case .open: .open
        case .done: .done
        case .noTarget: .noTarget
        }
    }

    /// How many goals the filter matches, from any page's counts.
    func count(in counts: Components.Schemas.MeGoalFilterCounts) -> Int {
        switch self {
        case .open: counts.open
        case .done: counts.done
        case .noTarget: counts.noTarget
        }
    }
}
