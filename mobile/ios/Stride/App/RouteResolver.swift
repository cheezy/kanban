import Foundation
import StrideKit

/// Checks a route against the server before it opens, for the rows of design
/// section 6.20 whose screen can stop applying: a review already decided, a
/// Now card already cleared, a target the person does not own, and a link to
/// a task, a goal or a board the app cannot show. When a check cannot reach
/// the server, the route opens its screen unchecked, which shows its own
/// offline or error state.
struct RouteResolver: Sendable {
    let api: (any StrideAPI)?

    func destination(for route: Route) async -> RouteDestination {
        switch route {
        case .now(let card):
            return await now(card)
        case .review(let target, let source):
            return await review(target, from: source)
        case .task(let target, let source):
            return await task(target, from: source)
        case .goal(let goalID, let boardID):
            return await goal(goalID, boardID: boardID)
        case .target(let targetID, let otherwise):
            return await target(targetID, otherwise: otherwise)
        case .reviewQueue:
            return .tab(.review)
        case .board(let boardID):
            return await board(boardID)
        case .agents:
            return .agents(.agents)
        case .web(let url):
            return .web(url)
        }
    }

    // MARK: Now

    /// Now on the card while it waits; once it has cleared, the task for a
    /// released or expired claim and the goal for a failed goal hook.
    private func now(_ card: Route.NowCardRef?) async -> RouteDestination {
        guard let card, let api else { return .now(focus: nil) }

        switch await Self.decisions(using: api) {
        case .found(let cards):
            if let match = cards.first(where: { $0.kind == card.kind && $0.taskID == card.taskID }) {
                return .now(focus: match.id)
            }
            return cleared(card)
        case .missing, .outsidePlan, .failed:
            return .now(focus: nil)
        }
    }

    private func cleared(_ card: Route.NowCardRef) -> RouteDestination {
        if card.kind == .hookFailed { return .screen(.goal(card.taskID), on: .agents) }
        guard let boardID = card.boardID else { return .now(focus: nil) }

        return Self.taskScreen(TaskTarget(taskID: card.taskID, boardID: boardID))
    }

    // MARK: Tasks

    /// The review while it is pending. A push's review that is not opens the
    /// task saying it was already decided; a link's opens the task as its
    /// other links do, and on the web when its board's plan does not include
    /// the app.
    private func review(_ target: TaskTarget, from source: Route.Source) async -> RouteDestination {
        guard let api else { return Self.reviewScreen(target) }

        switch await Self.review(target.taskID, using: api) {
        case .found, .failed:
            return Self.reviewScreen(target)
        case .outsidePlan:
            return source == .link ? Self.taskOnWeb(target) : Self.reviewScreen(target)
        case .missing:
            guard source == .link else {
                var decided = target
                decided.alreadyDecided = true
                return Self.taskScreen(decided)
            }
            return await task(target, from: .link)
        }
    }

    /// The task. A link's task that is archived, gone, or on a board whose
    /// plan does not include the app (403) opens on the web, where its board
    /// shows it; a push's opens in the app, whose task screen says so itself.
    private func task(_ target: TaskTarget, from source: Route.Source) async -> RouteDestination {
        guard source == .link, let api else { return Self.taskScreen(target) }

        switch await Self.task(target.taskID, using: api) {
        case .found(let archived):
            return archived ? Self.taskOnWeb(target) : Self.taskScreen(target)
        case .missing, .outsidePlan:
            return Self.taskOnWeb(target)
        case .failed:
            return Self.taskScreen(target)
        }
    }

    private static func taskOnWeb(_ target: TaskTarget) -> RouteDestination {
        .web(StrideWeb.task(boardID: target.boardID, taskID: target.taskID))
    }

    private static func reviewScreen(_ target: TaskTarget) -> RouteDestination {
        .screen(.review(target.taskID), on: .review)
    }

    private static func taskScreen(_ target: TaskTarget) -> RouteDestination {
        .screen(.task(target), on: .boards)
    }

