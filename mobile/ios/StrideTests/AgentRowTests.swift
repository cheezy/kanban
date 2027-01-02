import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// What an agent's row says under its name: each task it holds, the step the
/// task is in and how long it has been there, a failed hook, a session
/// between tasks, the task a line opens, and the one sentence VoiceOver reads.
@MainActor
struct AgentRowTests {
    private typealias Fixtures = AgentFixtures

    private nonisolated static let english = Locale(identifier: "en")
    private nonisolated static let german = Locale(identifier: "de")
    private nonisolated static let moment = AgentFixtures.moment
    private nonisolated static let minute: TimeInterval = 60
    private nonisolated static let hour: TimeInterval = 3600

    // MARK: The chip's text

    @Test(
        "the chip text for each step",
        arguments: [
            ("explorer", "Exploring · 8 min"),
            ("planner", "Planning · 8 min"),
            ("implementation", "Implementing · 8 min"),
            ("reviewer", "Reviewing · 8 min"),
            ("review_gate", "Review gate · 8 min"),
            ("before_doing", "before_doing · 8 min"),
            ("after_doing", "after_doing · 8 min"),
            ("before_review", "before_review · 8 min"),
            ("after_review", "after_review · 8 min"),
        ]
    )
    func chipText(step: String, text: String) async throws {
        #expect(try await chipTexts(Fixtures.task("active", silence: 0, step: step, startedAgo: 8 * Self.minute)) == [text])
    }

    @Test("a step with a word of its own is set in the text face, and a hook in the code face, both in Doing's colour")
    func chipFace() async throws {
        let known = try await chips(Fixtures.task("active", silence: 0, step: "implementation"))
        let hook = try await chips(Fixtures.task("active", silence: 0, step: "after_doing"))

        #expect(known.map(\.isCode) == [false])
        #expect(hook.map(\.isCode) == [true])
        #expect((known + hook).map(\.tone) == [.doing, .doing])
        #expect((known + hook).map(\.isOutlined) == [false, false])
    }

    @Test("an unknown step shows its own name", arguments: ["price_rule_regression_suite", "Reviewer", "reviewGate", "ステップ"])
    func unknownStep(name: String) async throws {
        let task = Fixtures.task("active", silence: 0, step: name, startedAgo: 8 * Self.minute)

        #expect(try await chipTexts(task) == ["\(name) · 8 min"])
        #expect(try await chips(task).map(\.isCode) == [true])
        #expect(try await chips(task).map(\.hyphenates) == [false])
    }

    @Test(
        "a chip of words may take a hyphen, and a name that stands alone never",
        arguments: [
            (AgentStepChip.step(.implementation, since: nil), true),
            (.waitingForReview, true),
            (.doing, true),
            (.notReporting, true),
            (.hookFailed("after_doing"), true),
            (.running("after_review"), true),
            (.named("after_doing", since: nil), false),
        ]
    )
    func hyphenates(chip: AgentStepChip, mayHyphenate: Bool) {
        #expect(chip.hyphenates == mayHyphenate)
    }

    @Test("a task in a column this build does not know shows the column's name as sent, and no time")
    func unknownColumn() async throws {
        let task = Fixtures.task("active", silence: 0, in: "verifying", step: "implementation")

        #expect(try await chips(task) == [.named("verifying", since: nil)])
        #expect(try await chipTexts(task) == ["verifying"])
    }

    @Test("a claimed task with no step shows its column")
    func noStep() async throws {
        let doing = Fixtures.task("active", silence: 0, step: nil)
        let reviewing = Fixtures.task(nil, in: "review", step: nil)

        #expect(try await chipTexts(doing) == ["Doing"])
        #expect(try await chips(doing) == [.doing])
        #expect(try await chipTexts(reviewing) == ["Waiting for review"])
    }

    @Test("an empty step is no step, and an empty hook name no failed hook")
    func emptyNames() async throws {
        #expect(try await chipTexts(Fixtures.task("active", silence: 0, step: "", failedHook: "")) == ["Doing"])
    }

    @Test("a task in Review waits for review, whatever step it was in, and shows no time")
    func reviewing() async throws {
        let task = Fixtures.task("quiet", silence: 600, in: "review", step: "reviewer")

        #expect(try await chips(task) == [.waitingForReview])
        #expect(try await chips(task).map(\.tone) == [.review])
        #expect(try await chipTexts(task) == ["Waiting for review"])
    }

