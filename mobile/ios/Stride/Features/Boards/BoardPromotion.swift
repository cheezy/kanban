import Foundation
import Observation
import StrideKit

/// The Backlog cards and goals picked to move to Ready, the Review them
/// before Done switch and the promote itself (design 6.9, W3034). A picked
/// goal stands for all of its Backlog tasks, the ones on pages not loaded
/// yet included, so it goes to the server as one id in `goal_ids` and none
/// of its tasks is also picked on its own: picking it lets go of them, those
/// a reload no longer shows included, and a later page's task under it is
/// let go as the page arrives (`absorb(_:)`).
/// The server moves every chosen task or none of them, so after a refusal
/// the selection stays for another try; `BoardsModel` then asks for the
/// column again, and a card or goal no longer in it leaves the selection.
/// One promote runs at a time, and at most `limit` cards and goals together
/// are picked, as many ids as the API takes in one promote.
@MainActor
@Observable
final class BoardPromotion {
    /// The most ids one promote takes, `task_ids` and `goal_ids` together.
    static let limit = 100

    /// The chosen cards' ids, never a card on the loaded pages whose goal is
    /// chosen: one on a later page joins its goal when `absorb(_:)` sees it.
    private(set) var selected: Set<Int> = []
    /// The chosen goals' ids.
    private(set) var goals: Set<Int> = []
    /// Review them before Done: sets `needs_review` on every moved task.
    var needsReview = false
    private(set) var isPromoting = false
    /// What the last promote did, until it is closed or the column changes.
    private(set) var notice: PromoteNotice?

    /// Bumped by `reset()`, so a promote that set out before it is dropped.
    @ObservationIgnored private var generation = 0
    /// Each picked card's goal as the pages last showed it, so picking the
    /// goal lets go of a card on a page a reload no longer shows, and not of
    /// one a reload shows under another goal (W3034 review). Read only
    /// through `selected`, so an entry for a card let go since is harmless.
    @ObservationIgnored private var goalOfCard: [Int: Int] = [:]

    /// What Move counts: each picked card and each picked goal.
    var count: Int { selected.count + goals.count }

    var isEmpty: Bool { selected.isEmpty && goals.isEmpty }

    func isSelected(_ id: Int) -> Bool {
        selected.contains(id)
    }

    func isGoalSelected(_ id: Int) -> Bool {
        goals.contains(id)
    }

    /// The card's goal is picked, so the card moves with it.
    func isPickedWithGoal(_ goal: Int?) -> Bool {
        goal.map(goals.contains) ?? false
    }

    /// The card moves with the next promote, on its own or with its goal.
    func isPicked(_ id: Int, goal: Int?) -> Bool {
        isSelected(id) || isPickedWithGoal(goal)
    }

    /// A tap on the card's check would change it: no promote is on its way,
    /// its goal is not picked, and the card is picked or there is room for
    /// another.
    func canToggle(_ id: Int, goal: Int? = nil) -> Bool {
        !isPromoting && !isPickedWithGoal(goal) && (selected.contains(id) || count < Self.limit)
    }

    /// Picks a card or puts it back, when `canToggle(_:goal:)` allows it.
    func toggle(_ id: Int, goal: Int? = nil) {
        guard canToggle(id, goal: goal) else { return }

        guard selected.remove(id) == nil else { return }

        selected.insert(id)
        goalOfCard[id] = goal
    }

    /// A tap on the goal's check would change it: no promote is on its way,
    /// and the goal is picked or there is room for it once its picked
    /// tasks, `tasks` (its cards on the loaded pages) and any picked under it
    /// that the loaded pages no longer show, are let go.
    func canToggleGoal(_ id: Int, tasks: Set<Int>) -> Bool {
        !isPromoting && (goals.contains(id) || count - picked(under: id, tasks: tasks).count < Self.limit)
    }

    /// Picks a goal, letting go of its `tasks` picked on their own, or puts
    /// it back, when `canToggleGoal(_:tasks:)` allows it. A goal put back
    /// leaves its tasks unpicked.
    func toggleGoal(_ id: Int, tasks: Set<Int>) {
        guard canToggleGoal(id, tasks: tasks) else { return }

        if goals.remove(id) == nil {
            goals.insert(id)
            selected.subtract(picked(under: id, tasks: tasks))
        }
    }

