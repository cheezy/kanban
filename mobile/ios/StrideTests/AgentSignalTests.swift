import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// Each agent's signal light: what the server's signals draw, how one ages by
/// the server's limits, whatever the phone's clock says, and the order an
/// aged row takes.
@MainActor
struct AgentSignalTests {
    private typealias Fixtures = AgentFixtures

    private nonisolated static let english = Locale(identifier: "en")
    private nonisolated static let moment = AgentFixtures.moment

    // MARK: Each signal

    @Test(
        "each server signal gives its light: its word, its colour and its shape",
        arguments: [
            ("active", AgentSignal.active, "Active", StatusTone.done, SignalShape.disc),
            ("quiet", .quiet, "Quiet", .doing, .halfDisc),
            ("silent", .silent, "Silent", .muted, .ring),
            ("failed", .failed, "Failed", .blocked, .cross),
            ("waiting_for_you", .waitingForYou, "Waiting for you", .ready, .diamond),
        ]
    )
    func lights(sent: String, signal: AgentSignal, word: String, tone: StatusTone, shape: SignalShape) async throws {
        let chip = try await chips([Fixtures.working(sent, silence: 20)]).first

        #expect(chip == .signal(signal))
        #expect(chip?.label.resolved(in: Self.english) == word)
        #expect(chip?.tone == tone)
        #expect(chip?.shape == shape)
    }

    @Test("no two lights share a word, a colour or a shape")
    func lightsDiffer() {
        let count = AgentSignal.allCases.count

        #expect(Set(AgentSignal.allCases.map { $0.label.resolved(in: Self.english) }).count == count)
        #expect(Set(AgentSignal.allCases.map(\.tone)).count == count)
        #expect(Set(AgentSignal.allCases.map(\.shape)).count == count)
    }

    @Test("an unknown signal, or none, shows the pill of version 1.0", arguments: ["a_future_signal", nil])
    func unknownSignal(sent: String?) async throws {
        let agent = Fixtures.agent(tasks: [Fixtures.task(sent, silence: 20)])

        #expect(try await chips([agent]) == [.doing])
        #expect(try await chips([agent], after: 3600) == [.doing])
    }

    @Test("an unknown signal beside one this build knows leaves the known one")
    func unknownBesideKnown() async throws {
        let tasks = [Fixtures.task("a_future_signal", silence: 20), Fixtures.task("active", silence: 20, named: "W2712")]

        let row = try #require(try await rows([Fixtures.agent(tasks: tasks)]).first)

        #expect(row.chip == .signal(.active))
        #expect(row.taskIdentifier == "W2712")
    }

    // MARK: Ageing

    @Test(
        "an old last signal ages Active to Quiet and then Silent, and a limit reached to the second has not passed",
        arguments: [
            (0, .active),
            (60, .active),
            (119, .active),
            (120, .active),
            (121, .quiet),
            (1740, .quiet),
            (1799, .quiet),
            (1800, .quiet),
            (1801, .silent),
            (86_400, .silent),
        ] as [(TimeInterval, AgentSignal)]
    )
    func ages(silence: TimeInterval, signal: AgentSignal) async throws {
        // Sent the moment it signalled, and looked at `silence` seconds on.
        let agent = Fixtures.working("active", silence: 0)

        #expect(try await chips([agent], after: silence) == [.signal(signal)])
    }

    @Test(
        "a Quiet agent stays Quiet up to thirty minutes, and never turns Active by itself",
        arguments: [
            (300, 0, .quiet), (300, 1500, .quiet), (300, 1501, .silent),
            // Inside the limit for Active, but the server said Quiet.
            (20, 0, .quiet), (20, 60, .quiet),
        ] as [(TimeInterval, TimeInterval, AgentSignal)]
    )
    func quietAges(silence: TimeInterval, after: TimeInterval, signal: AgentSignal) async throws {
        #expect(try await chips([Fixtures.working("quiet", silence: silence)], after: after) == [.signal(signal)])
    }

    @Test(
        "a light that is Silent, Failed or Waiting for you never ages",
        arguments: [
            ("silent", .silent), ("failed", .failed), ("waiting_for_you", .waitingForYou),
        ] as [(String, AgentSignal)]
    )
    func worstLightsStay(sent: String, signal: AgentSignal) async throws {
        let agent = Fixtures.working(sent, silence: 40 * 60)

        #expect(try await chips([agent], after: 24 * 3600) == [.signal(signal)])
    }