    // MARK: Goals, targets and boards

    /// The goal. A link's goal the person cannot see, or on a board whose
    /// plan does not include the app (403), opens on the web; a push names
    /// no board, and its goal screen says when it is gone.
    private func goal(_ goalID: Int, boardID: Int?) async -> RouteDestination {
        let screen = RouteDestination.screen(.goal(goalID), on: .agents)
        guard let boardID, let api else { return screen }

        switch await Self.goal(goalID, using: api) {
        case .found, .failed:
            return screen
        case .missing, .outsidePlan:
            return .web(StrideWeb.goal(boardID: boardID, goalID: goalID))
        }
    }

    /// The target for anyone who may view it, its owner or a read-only
    /// viewer, and for anyone else (a 404) `otherwise`.
    private func target(_ targetID: Int, otherwise: AgentsSide) async -> RouteDestination {
        let screen = RouteDestination.screen(.target(targetID), on: .agents)
        guard let api else { return screen }

        switch await Self.target(targetID, using: api) {
        case .found, .failed, .outsidePlan:
            return screen
        case .missing:
            return .agents(otherwise)
        }
    }

    /// The board when the person's boards list it, and otherwise the web,
    /// as for a board outside their plan.
    private func board(_ boardID: Int) async -> RouteDestination {
        let screen = RouteDestination.screen(.board(String(boardID)), on: .boards)
        guard let api else { return screen }

        switch await Self.boards(using: api) {
        case .found(let ids):
            return ids.contains(boardID) ? screen : .web(StrideWeb.board(id: boardID))
        case .missing, .outsidePlan, .failed:
            return screen
        }
    }

    // MARK: Probes

    /// What a check heard: the thing, an answer that it is not there for the
    /// person (404), an answer that its board's plan, or the person's, does
    /// not include the app (403, `plan_required`), or no answer.
    enum Probe<Found: Sendable>: Sendable {
        case found(Found)
        case missing
        case outsidePlan
        case failed
    }

    private nonisolated static func decisions(using api: any StrideAPI) async -> Probe<[NowCard]> {
        guard
            case .ok(let response) = try? await api.listMyDecisions(),
            let list = try? response.body.json.data
        else { return .failed }

        return .found(list.items.compactMap(NowCard.init))
    }

    private nonisolated static func review(_ taskID: Int, using api: any StrideAPI) async -> Probe<Void> {
        switch try? await api.getMyReview(path: .init(taskId: taskID)) {
        case .ok: .found(())
        case .notFound: .missing
        case .forbidden: .outsidePlan
        default: .failed
        }
    }

    /// Whether the task is archived, when the person can see it.
    private nonisolated static func task(_ taskID: Int, using api: any StrideAPI) async -> Probe<Bool> {
        switch try? await api.getMyTask(path: .init(id: taskID)) {
        case .ok(let response):
            guard let detail = try? response.body.json.data else { return .failed }
            return .found(detail.archivedAt != nil)
        case .notFound:
            return .missing
        case .forbidden:
            return .outsidePlan
        default:
            return .failed
        }
    }

    private nonisolated static func goal(_ goalID: Int, using api: any StrideAPI) async -> Probe<Void> {
        switch try? await api.getMyGoal(path: .init(id: goalID)) {
        case .ok: .found(())
        case .notFound: .missing
        case .forbidden: .outsidePlan
        default: .failed
        }
    }

    private nonisolated static func target(_ targetID: Int, using api: any StrideAPI) async -> Probe<Void> {
        switch try? await api.getMyTarget(path: .init(id: targetID)) {
        case .ok: .found(())
        case .notFound: .missing
        default: .failed
        }
    }

    private nonisolated static func boards(using api: any StrideAPI) async -> Probe<Set<Int>> {
        guard
            case .ok(let response) = try? await api.listMyBoards(),
            let boards = try? response.body.json.data
        else { return .failed }

        return .found(Set(boards.map(\.id)))
    }
}
