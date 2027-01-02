import Foundation
import SwiftUI
import Testing

@testable import Stride
@testable import StrideKit

/// The Boards tab, and the Agents tab's three sides.
extension ScreenCase {
    static let boards: [ScreenCase] = [
        ScreenCase("Boards", "board", pad: .column(640), inGerman: true) {
            await boardsScreen(ScreenFixtures.replacing(try FixtureAPI.boardsAcrossWorkspaces)) {
                $0.state == .board && $0.columnState == .cards && $0.grouped.sections.contains { $0.goal != nil }
            }
        },
        // The page names no goal, as when G88 was archived, so its two tasks
        // stand alone in their places (W3033).
        ScreenCase("Boards", "no goals") {
            let noGoals = try BoardFixtures.columnData { $0["goals"] = [[String: Any]]() }
            let fixtures = try FixtureAPI.boardsAcrossWorkspaces.merging([Operations.GetMyBoardColumn.id: noGoals]) { _, page in
                page
            }
            return await boardsScreen(ScreenFixtures.replacing(fixtures)) {
                $0.state == .board && $0.columnState == .cards && $0.grouped.sections.allSatisfy { $0.goal == nil }
            }
        },
        // G88 picked, so its card and its two tasks show their checks
        // picked, the tasks' disabled, and the bar counts the goal once
        // (W3034).
        ScreenCase("Boards", "goal picked", pad: .column(640), inGerman: true) {
            await boardsScreen(
                ScreenFixtures.replacing(try FixtureAPI.boardsAcrossWorkspaces),
                picking: { model in
                    if let goal = model.grouped.sections.compactMap(\.goal).first { model.toggle(goal) }
                }
            ) {
                $0.state == .board && $0.showsPromoteBar && $0.promotion.goals == [FixtureAPI.boardGoalID]
            }
        },
        ScreenCase("Boards", "loading") {
            await boardsScreen(ScreenFixtures.held(), loads: false) { $0.state == .loading }
        },
        ScreenCase("Boards", "no boards") {
            await boardsScreen(ScreenFixtures.answering(Operations.ListMyBoards.id, #"{"data": []}"#)) { $0.state == .empty }
        },
        ScreenCase("Boards", "nothing saved") {
            await boardsScreen(ScreenFixtures.unreachable(Operations.ListMyBoards.id)) { $0.state == .nothingSaved }
        },
        ScreenCase("Boards", "empty column") {
            await boardsScreen(ScreenFixtures.replacing(try FixtureAPI.emptyBoardColumn)) {
                $0.state == .board && $0.columnState == .empty
            }
        },
        ScreenCase("Boards", "column loading") {
            let column = ScreenFixtures.holding { $0 == Operations.GetMyBoardColumn.id }
            let model = BoardsModel(api: column, connectivity: ScreenFixtures.online)
            let loading = Task { await model.load() }
            await waitUntil { model.state == .board }

            return ScreenSubject(BoardsView(model: model), retaining: [HeldLoad(loading)]) {
                model.state == .board && model.columnState == .loading
            }
        },
        ScreenCase("Boards", "column nothing saved") {
            await boardsScreen(ScreenFixtures.unreachable(Operations.GetMyBoardColumn.id)) {
                $0.state == .board && $0.columnState == .nothingSaved
            }
        },
        ScreenCase("Boards", "offline with the saved list and column") {
            let container = try TemporaryContainer()
            let cache = Cache(container: container.url)
            let saving = ScreenFixtures.replacing(try FixtureAPI.boardsAcrossWorkspaces)
            await BoardsModel(api: saving, cache: cache, connectivity: ScreenFixtures.online).load()
            let offline = ScreenFixtures.unreachable(Operations.ListMyBoards.id, Operations.GetMyBoardColumn.id)

            // The chips count the saved list's Backlog (2) beside its saved cards.
            return await boardsScreen(offline, cache: cache, retaining: [container]) {
                $0.state == .board && $0.columnState == .cards && $0.offlineBanner != nil
                    && $0.header?.count(of: .backlog) == 2
            }
        },
    ]

    static let agents: [ScreenCase] = [
        ScreenCase("Agents", "roster", pad: .column(640), inGerman: true) {
            await agentsScreen(ScreenFixtures.api) { $0.state == .roster }
        },
        // Every light, Stuck with no live reporting, Review and Idle (W3458),
        // and Between tasks (W3459).
        ScreenCase("Agents", "every light", pad: .column(640), inGerman: true) {
            await agentsScreen(ScreenFixtures.replacing(try FixtureAPI.agentsInEveryLight())) {
                Set($0.agents.map(\.chip)) == Set(AgentSignal.allCases.map(AgentChip.signal) + [.stuck, .review, .idle, .between])
            }
        },
        // Two tasks, a step this build does not know, a failed hook, no live
        // reporting, no step yet and a session between tasks (W3459).
        ScreenCase("Agents", "steps", pad: .column(640), inGerman: true) {
            await agentsScreen(ScreenFixtures.replacing(try FixtureAPI.agentsAtEachStep())) {
                let chips = $0.agents.flatMap { $0.lines.flatMap(\.chips) + [$0.running].compactMap(\.self) }
                return $0.agents.map(\.lines.count) == [1, 2, 1, 1, 1, 0] && Set(chips).count == 8
            }
        },
        // Three idle agents under their line, closed, then open, and with no
        // other agent, where no count stands by the heading (W3366).
        ScreenCase("Agents", "older agents closed", pad: .column(640), inGerman: true) {
            await agentsScreen(ScreenFixtures.replacing(try FixtureAPI.agentsWithOlder())) {
                $0.agents.count == 2 && $0.older?.rows.count == 3 && !$0.isOlderOpen
            }
        },
        ScreenCase("Agents", "older agents open", pad: .column(640), inGerman: true) {
            await agentsScreen(ScreenFixtures.replacing(try FixtureAPI.agentsWithOlder()), opensOlder: true) {
                $0.agents.count == 2 && $0.older?.rows.count == 3 && $0.isOlderOpen
            }
        },
        ScreenCase("Agents", "only older agents") {
            await agentsScreen(ScreenFixtures.replacing(try FixtureAPI.agentsWithOlder(onlyOlder: true))) {
                $0.agents.isEmpty && $0.older?.rows.count == 3 && $0.busySummary == nil && $0.state == .roster
            }
        },
        // A completed goal whose after-goal step failed, under a heading that
        // says none is open (D636).
        ScreenCase("Agents", "only a completed goal", inGerman: true) {
            let goal = AgentFixtures.goal(4700, status: "completed", hookFailed: true)
            let answer = try AgentFixtures.data([], goals: [goal])
            return await agentsScreen(ScreenFixtures.replacing([Operations.ListMyAgents.id: answer])) {
                $0.agents.isEmpty && $0.goals.map(\.isDone) == [true] && $0.showsGoals && $0.state == .roster
            }
        },
        ScreenCase("Agents", "loading") {
            await agentsScreen(ScreenFixtures.held(), loads: false) { $0.state == .loading }
        },
        ScreenCase("Agents", "empty") {
            let nobody = #"{"data": {"agents": [], "goals": []}}"#
            return await agentsScreen(ScreenFixtures.answering(Operations.ListMyAgents.id, nobody)) { $0.state == .empty }
        },
        ScreenCase("Agents", "nothing saved") {
            await agentsScreen(ScreenFixtures.unreachable(Operations.ListMyAgents.id)) { $0.state == .nothingSaved }
        },
    ]

    static let targets: [ScreenCase] = [
        ScreenCase("Targets", "list", pad: .column(640), inGerman: true) {
            await agentsScreen(ScreenFixtures.api, side: .targets) { $0.targets.state == .list }
        },
        ScreenCase("Targets", "loading") {
            await agentsScreen(ScreenFixtures.held(), side: .targets, loads: false) { $0.targets.state == .loading }
        },
        ScreenCase("Targets", "empty") {
            let none = ScreenFixtures.answering(Operations.ListMyTargets.id, #"{"data": {"targets": []}}"#)
            return await agentsScreen(none, side: .targets) { $0.targets.state == .empty }
        },
        ScreenCase("Targets", "nothing saved") {
            await agentsScreen(ScreenFixtures.unreachable(Operations.ListMyTargets.id), side: .targets) {
                $0.targets.state == .nothingSaved
            }
        },
        ScreenCase("Targets", "one archived") {
            await agentsScreen(ScreenFixtures.replacing(try FixtureAPI.targetsWithOneArchived), side: .targets) {
                $0.targets.state == .list
            }
        },
    ]

    static let goals: [ScreenCase] = [
        ScreenCase("Goals", "list", pad: .column(640), inGerman: true) {
            await agentsScreen(ScreenFixtures.api, side: .goals) { $0.goalList.state == .list }
        },
        ScreenCase("Goals", "loading") {
            await agentsScreen(ScreenFixtures.held(), side: .goals, loads: false) { $0.goalList.state == .loading }
        },
        ScreenCase("Goals", "empty") {
            let none = FixtureAPI(answeringPath: StubGoals.pathAnswer(arguments: [StubGoals.argument, StubGoals.empty.rawValue]))
            return await agentsScreen(none.client, side: .goals) { $0.goalList.state == .empty }
        },
        ScreenCase("Goals", "nothing saved") {
            await agentsScreen(ScreenFixtures.unreachable(Operations.ListMyGoals.id), side: .goals) {
                $0.goalList.state == .nothingSaved
            }
        },
    ]

    @MainActor
    private static func boardsScreen(
        _ api: any StrideAPI,
        cache: Cache? = nil,
        retaining retained: [Any] = [],
        loads: Bool = true,
        picking pick: @MainActor (BoardsModel) -> Void = { _ in },
        holds: @escaping @MainActor (BoardsModel) -> Bool
    ) async -> ScreenSubject {
        let model = BoardsModel(api: api, cache: cache, connectivity: ScreenFixtures.online)
        if loads { await model.load() }
        pick(model)

        return ScreenSubject(BoardsView(model: model), retaining: retained) { holds(model) }
    }

    /// The Agents tab on `side`, with that side's list loaded as the shell
    /// loads it, and the older agents' line tapped when `opensOlder`.
    @MainActor
    private static func agentsScreen(
        _ api: any StrideAPI,
        side: AgentsSide = .agents,
        loads: Bool = true,
        opensOlder: Bool = false,
        holds: @escaping @MainActor (AgentsModel) -> Bool
    ) async -> ScreenSubject {
        let model = AgentsModel(api: api, connectivity: ScreenFixtures.online)
        model.side = side
        if loads {
            await model.load()
            await model.targets.load()
            await model.goalList.load()
        }
        if opensOlder { model.toggleOlder() }

        return ScreenSubject(AgentsView(model: model, open: { _ in })) { model.side == side && holds(model) }
    }
}