    @Test("a signal with no time, or an answer with no limits, stays as it was sent")
    func nothingToAgeBy() async throws {
        let agent = Fixtures.agent(tasks: [Fixtures.task("active")])
        let noLimits = try JSONSerialization.data(withJSONObject: [
            "data": ["agents": [Fixtures.working("active", silence: 0)], "goals": [String]()] as [String: Any],
        ])

        let roster = AgentRoster(try await Fixtures.decoded(noLimits), receivedAt: Self.moment)

        #expect(try await chips([agent], after: 24 * 3600) == [.signal(.active)])
        #expect(roster.rows(at: Self.moment.addingTimeInterval(24 * 3600)).map(\.chip) == [.signal(.active)])
    }

    // MARK: The phone's clock

    @Test("a signal from the future counts as now", arguments: [1.0, 90, 3600])
    func signalAhead(ahead: TimeInterval) async throws {
        let agent = Fixtures.working("active", silence: -ahead)

        #expect(try await chips([agent]) == [.signal(.active)])
        #expect(try await chips([agent], after: 120) == [.signal(.active)])
        #expect(try await chips([agent], after: 121) == [.signal(.quiet)])
    }

    @Test(
        "a phone's clock that is wrong draws a fresh answer as it was sent",
        arguments: [-86_400, -3600, -121, 121, 3600, 86_400] as [TimeInterval]
    )
    func clockWrong(offBy offset: TimeInterval) async throws {
        let agents = [
            Fixtures.working("quiet", silence: 5 * 60, named: "Codex"),
            Fixtures.working("active", silence: 20),
        ]

        #expect(try await chips(agents, clockAheadBy: offset) == [.signal(.quiet), .signal(.active)])
    }

    @Test("an hour ahead, an agent silent from now on still turns Quiet and then Silent")
    func clockAheadStillAges() async throws {
        let agent = [Fixtures.working("active", silence: 20)]

        #expect(try await chips(agent, after: 120, clockAheadBy: 3600) == [.signal(.quiet)])
        #expect(try await chips(agent, after: 31 * 60, clockAheadBy: 3600) == [.signal(.silent)])
    }

    @Test("an hour behind, an agent silent from now on turns Quiet and then Silent at the limits")
    func clockBehindStillAges() async throws {
        let agent = [Fixtures.working("active", silence: 0)]

        #expect(try await chips(agent, after: 120, clockAheadBy: -3600) == [.signal(.active)])
        #expect(try await chips(agent, after: 121, clockAheadBy: -3600) == [.signal(.quiet)])
        #expect(try await chips(agent, after: 30 * 60 + 1, clockAheadBy: -3600) == [.signal(.silent)])
    }

    @Test("a clock that goes back after the answer leaves the lights as they were")
    func clockGoesBack() async throws {
        #expect(try await chips([Fixtures.working("active", silence: 20)], after: -3600) == [.signal(.active)])
    }

    @Test("a light another agent's limit already proved late ages by the later time")
    func provenByAnother() async throws {
        // The phone is an hour behind, so only Codex's later signal tells
        // that Claude's last one is a minute and a half old.
        let agents = [
            Fixtures.working("active", silence: 90),
            Fixtures.working("active", silence: 0, named: "Codex"),
        ]

        #expect(try await chips(agents, after: 31, clockAheadBy: -3600) == [.signal(.quiet), .signal(.active)])
    }

    @Test("only a light that would change has aged")
    func hasAged() async throws {
        let roster = AgentRoster(
            try await Fixtures.answer([
                Fixtures.working("active", silence: 0),
                Fixtures.working("silent", silence: 3600, named: "Codex"),
                Fixtures.agent("Cursor", status: "waiting", tasks: [Fixtures.task("quiet", silence: 600, in: "review")]),
            ]),
            receivedAt: Self.moment
        )

        #expect(roster.hasAged(at: Self.moment.addingTimeInterval(120)) == false)
        #expect(roster.hasAged(at: Self.moment.addingTimeInterval(121)))
    }

    // MARK: Saved lists