    /// The cards picked on their own that move with goal `id`: `tasks`, and
    /// any picked under it that the loaded pages no longer show.
    private func picked(under id: Int, tasks: Set<Int>) -> Set<Int> {
        selected.filter { tasks.contains($0) || goalOfCard[$0] == id }
    }

    /// Lets go of each of `cards` picked on its own whose goal is picked, as
    /// a later page brings a task picked before its goal was, and notes the
    /// goal each picked card now shows under.
    func absorb(_ cards: [BoardCardContent]) {
        for card in cards where selected.contains(card.id) {
            goalOfCard[card.id] = card.parentID
        }
        let moving = cards.filter { isPickedWithGoal($0.parentID) }.map(\.id)
        guard !moving.isEmpty else { return }

        selected.subtract(moving)
    }

    /// Clears the selection and the switch, except while a promote is on its
    /// way.
    func clear() {
        guard !isPromoting else { return }

        selected = []
        goals = []
        goalOfCard = [:]
        needsReview = false
    }

    /// Keeps only the chosen cards and goals in `column` and `columnGoals`,
    /// every card and goal the column holds.
    func keep(only column: Set<Int>, goals columnGoals: Set<Int>) {
        selected.formIntersection(column)
        goals.formIntersection(columnGoals)
    }

    /// Lets go of chosen cards and goals that left the column.
    func drop(_ left: Set<Int>, goals leftGoals: Set<Int> = []) {
        selected.subtract(left)
        goals.subtract(leftGoals)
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
        goals = []
        goalOfCard = [:]
        needsReview = false
        notice = nil
    }

    /// Moves the chosen cards and goals to Ready on `boardID`, and says
    /// whether its answer is shown. Each list goes in `shown`'s or
    /// `shownGoals`' order, the column's, then the chosen ones the loaded
    /// pages lack, by id. A promote that moved the tasks clears the
    /// selection and the switch; one that moved nothing keeps them.
    func promote(shown: [Int], shownGoals: [Int], boardID: Int, using api: any StrideAPI) async -> Bool {
        guard !isEmpty, !isPromoting else { return false }

        let tasks = Self.ordered(selected, shown: shown)
        let goalIDs = Self.ordered(goals, shown: shownGoals)
        let asked = generation
        isPromoting = true
        notice = nil
        let answer = await Self.send(
            tasks: tasks,
            goals: goalIDs,
            needsReview: needsReview,
            boardID: boardID,
            using: api
        )
        isPromoting = false
        guard asked == generation else { return false }

        notice = answer
        if case .moved = answer {
            selected = []
            goals = []
            goalOfCard = [:]
            needsReview = false
        }
        return true
    }

    /// `chosen` in `shown`'s order, then the ones `shown` lacks, by id.
    private static func ordered(_ chosen: Set<Int>, shown: [Int]) -> [Int] {
        shown.filter(chosen.contains) + chosen.subtracting(shown).sorted()
    }

    private nonisolated static func send(
        tasks: [Int],
        goals: [Int],
        needsReview: Bool,
        boardID: Int,
        using api: any StrideAPI
    ) async -> PromoteNotice {
        let body = Components.Schemas.MePromoteRequest(
            taskIds: tasks.isEmpty ? nil : tasks,
            goalIds: goals.isEmpty ? nil : goals,
            needsReview: needsReview
        )
        let answer = try? await api.promoteMyBoardTasks(path: .init(id: boardID), body: .json(body))
        switch answer {
        case .ok(let response):
            guard let result = try? response.body.json.data else { return .failed }
            return .moved(count: result.promoted.count, alreadyReady: result.alreadyReady.count)
        case .unprocessableContent(let response):
            return refusal(try? response.body.json, chosen: tasks.count)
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

    /// Reads a 422: a promote refusal, or the goals coming to more than 100
    /// tasks (`goal_ids` in a validation error).
    private nonisolated static func refusal(
        _ body: Operations.PromoteMyBoardTasks.Output.UnprocessableContent.Body.JsonPayload?,
        chosen: Int
    ) -> PromoteNotice {
        switch body {
        case .MePromoteRefusal(let refusal):
            PromoteNotice(refusal, chosen: chosen)
        case .ValidationError(let invalid) where invalid.errors.additionalProperties["goal_ids"] != nil:
            .goalTooLarge
        default:
            .failed
        }
    }
}
