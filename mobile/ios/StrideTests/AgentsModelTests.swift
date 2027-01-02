import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// What the Agents tab shows: each agent's pill from the roster's fields,
/// the open goals with their progress, the switch, the live roster, and what
/// it shows offline.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AgentsModelTests {
    private nonisolated static let english = Locale(identifier: "en")
    /// Claude Opus 4.6's last activity in the fixture.
    private nonisolated static let claudeActive = Date(timeIntervalSince1970: 1_795_166_042)
    private nonisolated static let fetched = Date(timeIntervalSince1970: 1_795_000_000)

    @Test(
        "maps each agent whose tasks send no signal to its status chip",
        arguments: [
            ("working", false, false, AgentChip.doing),
            ("waiting", false, false, .review),
            ("idle", false, false, .idle),
            ("idle", false, true, .dormant),
            ("working", true, false, .stuck),
            ("waiting", true, false, .stuck),
            ("a_future_status", false, false, .idle),
        ]
    )
    func chips(status: String, stuck: Bool, dormant: Bool, chip: AgentChip) async throws {
        let data = try Self.data { agents, _ in
            agents[0]["status"] = status
            agents[0]["stuck"] = stuck
            agents[0]["dormant"] = dormant
            agents[0]["current_tasks"] = [[String: Any]]()
        }
        let model = AgentsModel(api: Self.api(data))

        await model.load()

        let first = try #require(model.agents.first)
        #expect(first.chip == chip)
        #expect(first.isBusy == (status == "working" || status == "waiting"))
    }

    @Test("each pill reads its state in words, in its status colour")
    func chipLabels() {
        let labels = [AgentChip.stuck, .doing, .review, .idle, .dormant, .between].map { $0.label.resolved(in: Self.english) }
        let tones = [AgentChip.stuck, .doing, .review, .idle, .dormant, .between].map(\.tone)

        #expect(labels == ["Stuck", "Doing", "Review", "Idle", "Dormant", "Between tasks"])
        #expect(tones == [.blocked, .doing, .review, .backlog, .backlog, .doing])
    }

    @Test("the fixture's roster: who works on what, how many are busy, and its goal")
    func roster() async throws {
        let model = AgentsModel(api: FixtureAPI().client, now: { Self.claudeActive })
        #expect(model.state == .loading)

        await model.load()

        #expect(model.state == .roster)
        #expect(model.agents.map(\.avatar.name) == ["Claude Opus 4.6", "Codex"])
        #expect(model.agents.map(\.id) == ["12/Claude Opus 4.6", "-/Codex"])
        #expect(model.agents.map(\.chip) == [.signal(.active), .idle])
        #expect(model.busyCount == 1)
        #expect(
            model.busySummary?.resolved(in: Self.english)
                == "1 of 2 busy"
        )
        #expect(model.showsWorkingNow)
        #expect(model.showsGoals)
        #expect(model.goalsHeading.resolved(in: Self.english) == "Goals · 1 open")
        let claude = try #require(model.agents.first)
        #expect(claude.lines.map(\.identifier) == ["W2711", "W2709"])
        #expect(claude.lines.first?.title == "Add the member table")
        #expect(claude.lines.first?.route == .task(TaskTarget(taskID: 4711, boardID: 55)))
        #expect(claude.lines.first?.chips.first?.text(in: Self.english, now: Self.claudeActive).hasPrefix("Implementing · ") == true)
        #expect(claude.lines.last?.chips == [.waitingForReview])
        #expect(claude.activity(in: Self.english, now: Self.claudeActive.addingTimeInterval(22 * 60)) == "Last active 22 minutes ago")
        #expect(model.agents.last?.lines.isEmpty == true)
        #expect(model.agents.last?.note(in: Self.english) == nil)

        let goal = try #require(model.goals.first)
        #expect(goal.id == 4790)
        #expect(goal.card == GoalCardContent(
            identifier: "G88",
            title: "Organization members",
            progress: ProgressCounts(total: 9, done: 4, review: 1, doing: 1, blocked: 0),
            waitingOnYou: 1,
            hookFailed: false
        ))
    }

    @Test("an agent waiting on a review says so, and one with no activity says that")
    func summaries() async throws {
        let data = try Self.data { agents, _ in
            agents[0]["status"] = "waiting"
            agents[0]["current_tasks"] = [[String: Any]]()
            agents[1]["last_active_at"] = NSNull()
        }
        // Before Codex's idle_until, which only the phone's clock counts
        // towards here.
        let model = AgentsModel(api: Self.api(data), now: { Self.claudeActive })

        await model.load()

        #expect(model.agents.first?.note(in: Self.english) == "Waiting for review")
        #expect(model.agents.last?.activity(in: Self.english, now: Self.fetched) == "No activity yet")
        #expect(model.busyCount == 1)
    }

    @Test("an agent stuck for exactly 60 minutes shows Stuck and how long it has been quiet")
    func stuckAtSixtyMinutes() async throws {
        let data = try Self.data { agents, _ in
            var held = try #require(agents[0]["current_tasks"] as? [[String: Any]])
            held[0]["signal"] = NSNull()
            held[0]["last_signal_at"] = NSNull()
            agents[0]["current_tasks"] = held
            agents[0]["live_reporting"] = false
            agents[0]["stuck"] = true
        }
        let model = AgentsModel(api: Self.api(data))

        await model.load()

        let claude = try #require(model.agents.first)
        #expect(claude.chip == .stuck)
        #expect(claude.lines.first?.chips == [.notReporting])
        // Still busy, and still on its task: Stuck says it has gone quiet there.
        #expect(claude.isBusy)
        #expect(claude.lines.first?.title == "Add the member table")
        #expect(claude.activity(in: Self.english, now: Self.claudeActive.addingTimeInterval(60 * 60)) == "Last active 1 hour ago")
    }

    @Test("a last activity after now, from a clock running ahead, reads as now")
    func clockAhead() async {
        let model = AgentsModel(api: FixtureAPI().client)
        await model.load()

        #expect(model.agents.first?.activity(in: Self.english, now: Self.claudeActive.addingTimeInterval(-90)) == "Last active now")
    }

    @Test("a goal with a failed hook shows Hook failed")
    func hookFailed() async throws {
        let data = try Self.data { _, goals in goals[0]["hook_failed"] = true }
        let model = AgentsModel(api: Self.api(data))

        await model.load()

        let goal = try #require(model.goals.first)
        #expect(goal.card.hookFailed)
        #expect(model.goals.first?.card.identifier == "G88")
    }

    @Test("tapping a goal opens its Goal status screen by the goal's id")
    func goalRoute() async throws {
        let model = AgentsModel(api: FixtureAPI().client)
        let router = AppRouter(api: nil)
        await model.load()
        let goal = try #require(model.goals.first)

        router.select(.agents)
        router.push(goal.route, on: .agents)

        #expect(goal.route == .goal(4790))
        #expect(router.paths[.agents] == [.goal(4790)])
    }

    @Test("no agents shows the empty state, dropping the goals an earlier roster showed")
    func empty() async throws {
        let full = try Self.data()
        let none = Data(#"{"data": {"agents": [], "goals": []}}"#.utf8)
        let emptied = OSAllocatedUnfairLock(initialState: false)
        let api = FixtureAPI(answering: { id in
            guard id == Operations.ListMyAgents.id else { return nil }
            return emptied.withLock { $0 } ? none : full
        }).client
        let model = AgentsModel(api: api)
        await model.load()
        #expect(model.goals.isEmpty == false)
        emptied.withLock { $0 = true }

        await model.load()

        #expect(model.state == .empty)
        #expect(model.busyCount == 0)
        #expect(model.goals.isEmpty)
        #expect(model.showsWorkingNow == false)
        #expect(model.showsGoals == false)
    }

    @Test("goals with no agents still show, without the Working now list")
    func goalsWithoutAgents() async throws {
        let data = try Self.data { agents, _ in agents = [] }
        let model = AgentsModel(api: Self.api(data))

        await model.load()

        #expect(model.state == .roster)
        #expect(model.agents.isEmpty)
        #expect(model.goals.count == 1)
        #expect(model.showsWorkingNow == false)
        #expect(model.showsGoals)
    }

    @Test("the switch starts on Agents, counts the targets and the open goals, and a sign-out puts it back")
    func switchSides() async {
        let model = AgentsModel(api: FixtureAPI().client)
        #expect(model.side == .agents)
        #expect(AgentsSide.allCases.map(model.count(for:)) == [nil, nil, nil])

        await model.load()
        #expect(AgentsSide.allCases.map(model.count(for:)) == [nil, nil, nil])
        await model.targets.load()
        #expect(AgentsSide.allCases.map(model.count(for:)) == [nil, 2, nil])
        await model.goalList.load()
        #expect(AgentsSide.allCases.map(model.count(for:)) == [nil, 2, 14])
        #expect(AgentsSide.allCases.map { $0.label.resolved(in: Self.english) } == ["Agents", "Targets", "Goals"])

        model.side = .targets
        #expect(model.side == .targets)
        model.side = .goals
        #expect(model.side == .goals)

        model.forget()
        #expect(model.side == .agents)
        #expect(AgentsSide.allCases.map(model.count(for:)) == [nil, nil, nil])
    }

    @Test("a live update moves an agent to Idle")
    func liveToIdle() async throws {
        let live = ManualLive()
        let model = AgentsModel(api: FixtureAPI().client, live: live, connectivity: ConnectivitySwitch(online: true).connectivity)
        await model.load()
        #expect(model.agents.first?.chip == .signal(.active))
        let observing = Task { await model.observe() }
        defer { observing.cancel() }

        let idle = try await Self.roster(Self.data { agents, _ in
            agents[0]["status"] = "idle"
            agents[0]["current_tasks"] = [[String: Any]]()
        })
        live.continuation.yield(.agents(idle))
        await waitUntil { model.agents.first?.chip == .idle }

        #expect(model.busyCount == 0)
        #expect(model.agents.first?.lines.isEmpty == true)
        #expect(model.isLive)
    }

    @Test("an agent that claims a task while the tab is open shows it at once")
    func liveClaim() async throws {
        let live = ManualLive()
        let model = AgentsModel(api: FixtureAPI().client, live: live, connectivity: ConnectivitySwitch(online: true).connectivity)
        await model.load()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }

        let claimed = try await Self.roster(Self.data { agents, _ in
            agents[1]["status"] = "working"
            agents[1]["live_reporting"] = true
            agents[1]["current_tasks"] = [AgentFixtures.task("active", silence: 0, named: "W2712")]
        })
        live.continuation.yield(.agents(claimed))
        await waitUntil { model.agents.last?.chip == .signal(.active) }

        #expect(model.agents.last?.lines.map(\.title) == ["Task W2712"])
        #expect(model.busyCount == 2)
    }

    @Test("a live update moves a task to its next step")
    func liveStep() async throws {
        func sent(_ step: String, startedAgo: TimeInterval) async throws -> Components.Schemas.MeAgents {
            let task = AgentFixtures.task("active", silence: 0, step: step, startedAgo: startedAgo)
            return try await AgentFixtures.answer([AgentFixtures.agent(tasks: [task])])
        }
        let live = ManualLive()
        let model = AgentsModel(api: FixtureAPI().client, live: live, now: { AgentFixtures.moment })
        let following = Task { await model.followLive() }
        defer { following.cancel() }

        live.continuation.yield(.agents(try await sent("implementation", startedAgo: 600)))
        await waitUntil { Self.step(of: model) == "Implementing · 10 min" }
        live.continuation.yield(.agents(try await sent("after_doing", startedAgo: 0)))
        await waitUntil { Self.step(of: model) == "after_doing · 0 min" }

        #expect(Self.step(of: model) == "after_doing · 0 min")
    }

    @Test(
        "a between-tasks session counts as busy, whatever status its agent has",
        arguments: ["idle", "working", "a_future_status"]
    )
    func betweenTasksIsBusy(status: String) async throws {
        let model = try Self.model([
            AgentFixtures.agent(status: status, between: [AgentFixtures.session("after_review")]),
            AgentFixtures.agent("Codex", status: "idle"),
        ])

        await model.load()

        #expect(model.agents.map(\.chip) == [.between, .idle])
        #expect(model.busySummary?.resolved(in: Self.english) == "1 of 2 busy")
    }

    @Test("an agent counts once, with two sessions between tasks or with a task beside one")
    func countsAgentsNotRows() async throws {
        let model = try Self.model([
            AgentFixtures.agent(between: [AgentFixtures.session("after_goal"), AgentFixtures.session()]),
            AgentFixtures.agent(
                "Codex",
                tasks: [AgentFixtures.task("active", silence: 0)],
                between: [AgentFixtures.session()]
            ),
            AgentFixtures.agent("Aider", status: "idle"),
        ])

        await model.load()

        #expect(model.agents.map(\.avatar.name) == ["Claude", "Claude", "Codex", "Codex", "Aider"])
        #expect(model.busyCount == 2)
        #expect(model.busySummary?.resolved(in: Self.english) == "2 of 3 busy")
    }

    @Test("a live roster that lands during a reload is not replaced by the reload's older answer")
    func liveDuringReloadKept() async throws {
        let idle = try await Self.roster(Self.data { agents, _ in
            agents[0]["status"] = "idle"
            agents[0]["current_tasks"] = [[String: Any]]()
        })
        let gate = DispatchSemaphore(value: 0)
        let asking = OSAllocatedUnfairLock(initialState: false)
        let api = FixtureAPI(isOffline: {
            asking.withLock { $0 = true }
            gate.wait()
            return false
        })
        let live = ManualLive()
        let model = AgentsModel(api: api.client, live: live, connectivity: ConnectivitySwitch(online: true).connectivity)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }

        // The reload has asked; the live roster arrives before its answer.
        let reload = Task { await model.load() }
        do {
            defer { gate.signal() }
            await waitUntil { asking.withLock { $0 } }
            live.continuation.yield(.agents(idle))
            await waitUntil { model.agents.first?.chip == .idle }
        }
        await reload.value

        #expect(model.agents.first?.chip == .idle)
    }

    @Test("a load error falls back to the cached roster, with when it was fetched")
    func offlineShowsCache() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let online = AgentsModel(api: FixtureAPI().client, cache: cache, now: { Self.fetched })
        await online.load()
        #expect(online.offlineBanner == nil)
        #expect(online.isLive)

        let unreachable = FixtureAPI(unreachable: [Operations.ListMyAgents.id]).client
        // Within Codex's day, or it would stand under the line.
        let offline = AgentsModel(api: unreachable, cache: cache, now: { Self.fetched.addingTimeInterval(3600) })
        await offline.load()

        #expect(offline.agents.map(\.avatar.name) == ["Claude Opus 4.6", "Codex"])
        #expect(offline.goals.count == 1)
        #expect(offline.isOffline)
        #expect(offline.isLive == false)
        #expect(offline.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
        withExtendedLifetime(container) {}
    }

    @Test("a failed reload keeps the roster shown and marks it offline")
    func failedReloadKeeps() async {
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let model = AgentsModel(api: FixtureAPI(isOffline: { isOffline.withLock { $0 } }).client, now: { Self.fetched })
        await model.load()

        isOffline.withLock { $0 = true }
        await model.load()

        #expect(model.agents.count == 2)
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))

        isOffline.withLock { $0 = false }
        await model.load()
        #expect(model.isOffline == false)
    }

    @Test("offline with nothing saved says so, rather than loading for ever")
    func nothingSaved() async {
        let model = AgentsModel(api: FixtureAPI(unreachable: [Operations.ListMyAgents.id]).client)

        await model.load()

        #expect(model.state == .nothingSaved)
        #expect(model.offlineBanner == nil)
    }

    @Test("a live roster that arrives after a sign-out is neither shown nor kept, and the follow ends")
    func liveAfterForgetDropped() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let live = ManualLive()
        let model = AgentsModel(api: FixtureAPI().client, cache: cache, live: live, now: { Self.fetched })
        let following = Task { await model.followLive() }

        live.continuation.yield(.agents(try await Self.roster(Self.data())))
        await waitUntil { model.agents.count == 2 }

        model.forget()
        try await cache.wipe()
        live.continuation.yield(.agents(try await Self.roster(Self.data())))
        await following.value

        #expect(model.agents.isEmpty)
        #expect(model.goals.isEmpty)
        #expect(model.state == .loading)
        #expect(try await cache.cached(.agents) == nil)
        withExtendedLifetime(container) {}
    }

    @Test("a sign-out drops the roster the router's Agents tab shows")
    func signOutClears() async {
        let router = AppRouter(api: FixtureAPI().client)
        await router.agents.load()
        #expect(router.agents.agents.count == 2)

        router.follow(.signIn)

        #expect(router.agents.agents.isEmpty)
        #expect(router.agents.state == .loading)
    }

    @Test("every locale reads the busy count and the last activity in full", arguments: ["de", "en", "es", "fr", "ja", "pt", "zh"])
    func everyLocale(identifier: String) async throws {
        let locale = Locale(identifier: identifier)
        let model = AgentsModel(api: FixtureAPI().client, now: { Self.claudeActive })
        await model.load()
        let claude = try #require(model.agents.first)

        let busy = try #require(model.busySummary).resolved(in: locale)
        let activity = claude.activity(in: locale, now: Self.claudeActive.addingTimeInterval(22 * 60))

        for text in [busy, activity] {
            #expect(text.contains("%") == false, "\(identifier): \(text)")
            #expect(text.contains("{") == false, "\(identifier): \(text)")
        }
        #expect(busy.contains("1") && busy.contains("2"), "\(identifier): \(busy)")
        #expect(activity.contains("22"), "\(identifier): \(activity)")
    }

    // MARK: Fixtures

    /// The `listMyAgents` fixture's body with `edit` applied to its agents and goals.
    private static func data(
        editing edit: (inout [[String: Any]], inout [[String: Any]]) throws -> Void = { _, _ in }
    ) throws -> Data {
        let fixture = try FixtureAPI.fixture(named: Operations.ListMyAgents.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var body = try #require(root["data"] as? [String: Any])
        var agents = try #require(body["agents"] as? [[String: Any]])
        var goals = try #require(body["goals"] as? [[String: Any]])
        try edit(&agents, &goals)
        body["agents"] = agents
        body["goals"] = goals
        root["data"] = body
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// A model whose answer has `agents`, read as the server sent it.
    private static func model(_ agents: [[String: Any]]) throws -> AgentsModel {
        AgentsModel(api: api(try AgentFixtures.data(agents)), now: { AgentFixtures.moment })
    }

    /// The first task's step and time as its chip says them.
    private static func step(of model: AgentsModel) -> String? {
        model.agents.first?.lines.first?.chips.first?.text(in: english, now: AgentFixtures.moment)
    }

    private static func api(_ data: Data) -> some StrideAPI {
        FixtureAPI(replacing: [Operations.ListMyAgents.id: data]).client
    }

    /// The roster `data` decodes to, as the client reads it.
    private static func roster(_ data: Data) async throws -> Components.Schemas.MeAgents {
        try await api(data).listMyAgents().ok.body.json.data
    }
}