    @Test("no live reporting stands in for the step of a task in Doing only")
    func notReporting() async throws {
        let agent = Fixtures.agent(isLive: false, tasks: [
            Fixtures.task(nil, named: "W1"), Fixtures.task(nil, in: "review", named: "W2"),
        ])

        let row = try #require(try await rows([agent]).first)

        #expect(row.lines.map(\.chips) == [[.notReporting], [.waitingForReview]])
        #expect(row.lines.first?.chips.first?.text(in: Self.english, now: Self.moment) == "No live reporting")
        #expect(row.lines.first?.chips.first?.isOutlined == true)
    }

    @Test("an answer that does not say whether its agent reports live shows the step")
    func reportingUnsaid() async throws {
        let agent = Fixtures.agent(tasks: [Fixtures.task("active", silence: 0)]).filter { $0.key != "live_reporting" }

        #expect(try await rows([agent]).first?.lines.first?.chips.first?.text(in: Self.english, now: Self.moment) == "Implementing · 1 hr")
    }

    // MARK: The time

    @Test("minutes are counted from step_started_at, not from the claim")
    func countedFromStep() async throws {
        var task = Fixtures.task("active", silence: 0, startedAgo: 8 * Self.minute)
        task["claimed_at"] = Self.moment.addingTimeInterval(-Self.hour).formatted(.iso8601)

        #expect(try await chipTexts(task) == ["Implementing · 8 min"])
    }

    @Test("no minutes are shown without a start time", arguments: [("implementation", "Implementing"), ("after_doing", "after_doing")])
    func noStart(step: String, text: String) async throws {
        #expect(try await chipTexts(Fixtures.task("active", silence: 0, step: step, startedAgo: nil)) == [text])
    }

    @Test(
        "a step's time reads in minutes, in hours and minutes from an hour on, and in days from a day on",
        arguments: [
            (0, ["0 min"]),
            (59, ["0 min"]),
            (60, ["1 min"]),
            (59 * 60 + 59, ["59 min"]),
            (60 * 60, ["1 hr"]),
            (75 * 60, ["1 hr", "15 min"]),
            (23 * 3600 + 59 * 60 + 59, ["23 hr", "59 min"]),
            (24 * 3600, ["1 day"]),
            (26 * 3600, ["1 day"]),
            (50 * 3600, ["2 days"]),
        ] as [(TimeInterval, [String])]
    )
    func times(ago: TimeInterval, time: [String]) async throws {
        let text = try #require(try await chipTexts(Fixtures.task(nil, startedAgo: ago)).first)

        #expect(text.reads(as: ["Implementing · "] + time), "\(text)")
    }

    @Test("75 minutes reads in hours and minutes")
    func seventyFiveMinutes() async throws {
        let task = Fixtures.task(nil, startedAgo: 75 * Self.minute)
        let english = try #require(try await chipTexts(task).first)
        let german = try #require(try await chipTexts(task, in: Self.german).first)

        #expect(english.reads(as: ["Implementing · 1 hr", "15 min"]), "\(english)")
        #expect(german.reads(as: ["Implementiert · 1 Std.", "15 Min."]), "\(german)")
    }

    @Test("26 hours reads in days, as an elapsed time elsewhere in the app does")
    func twentySixHours() async throws {
        let chip = try #require(try await chips(Fixtures.task(nil, startedAgo: 26 * Self.hour)).first)

        #expect(chip.text(in: Self.english, now: Self.moment) == "Implementing · 1 day")
        #expect(chip.spoken(in: Self.english, now: Self.moment) == "Implementing, 1 day")
    }

    @Test("a step that starts after now, from a clock running ahead, reads as no time yet", arguments: [-30.0, -120])
    func startAhead(startedAgo: TimeInterval) async throws {
        // A light two seconds from Quiet holds the server's time before the start.
        let task = Fixtures.task("active", silence: 118, startedAgo: startedAgo)

        #expect(try await chipTexts(task) == ["Implementing · 0 min"])
    }

    @Test("the minutes rise as time passes, with no new answer and no change of the rows")
    func minutesRise() async throws {
        let roster = try await Self.roster([
            Fixtures.agent(tasks: [Fixtures.task("active", silence: 0, startedAgo: 8 * Self.minute)]),
        ])
        let later = Self.moment.addingTimeInterval(Self.minute)

        let first = roster.rows(at: Self.moment)
        let second = roster.rows(at: later)

        #expect(first == second)
        let chip = try #require(first.first?.lines.first?.chips.first)
        #expect(chip.text(in: Self.english, now: Self.moment) == "Implementing · 8 min")
        #expect(chip.text(in: Self.english, now: later) == "Implementing · 9 min")
    }