    @Test("a saved list never says Active, and is as old as its fetch", arguments: [(0, .quiet), (1860, .silent)] as [(TimeInterval, AgentSignal)])
    func savedList(after: TimeInterval, signal: AgentSignal) async throws {
        let roster = AgentRoster(
            try await Fixtures.answer([Fixtures.working("active", silence: 0)]),
            receivedAt: Self.moment,
            isSaved: true
        )

        #expect(roster.rows(at: Self.moment.addingTimeInterval(after)).map(\.chip) == [.signal(signal)])
    }

    // MARK: Which task

    @Test("a row shows the worst light of the tasks in Doing, and the task it comes from")
    func worstTask() async throws {
        let tasks = [
            Fixtures.task("active", silence: 10, named: "W1"),
            Fixtures.task("failed", silence: 10, named: "W2"),
            Fixtures.task("quiet", silence: 300, named: "W3"),
        ]

        let row = try #require(try await rows([Fixtures.agent(tasks: tasks)]).first)

        #expect(row.chip == .signal(.failed))
        #expect(row.summary(in: Self.english) == "W2 · Task W2")
    }

    @Test(
        "a task in Review lights its agent only when it needs someone",
        arguments: [
            ("active", AgentChip.review, "Waiting for review"),
            ("quiet", .review, "Waiting for review"),
            ("silent", .review, "Waiting for review"),
            ("failed", .signal(.failed), "W2711 · Task W2711"),
            ("waiting_for_you", .signal(.waitingForYou), "W2711 · Task W2711"),
        ]
    )
    func inReview(sent: String, chip: AgentChip, summary: String) async throws {
        let agent = Fixtures.agent(status: "waiting", tasks: [Fixtures.task(sent, silence: 600, in: "review")])

        let row = try #require(try await rows([agent]).first)

        #expect(row.chip == chip)
        #expect(row.summary(in: Self.english) == summary)
        #expect(try await chips([agent], after: 24 * 3600) == [chip])
    }

    @Test("a light both a task in Doing and one in Review have names the one in Doing")
    func doingFirst() async throws {
        let tasks = [
            Fixtures.task("failed", silence: 10, in: "review", named: "W1"),
            Fixtures.task("failed", silence: 10, named: "W2"),
        ]

        #expect(try await rows([Fixtures.agent(tasks: tasks)]).first?.taskIdentifier == "W2")
    }

    // MARK: No live reporting

    @Test("an agent with no live reporting keeps Stuck or Doing and says so", arguments: [(true, AgentChip.stuck), (false, .doing)])
    func noLiveReporting(stuck: Bool, chip: AgentChip) async throws {
        let agent = Fixtures.agent(stuck: stuck, isLive: false, tasks: [Fixtures.task(nil)])

        let row = try #require(try await rows([agent], after: 24 * 3600).first)

        #expect(row.chip == chip)
        #expect(row.chip.shape == nil)
        #expect(row.saysNoLiveReporting)
        #expect(row.taskIdentifier == "W2711")
    }

    @Test("an agent with nothing in Doing, or that reports live, does not say No live reporting")
    func liveReportingUnsaid() async throws {
        let agents = [
            Fixtures.working("active", silence: 0),
            Fixtures.agent("Cursor", status: "waiting", isLive: false, tasks: [Fixtures.task(nil, in: "review")]),
            Fixtures.agent("Codex", status: "idle", isLive: false),
        ]

        #expect(try await rows(agents).map(\.saysNoLiveReporting) == [false, false, false])
    }

    @Test(
        "a Stuck task beside a lit one shows whichever is worse",
        arguments: [
            ("active", AgentChip.stuck),
            ("quiet", .stuck),
            ("silent", .signal(.silent)),
            ("failed", .signal(.failed)),
            ("waiting_for_you", .signal(.waitingForYou)),
        ]
    )
    func stuckBesideALight(sent: String, chip: AgentChip) async throws {
        let tasks = [Fixtures.task(nil, named: "W1"), Fixtures.task(sent, silence: 20, named: "W2")]

        #expect(try await chips([Fixtures.agent(stuck: true, tasks: tasks)]) == [chip])
    }

    // MARK: The order

