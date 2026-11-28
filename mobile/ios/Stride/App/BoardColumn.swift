import Foundation
import StrideKit

/// A column of a board, by the name the API takes. The Boards tab shows one
/// at a time, behind its chip; Done is last and read-only.
enum BoardColumn: String, CaseIterable, Hashable, Identifiable, Sendable {
    case backlog = "Backlog"
    case ready = "Ready"
    case doing = "Doing"
    case review = "Review"
    case done = "Done"

    var id: Self { self }

    var label: LocalizedStringResource {
        switch self {
        case .backlog: .boardsColumnBacklog
        case .ready: .boardsColumnReady
        case .doing: .boardsColumnDoing
        case .review: .boardsColumnReview
        case .done: .boardsColumnDone
        }
    }

    /// "Nothing in Backlog.", for a column with no cards.
    func emptyMessage(in locale: Locale) -> LocalizedStringResource {
        .boardsColumnEmpty(column: label.resolved(in: locale))
    }

    /// Done shows its cards but is never a place to act from (design 6.9).
    var isReadOnly: Bool { self == .done }

    /// The column's live work and defect tasks, as the board list counts them.
    func count(in counts: Components.Schemas.MeBoardCounts) -> Int {
        switch self {
        case .backlog: counts.backlog
        case .ready: counts.ready
        case .doing: counts.doing
        case .review: counts.review
        case .done: counts.done
        }
    }
}