    @Test("a phone's clock that is wrong counts a step as the server would", arguments: [-3600, -300, 300, 3600])
    func clockWrong(offset: TimeInterval) async throws {
        // One light two seconds from Quiet and one signal just sent hold the
        // server's time to those two seconds.
        let task = Fixtures.task("active", silence: 118, startedAgo: 8 * Self.minute)
        let received = Self.moment.addingTimeInterval(offset)
        let agents = [Fixtures.agent(tasks: [task, Fixtures.task("failed", silence: 0, named: "W2")])]
        let roster = try await Self.roster(agents, receivedAt: received)

        let chip = try #require(roster.rows(at: received).first?.lines.first?.chips.first)

        #expect(chip.text(in: Self.english, now: received.addingTimeInterval(Self.minute)) == "Implementing · 9 min")
    }

    @Test("a phone's clock that is wrong says when an agent was last active as the server would", arguments: [-3600, 3600])
    func clockWrongForActivity(offset: TimeInterval) async throws {
        let received = Self.moment.addingTimeInterval(offset)
        var agent = Fixtures.agent(
            tasks: [Fixtures.task("active", silence: 118), Fixtures.task("failed", silence: 0, named: "W2")],
            between: [Fixtures.session(silence: 5 * Self.minute)]
        )
        agent["last_active_at"] = Self.moment.addingTimeInterval(-5 * Self.minute).formatted(.iso8601)

        let rows = try await Self.roster([agent], receivedAt: received).rows(at: received)

        #expect(rows.map { $0.activity(in: Self.english, now: received.addingTimeInterval(10)) } == [
            "Last active 5 minutes ago", "Last active 5 minutes ago",
        ])
    }

    // MARK: Several tasks

    @Test("two tasks give two lines, each with its own step and time")
    func twoTasks() async throws {
        let agent = Fixtures.agent(tasks: [
            Fixtures.task("active", silence: 0, named: "W1", step: "planner", startedAgo: 3 * Self.minute),
            Fixtures.task("quiet", silence: 300, named: "W2", step: "after_doing", startedAgo: 20 * Self.minute),
        ])

        let all = try await rows([agent])
        let row = try #require(all.first)

        #expect(all.count == 1)
        #expect(row.lines.map(\.identifier) == ["W1", "W2"])
        #expect(row.lines.map(\.title) == ["Task W1", "Task W2"])
        #expect(Self.texts(row) == [["Planning · 3 min"], ["after_doing · 20 min"]])
    }

    // MARK: A failed hook

    @Test("a failed hook is named, before the step that runs now")
    func failedHook() async throws {
        let task = Fixtures.task("failed", silence: 10, step: "implementation", startedAgo: 2 * Self.minute, failedHook: "after_doing")

        #expect(try await chipTexts(task) == ["after_doing failed", "Implementing · 2 min"])
        #expect(try await chips(task).map(\.tone) == [.blocked, .doing])
        #expect(try await chips(task).map(\.isCode) == [true, false])
    }

    @Test("a hook that failed is not also named as the step that runs")
    func failedHookIsTheStep() async throws {
        #expect(try await chips(Fixtures.task("failed", silence: 10, step: "after_doing", failedHook: "after_doing")) == [.hookFailed("after_doing")])
    }

    @Test("a failed hook with no step is not also called Doing")
    func failedHookWithoutStep() async throws {
        #expect(try await chips(Fixtures.task("failed", silence: 10, step: nil, failedHook: "before_doing")) == [.hookFailed("before_doing")])
    }

    @Test("a task in Review whose hook failed names the hook first")
    func failedHookInReview() async throws {
        let task = Fixtures.task("failed", silence: 10, in: "review", failedHook: "before_review")

        #expect(try await chips(task) == [.hookFailed("before_review"), .waitingForReview])
    }

    @Test("a failed hook's command and output, were one ever sent, reach no text of the row")
    func failedHookNeverItsCommand() async throws {
        var task = Fixtures.task("failed", silence: 10, failedHook: "after_doing")
        task["failed_command"] = "mix test --secret"
        task["output"] = "--secret was refused"

        let row = try #require(try await rows([Fixtures.agent(tasks: [task])]).first)

        #expect(row.spoken(in: Self.english, now: Self.moment).contains("after_doing failed"))
        #expect(String(reflecting: row).contains("secret") == false)
    }

    // MARK: Between tasks

    @Test("a session between tasks has its own row, which says what it runs")
    func betweenTasks() async throws {
        let agent = Fixtures.agent(status: "idle", between: [Fixtures.session("after_review", silence: 20)])

        let all = try await rows([agent])
        let row = try #require(all.first)

        #expect(all.count == 1)
        #expect(row.chip == .between)
        #expect(row.chip.label.resolved(in: Self.english) == "Between tasks")
        #expect(row.chip.tone == .doing)
        #expect(row.chip.shape == .disc)
        #expect(row.isBusy)
        #expect(row.lines.isEmpty)
        #expect(row.running?.text(in: Self.english, now: Self.moment) == "Running after_review")
        #expect(row.running?.tone == nil)
        #expect(row.running?.isCode == true)
        #expect(row.lastActiveAt == Self.moment.addingTimeInterval(-20))
    }

    @Test("a session that does not say what it runs says only that it is between tasks", arguments: [nil, ""])
    func betweenTasksQuietly(activity: String?) async throws {
        let row = try #require(try await rows([Fixtures.agent(between: [Fixtures.session(activity)])]).first)

        #expect(row.chip == .between)
        #expect(row.running == nil)
        #expect(row.note(in: Self.english) == nil)
    }

    @Test("an agent with a task and a session has both rows, the session's right after its own")
    func taskAndSession() async throws {
        let all = try await rows([
            Fixtures.agent(tasks: [Fixtures.task("active", silence: 0)], between: [Fixtures.session("after_goal")]),
            Fixtures.agent("Codex", status: "idle"),
        ])

        #expect(all.map(\.avatar.name) == ["Claude", "Claude", "Codex"])
        #expect(all.map(\.chip) == [.signal(.active), .between, .idle])
        #expect(all.map(\.lines.count) == [1, 0, 0])
    }

    @Test("every row has an id of its own, with two sessions and with two people's agents of one name")
    func uniqueIDs() async throws {
        var mine = Fixtures.agent(tasks: [Fixtures.task("active", silence: 0)], between: [Fixtures.session(), Fixtures.session()])
        mine["owner"] = ["id": 12, "name": "Ana"]
        var theirs = mine
        theirs["owner"] = ["id": 13, "name": "Ben"]

        let all = try await rows([mine, theirs])

        #expect(all.count == 6)
        #expect(Set(all.map(\.id)).count == 6)
        #expect(Set(all.map(\.agentID)).count == 2)
    }

    @Test("an agent's session moves with it when its light ages to Silent")
    func sessionMovesWithItsAgent() async throws {
        let roster = try await Self.roster([
            Fixtures.agent("Reviewing", status: "waiting", tasks: [Fixtures.task(nil, in: "review")]),
            Fixtures.agent(tasks: [Fixtures.task("quiet", silence: 1790)], between: [Fixtures.session()]),
        ])

        #expect(roster.rows(at: Self.moment).map(\.avatar.name) == ["Reviewing", "Claude", "Claude"])
        let later = roster.rows(at: Self.moment.addingTimeInterval(Self.minute))
        #expect(later.map(\.avatar.name) == ["Claude", "Claude", "Reviewing"])
        #expect(later.map(\.chip) == [.signal(.silent), .between, .review])
    }

    // MARK: Opening a task

    @Test("each line opens its own task")
    func opensItsTask() async throws {
        let row = try #require(try await rows([
            Fixtures.agent(tasks: [
                Fixtures.task("active", silence: 0, named: "W1", id: 4711), Fixtures.task(nil, in: "review", named: "W2", id: 4709),
            ]),
        ]).first)

        #expect(row.lines.map(\.route) == [
            .task(TaskTarget(taskID: 4711, boardID: 55)), .task(TaskTarget(taskID: 4709, boardID: 55)),
        ])
        #expect(row.opening == row.lines)
    }

    @Test("the whole row opens its first task that opens, and Voice Control calls it by that one")
    func rowOpensTheFirst() async throws {
        let row = try #require(try await rows([
            Fixtures.agent(tasks: [
                Fixtures.task("active", silence: 0, named: "W1"),
                Fixtures.task(nil, in: "review", named: "W2", id: 4709),
                Fixtures.task(nil, in: "review", named: "W3", id: 4710),
            ]),
        ]).first)

        #expect(row.route == .task(TaskTarget(taskID: 4709, boardID: 55)))
        #expect(row.opensATask)
        #expect(row.inputNames == ["Claude", "W2"])
    }

    @Test("a line without the task's id, or its board's, opens nothing", arguments: ["id", "board_id"])
    func opensNothing(missing: String) async throws {
        let task = Fixtures.task("active", silence: 0, id: 4711).filter { $0.key != missing }

        let row = try #require(try await rows([Fixtures.agent(tasks: [task])]).first)

        #expect(row.lines.map(\.route) == [nil])
        #expect(row.opening.isEmpty)
        #expect(row.route == nil)
        #expect(row.opensATask == false)
        #expect(row.inputNames == ["Claude"])
    }

    // MARK: VoiceOver

    @Test("VoiceOver reads a row as one sentence: agent, state, task, step and time")
    func spokenRow() async throws {
        let task = Fixtures.task("active", silence: 60, startedAgo: 75 * Self.minute)
        let sentence = try await spoken(Fixtures.agent(tasks: [task]))

        #expect(
            sentence.reads(as: [
                "Claude, Active, W2711 Task W2711, Implementing, 1 hour", "15 minutes, Last active 1 minute ago",
            ]),
            "\(sentence)"
        )
    }

    @Test("VoiceOver reads each of two tasks with its own step, and a failed hook by name")
    func spokenTasks() async throws {
        let agent = Fixtures.agent(tasks: [
            Fixtures.task("failed", silence: 60, named: "W1", step: "after_doing", failedHook: "after_doing"),
            Fixtures.task(nil, in: "review", named: "W2"),
        ])
        let sentence = try await spoken(agent)

        #expect(
            sentence.reads(as: [
                "Claude, Failed, W1 Task W1, after_doing failed",
                "W2 Task W2, Waiting for review, Last active 1 minute ago",
            ]),
            "\(sentence)"
        )
    }

    @Test("VoiceOver reads a session between tasks, an unnamed review and an idle agent")
    func spokenWithoutTasks() async throws {
        let between = Fixtures.agent(between: [Fixtures.session("after_review", silence: 60)])
        let quiet = Fixtures.agent(between: [Fixtures.session(silence: 60)])

        #expect(try await spoken(between) == "Claude, Between tasks, Running after_review, Last active 1 minute ago")
        #expect(try await spoken(quiet) == "Claude, Between tasks, Last active 1 minute ago")
        #expect(try await spoken(Fixtures.agent(status: "waiting")) == "Claude, Review, Waiting for review, No activity yet")
        #expect(try await spoken(Fixtures.agent(status: "idle")) == "Claude, Idle, No activity yet")
    }

    @Test(
        "every locale reads the step in its own words, with the time and no placeholder left",
        arguments: [
            ("de", "Implementiert", "Zwischen Aufgaben"),
            ("en", "Implementing", "Between tasks"),
            ("es", "Implementando", "Entre tareas"),
            ("fr", "Implémentation", "Entre deux tâches"),
            ("ja", "実装中", "タスク間"),
            ("pt", "A implementar", "Entre tarefas"),
            ("zh-Hans", "正在实现", "任务间隙"),
        ]
    )
    func everyLocale(identifier: String, step: String, between: String) async throws {
        let locale = Locale(identifier: identifier)
        let task = Fixtures.task("failed", silence: 60, startedAgo: 8 * Self.minute, failedHook: "after_doing")
        let all = try await rows([Fixtures.agent(tasks: [task], between: [Fixtures.session("after_review")])])

        let text = all.map { $0.spoken(in: locale, now: Self.moment) }.joined(separator: "\n")

        #expect(text.contains(step) && text.contains(between), "\(text)")
        #expect(text.contains("W2711 Task W2711") && text.contains("after_doing") && text.contains("after_review"), "\(text)")
        #expect(text.contains("8"), "\(text)")
        #expect(text.contains("%") == false && text.contains("{") == false, "\(text)")
    }

    // MARK: Helpers

    private static func roster(_ agents: [[String: Any]], receivedAt: Date = moment) async throws -> AgentRoster {
        AgentRoster(try await Fixtures.answer(agents), receivedAt: receivedAt)
    }

    /// The rows of an answer as it comes in, on a phone whose clock is right.
    private func rows(_ agents: [[String: Any]]) async throws -> [AgentRow] {
        try await Self.roster(agents).rows(at: Self.moment)
    }

    /// The chips of one agent's one task.
    private func chips(_ task: [String: Any]) async throws -> [AgentStepChip] {
        let row = try #require(try await rows([Fixtures.agent(tasks: [task])]).first)
        let line = try #require(row.lines.first)
        return line.chips
    }

    private func chipTexts(_ task: [String: Any], in locale: Locale = english) async throws -> [String] {
        try await chips(task).map { $0.text(in: locale, now: Self.moment) }
    }

    private static func texts(_ row: AgentRow) -> [[String]] {
        row.lines.map { $0.chips.map { $0.text(in: english, now: moment) } }
    }

    private func spoken(_ agent: [String: Any]) async throws -> String {
        let row = try #require(try await rows([agent]).first)
        return row.spoken(in: Self.english, now: Self.moment)
    }
}
