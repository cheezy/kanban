import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// The goals under the agents: the heading counts the open ones, and the list
/// also keeps a completed goal whose after-goal step failed (D636).
extension AgentsModelTests {
    private typealias Fixtures = AgentFixtures

    /// A model that loaded a list with a goal in each of `statuses`, a
    /// completed one with its after-goal step failed, as the server lists it.
    private static func loaded(_ statuses: [String]) async throws -> AgentsModel {
        let goals = statuses.enumerated().map { Fixtures.goal($0.offset + 1, status: $0.element, hookFailed: $0.element == "completed") }
        let data = try Fixtures.data([Fixtures.working("active", silence: 10)], goals: goals)
        let model = AgentsModel(api: FixtureAPI(replacing: [Operations.ListMyAgents.id: data]).client, now: { Fixtures.moment })
        await model.load()
        return model
    }

    private static func heading(_ model: AgentsModel, in locale: String = "en") -> String {
        model.goalsHeading.resolved(in: Locale(identifier: locale))
    }

    @Test(
        "open goals are all counted, whatever their open status is",
        arguments: [
            (["open"], "Goals · 1 open"),
            (["in_progress", "blocked"], "Goals · 2 open"),
            (["open", "in_progress", "blocked"], "Goals · 3 open"),
            // One this build does not know: the server's Open filter counts
            // every goal that is not completed.
            (["open", "a_future_status"], "Goals · 2 open"),
        ]
    )
    func openGoalsAreCounted(statuses: [String], heading: String) async throws {
        let model = try await Self.loaded(statuses)

        #expect(Self.heading(model) == heading)
    }

    @Test(
        "a completed goal with a failed step is not counted, wherever it stands",
        arguments: [
            (["in_progress", "completed"], "Goals · 1 open"),
            (["completed", "open", "completed"], "Goals · 1 open"),
            (["open", "completed", "blocked", "in_progress"], "Goals · 3 open"),
        ]
    )
    func completedGoalIsNotCounted(statuses: [String], heading: String) async throws {
        let model = try await Self.loaded(statuses)

        #expect(Self.heading(model) == heading)
    }

    @Test("an open goal whose after-goal step failed is counted")
    func openGoalWithAFailedStepIsCounted() async throws {
        let goals = [Fixtures.goal(1, status: "in_progress", hookFailed: true), Fixtures.goal(2, status: "completed", hookFailed: true)]
        let data = try Fixtures.data([], goals: goals)
        let model = AgentsModel(api: FixtureAPI(replacing: [Operations.ListMyAgents.id: data]).client)

        await model.load()

        #expect(Self.heading(model) == "Goals · 1 open")
    }

    @Test(
        "with only completed goals the heading says none is open and the section still shows",
        arguments: [["completed"], ["completed", "completed"]]
    )
    func onlyCompletedGoals(statuses: [String]) async throws {
        let model = try await Self.loaded(statuses)

        #expect(Self.heading(model) == "Goals · 0 open")
        #expect(model.showsGoals)
        #expect(model.goals.count == statuses.count)
    }

    @Test(
        "with no open goal the heading says none in every language, as with no goal at all",
        arguments: [
            ("de", "Ziele · 0 offen"), ("en", "Goals · 0 open"), ("es", "Objetivos · 0 abiertos"), ("fr", "Objectifs · 0 ouvert"),
            ("ja", "ゴール · オープン 0 件"), ("pt", "Metas · 0 aberta"), ("zh-Hans", "目标 · 0 个开放"),
        ]
    )
    func noneOpenReadsAsNone(locale: String, heading: String) async throws {
        let completed = try await Self.loaded(["completed"])
        let none = try await Self.loaded([])

        #expect(Self.heading(completed, in: locale) == heading)
        #expect(Self.heading(none, in: locale) == heading)
        #expect(none.showsGoals == false)
    }

    @Test("the list still shows the completed goal, in its place and with its notice")
    func listKeepsTheCompletedGoal() async throws {
        let model = try await Self.loaded(["open", "completed", "in_progress"])

        #expect(model.goals.map(\.card.identifier) == ["G1", "G2", "G3"])
        #expect(model.goals.map(\.isDone) == [false, true, false])
        #expect(model.goals.map(\.card.pills) == [[], [.hookFailed], []])
    }

    @Test(
        "one open goal is worded in the singular, a completed one beside it or not",
        arguments: [(["open"], "1 abierto"), (["open", "completed"], "1 abierto"), (["open", "blocked"], "2 abiertos")]
    )
    func oneIsSingular(statuses: [String], count: String) async throws {
        let model = try await Self.loaded(statuses)

        #expect(Self.heading(model, in: "es") == "Objetivos · \(count)")
    }

    @Test("for the same goals the heading and the Goals side's Open filter count the same")
    func headingEqualsTheOpenFilter() async throws {
        let answers = try FixtureAPI.agentsWithOlder().merging([Operations.ListMyGoals.id: FixtureAPI.goalList(.open)]) { $1 }
        let model = AgentsModel(api: FixtureAPI(replacing: answers).client, now: { Fixtures.moment })

        await model.load()
        await model.goalList.load()

        #expect(model.goals.count == 4)
        #expect(model.goals.map(\.isDone) == [false, false, false, true])
        let open = try #require(model.goalList.count(for: .open))
        #expect(open == 3)
        #expect(Self.heading(model) == "Goals · \(open) open")
    }
}