    @Test("a row that ages to Silent joins the silent rows, by when its work started")
    func silentRowMoves() async throws {
        let agents = [
            Fixtures.working("waiting_for_you", silence: 60, named: "Waiting"),
            Fixtures.working("failed", silence: 60, named: "Failed"),
            Fixtures.agent("Silent longest", stuck: true, tasks: [Fixtures.task("silent", silence: 2400, startedAgo: 9000)]),
            Fixtures.agent("Silent latest", stuck: true, tasks: [Fixtures.task("silent", silence: 2400, startedAgo: 3000)]),
            Fixtures.agent("Reviewing", status: "waiting", tasks: [Fixtures.task("quiet", silence: 600, in: "review")]),
            Fixtures.working("active", silence: 0, named: "Active"),
            Fixtures.agent("Turning", tasks: [Fixtures.task("quiet", silence: 1790, startedAgo: 6000)]),
            Fixtures.agent("Idle", status: "idle"),
        ]
        let sent = agents.compactMap { $0["name"] as? String }

        #expect(try await rows(agents).map(\.avatar.name) == sent)
        #expect(try await rows(agents, after: 10).map(\.avatar.name) == sent)
        #expect(try await rows(agents, after: 11).map(\.avatar.name) == [
            "Waiting", "Failed", "Silent longest", "Turning", "Silent latest", "Reviewing", "Active", "Idle",
        ])
    }

    @Test("rows that age to Silent together stand by when they started, then by name, one with no start last")
    func silentTies() async throws {
        let agents = [
            Fixtures.agent("Zed", tasks: [Fixtures.task("active", silence: 0, startedAgo: 600)]),
            Fixtures.agent("Never", tasks: [Fixtures.task("active", silence: 0, startedAgo: nil)]),
            Fixtures.agent("Aider", tasks: [Fixtures.task("active", silence: 0, startedAgo: 600)]),
            Fixtures.agent("Longest", tasks: [Fixtures.task("active", silence: 0, startedAgo: 900)]),
            Fixtures.agent("Reviewing", status: "waiting", tasks: [Fixtures.task(nil, in: "review")]),
        ]

        #expect(try await rows(agents, after: 1801).map(\.avatar.name) == ["Longest", "Aider", "Zed", "Never", "Reviewing"])
    }

    @Test("a Stuck row stands by its oldest task in Doing when another ages to Silent")
    func stuckBesideTurning() async throws {
        let agents = [
            Fixtures.agent("Stuck", stuck: true, isLive: false, tasks: [Fixtures.task(nil, startedAgo: 7200)]),
            Fixtures.agent("Older", tasks: [Fixtures.task("active", silence: 0, startedAgo: 9000)]),
            Fixtures.agent("Newer", tasks: [Fixtures.task("active", silence: 0, startedAgo: 3600)]),
        ]

        #expect(try await rows(agents, after: 1801).map(\.avatar.name) == ["Older", "Stuck", "Newer"])
    }

    /// Each pair of agents as the server sends it, and the order its next
    /// answer has five minutes on, when the last of them turned Silent
    /// (`Kanban.Agents.Wall.order_agents/1`).
    @Test(
        "a silent row stands by its oldest stalled task, Silent or stuck, and moves when an older one turns Silent",
        arguments: [
            // A stuck task older than the Silent one beside it.
            ([("silent", 7200), (nil, 18000)], ["Two tasks", "Turning"]),
            // An older task that still works does not count.
            ([("active", 18000), (nil, 7200)], ["Turning", "Two tasks"]),
            // Sent Silent for its newer task, and the older one turns Silent.
            ([("silent", 7200), ("quiet", 18000)], ["Two tasks", "Turning"]),
        ] as [([(signal: String?, startedAgo: TimeInterval)], [String])]
    )
    func severalStalledTasks(tasks: [(signal: String?, startedAgo: TimeInterval)], order: [String]) async throws {
        let silences: [String: TimeInterval] = ["silent": 2400, "quiet": 1700, "active": 0]
        let held = tasks.map { task in
            Fixtures.task(task.signal, silence: task.signal.flatMap { silences[$0] }, startedAgo: task.startedAgo)
        }
        let agents = [
            Fixtures.agent("Two tasks", stuck: true, tasks: held),
            Fixtures.agent("Turning", tasks: [Fixtures.task("quiet", silence: 1700, startedAgo: 10800)]),
        ]

        #expect(try await rows(agents).map(\.avatar.name) == ["Two tasks", "Turning"])
        #expect(try await rows(agents, after: 300).map(\.avatar.name) == order)
    }

    @Test("two rows sent Silent change places when the later one's older task turns Silent")
    func silentRowsSwap() async throws {
        let agents = [
            Fixtures.agent("One task", stuck: true, tasks: [Fixtures.task("silent", silence: 2400, startedAgo: 10800)]),
            Fixtures.agent("Two tasks", stuck: true, tasks: [
                Fixtures.task("silent", silence: 2400, startedAgo: 7200),
                Fixtures.task("quiet", silence: 1700, named: "W2", startedAgo: 18000),
            ]),
        ]

        #expect(try await rows(agents, after: 100).map(\.avatar.name) == ["One task", "Two tasks"])
        #expect(try await rows(agents, after: 101).map(\.avatar.name) == ["Two tasks", "One task"])
    }

    @Test("a row with a failed hook keeps its place above the silent ones when its light ages")
    func failedHookStays() async throws {
        let agents = [
            Fixtures.agent("Hook failed", tasks: [
                Fixtures.task("active", silence: 0),
                Fixtures.task(nil, in: "review", named: "W2", failedHook: "after_goal"),
            ]),
            Fixtures.agent("Silent", stuck: true, tasks: [Fixtures.task("silent", silence: 2400, startedAgo: 90000)]),
        ]

        let aged = try await rows(agents, after: 1801)

        #expect(aged.map(\.avatar.name) == ["Hook failed", "Silent"])
        #expect(aged.map(\.chip) == [.signal(.silent), .signal(.silent)])
    }

    @Test("a row that only turns Quiet keeps its place")
    func quietStays() async throws {
        let agents = [
            Fixtures.agent("Reviewing", status: "waiting", tasks: [Fixtures.task(nil, in: "review")]),
            Fixtures.working("active", silence: 0),
        ]

        #expect(try await rows(agents, after: 600).map(\.avatar.name) == ["Reviewing", "Claude"])
    }

    // MARK: Version 1.0's words

    @Test("current_task's wording for version 1.0 is never shown")
    func currentTaskUnread() async throws {
        var agent = Fixtures.working("waiting_for_you", silence: 20)
        agent["current_task"] = ["identifier": "W2711", "title": "Waiting for you: Task W2711"]
        var reviewing = Fixtures.agent("Codex", status: "waiting")
        reviewing["current_task"] = ["identifier": "W1", "title": "Waiting for you"]

        let summaries = try await rows([agent, reviewing]).map { $0.summary(in: Self.english) }

        #expect(summaries == ["W2711 · Task W2711", "Waiting for review"])
    }

    @Test("an answer without the new fields draws the rows of version 1.0")
    func withoutTheNewFields() async throws {
        let agents = ["working", "waiting", "idle"].map { status in
            let held: [String: Any] = ["identifier": "W1", "title": "Add the table", "column": "doing", "claimed_at": NSNull()]
            return Fixtures.agent(status, status: status, tasks: status == "working" ? [held] : [])
                .filter { ["signal", "live_reporting"].contains($0.key) == false }
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "data": ["agents": agents, "goals": [String]()] as [String: Any],
        ])

        let roster = AgentRoster(try await Fixtures.decoded(body), receivedAt: Self.moment)
        let rows = roster.rows(at: Self.moment.addingTimeInterval(24 * 3600))

        #expect(rows.map(\.chip) == [.doing, .review, .idle])
        #expect(rows.map { $0.summary(in: Self.english) } == ["W1 · Add the table", "Waiting for review", nil])
        #expect(rows.map(\.saysNoLiveReporting) == [false, false, false])
    }

    // MARK: Helpers

    /// The rows `after` seconds from an answer sent at `moment`, on a phone
    /// whose clock runs `offset` seconds ahead of the server's.
    private func rows(
        _ agents: [[String: Any]],
        after: TimeInterval = 0,
        clockAheadBy offset: TimeInterval = 0
    ) async throws -> [AgentRow] {
        let received = Self.moment.addingTimeInterval(offset)
        let roster = AgentRoster(try await Fixtures.answer(agents), receivedAt: received)

        return roster.rows(at: received.addingTimeInterval(after))
    }

    private func chips(
        _ agents: [[String: Any]],
        after: TimeInterval = 0,
        clockAheadBy offset: TimeInterval = 0
    ) async throws -> [AgentChip] {
        try await rows(agents, after: after, clockAheadBy: offset).map(\.chip)
    }
}
