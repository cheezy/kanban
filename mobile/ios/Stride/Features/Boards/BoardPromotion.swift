import Foundation
import Observation
import StrideKit

/// The Backlog cards picked to move to Ready, the Review them before Done
/// switch and the promote itself (design 6.9). The server moves every chosen
/// task or none of them, so after a refusal the selection stays for another
/// try; `BoardsModel` then asks for the column again, and a card no longer in
/// it leaves the selection. One promote runs at a time, and at most `limit`
/// cards are picked, as many as the API takes in one promote.
@MainActor
@Observable
final class BoardPromotion {
    /// The most task ids one promote takes (`task_ids`' `maxItems`).
    static let limit = 100

    /// The chosen cards' ids.
    private(set) var selected: Set<Int> = []
    /// Review them before Done: sets `needs_review` on every moved task.
    var needsReview = false
    private(set) var isPromoting = false
    /// What the last promote did, until it is closed or the column changes.
    private(set) var notice: PromoteNotice?

    /// Bumped by `reset()`, so a promote that set out before it is dropped.
    @ObservationIgnored private var generation = 0

    var count: Int { selected.count }

    func isSelected(_ id: Int) -> Bool {
        selected.contains(id)
    }

    /// A tap on the card's check would change it: no promote is on its way,
    /// and the card is picked or there is room for another.
    func canToggle(_ id: Int) -> Bool {
        !isPromoting && (selected.contains(id) || selected.count < Self.limit)
    }

    /// Picks a card or puts it back, when `canToggle(_:)` allows it.
    func toggle(_ id: Int) {
        guard canToggle(id) else { return }

        if selected.remove(id) == nil { selected.insert(id) }
    }

    /// Clears the selection and the switch, except while a promote is on its
    /// way.
    func clear() {
        guard !isPromoting else { return }

        selected = []
        needsReview = false
    }

    /// Keeps only the chosen cards in `column`, every card the column holds.
    func keep(only column: Set<Int>) {
        selected.formIntersection(column)
    }

    /// Lets go of chosen cards that left the column.
    func drop(_ left: Set<Int>) {
        selected.subtract(left)
    }

    func dismissNotice() {
        notice = nil
    }

    /// Drops everything, for another board or column or a sign-out. A promote
    /// on its way is forgotten: its answer is not shown. It still counts as
    /// on its way until that answer comes, so no other promote starts while
    /// the server may still be moving its tasks.
    func reset() {
        generation += 1
        selected = []
        needsReview = false
        notice = nil
    }

    /// Moves `ids`, the chosen cards in the column's order, to Ready on
    /// `boardID`, and says whether its answer is shown. A promote that moved
    /// the tasks clears the selection and the switch; one that moved nothing
    /// keeps them.
    func promote(_ ids: [Int], boardID: Int, using api: any StrideAPI) async -> Bool {
        guard !ids.isEmpty, !isPromoting else { return false }

        let asked = generation
        isPromoting = true
        notice = nil
        let answer = await Self.send(ids, needsReview: needsReview, boardID: boardID, using: api)
        isPromoting = false
        guard asked == generation else { return false }

        notice = answer
        if case .moved = answer {
            selected = []
            needsReview = false
        }
        return true
    }

    private nonisolated static func send(
        _ ids: [Int],
        needsReview: Bool,
        boardID: Int,
        using api: any StrideAPI
    ) async -> PromoteNotice {
        let answer = try? await api.promoteMyBoardTasks(
            path: .init(id: boardID),
            body: .json(.init(taskIds: ids, needsReview: needsReview))
        )
        switch answer {
        case .ok(let response):
            guard let result = try? response.body.json.data else { return .failed }
            return .moved(count: result.promoted.count, alreadyReady: result.alreadyReady.count)
        case .unprocessableContent(let response):
            guard case .MePromoteRefusal(let refusal)? = try? response.body.json else { return .failed }
            return PromoteNotice(refusal, chosen: ids.count)
        case .conflict:
            return .conflict
        case .forbidden:
            return .forbidden
        case .notFound:
            return .gone
        default:
            return .failed
        }
    }
}
