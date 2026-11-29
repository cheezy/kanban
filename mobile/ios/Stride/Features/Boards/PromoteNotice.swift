import Foundation
import StrideKit

/// What a promote to Ready did, or why it moved nothing. The server moves
/// every chosen task or none, so the only partial answer is a success where
/// some tasks were already in Ready.
enum PromoteNotice: Equatable, Sendable {
    /// `count` tasks moved; `alreadyReady` were in Ready and stayed put.
    case moved(count: Int, alreadyReady: Int)
    /// `count` of the chosen tasks are no longer work or defect tasks in
    /// Backlog, such as one moved by someone else.
    case notPromotable(count: Int)
    /// Someone moved a task at the same moment.
    case conflict
    /// The person may not change the board, or their plan does not allow it.
    case forbidden
    /// Ready's WIP limit has no room for them.
    case full
    case noReadyColumn
    /// The board, or a chosen task, is no longer one the person can reach.
    case gone
    case failed

    /// Reads a 422 refusal; `chosen` counts the tasks sent, for a refusal
    /// that names none.
    init(_ refusal: Components.Schemas.MePromoteRefusal, chosen: Int) {
        switch refusal.error.value1 {
        case .notPromotable:
            self = .notPromotable(count: refusal.taskIds?.count ?? chosen)
        case .wipLimitReached:
            self = .full
        case .noReadyColumn:
            self = .noReadyColumn
        case .updateFailed, nil:
            self = .failed
        }
    }

    /// Anything but a move is a problem the notice shows as one.
    var isProblem: Bool {
        if case .moved = self { return false }
        return true
    }

    /// "Moved 2 tasks to Ready. 1 was already in Ready." and the like.
    func text(in locale: Locale) -> LocalizedStringResource {
        switch self {
        case .moved(let count, let alreadyReady):
            moved(count, alreadyReady: alreadyReady, in: locale)
        case .notPromotable(let count):
            .boardsPromoteNotPromotable(count: count)
        case .conflict:
            .boardsPromoteConflict
        case .forbidden:
            .boardsPromoteForbidden
        case .full:
            .boardsPromoteFull
        case .noReadyColumn:
            .boardsPromoteNoReady
        case .gone:
            .boardsPromoteGone
        case .failed:
            .boardsPromoteFailed
        }
    }

    private func moved(_ count: Int, alreadyReady: Int, in locale: Locale) -> LocalizedStringResource {
        let already = LocalizedStringResource.boardsPromoteAlready(count: alreadyReady)
        guard alreadyReady > 0 else { return .boardsPromoteMoved(count: count) }
        guard count > 0 else { return already }

        return .boardsPromoteMovedAndAlready(
            moved: LocalizedStringResource.boardsPromoteMoved(count: count).resolved(in: locale),
            already: already.resolved(in: locale)
        )
    }
}
