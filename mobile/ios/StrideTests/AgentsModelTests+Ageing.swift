import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// How the Agents tab's lights age while the list shows: when it reads the
/// list again, what each answer, failure and push does to a light, and the
/// races between them.
extension AgentsModelTests {
    private typealias Fixtures = AgentFixtures

    // MARK: What the lists say

    @Test("rows are ordered by who needs someone, as the server sends them")
    func serverOrder() async throws {
        let server = try AgentsServer([
            Fixtures.working("waiting_for_you", silence: 60, named: "Waiting"),
            Fixtures.working("failed", silence: 60, named: "Failed"),
            Fixtures.agent("Silent", stuck: true, tasks: [Fixtures.task("silent", silence: 2400)]),
            Fixtures.agent("Reviewing", status: "waiting", tasks: [Fixtures.task("quiet", silence: 600, in: "review")]),
            Fixtures.working("active", silence: 10, named: "Active"),
            Fixtures.agent("Idle", status: "idle"),
        ])
        let model = server.model()

        await model.load()

        #expect(model.agents.map(\.avatar.name) == ["Waiting", "Failed", "Silent", "Reviewing", "Active", "Idle"])
        #expect(model.agents.map(\.chip) == [
            .signal(.waitingForYou), .signal(.failed), .signal(.silent), .review, .signal(.active), .idle,
        ])
        #expect(model.busyCount == 5)
    }

    @Test("no live reporting keeps Stuck, and no time passing changes it or reads the list")
    func noLiveReportingStaysStuck() async throws {
        let server = try AgentsServer([Fixtures.agent(stuck: true, isLive: false, tasks: [Fixtures.task(nil)])])
        let model = server.model()
        await model.load()

        server.pass(to: 24 * 3600)
        await model.minutePassed(in: .active)

        #expect(model.agents.map(\.chip) == [.stuck])
        #expect(model.agents.first?.lines.map(\.chips) == [[.notReporting]])
        #expect(server.asks == 1)
    }

    @Test("a cached agent is not drawn Active, and is as old as its fetch")
    func cachedNotActive() async throws {
        let container = try TemporaryContainer()
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let cache = Cache(container: container.url, now: { server.now })
        await server.model(cache: cache).load()
        server.set(reachable: false)

        server.pass(to: 10)
        let soon = server.model(cache: cache)
        await soon.load()
        server.pass(to: 1801)
        let later = server.model(cache: cache)
        await later.load()

        #expect(soon.agents.map(\.chip) == [.signal(.quiet)])
        #expect(later.agents.map(\.chip) == [.signal(.silent)])
        withExtendedLifetime(container) {}
    }

    @Test("a cached list shown offline ages on while it shows, and the next answer puts its light right")
    func cachedAgesThenRecovers() async throws {
        let container = try TemporaryContainer()
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let cache = Cache(container: container.url, now: { server.now })
        await server.model(cache: cache).load()
        server.set(reachable: false)
        server.pass(to: 60)
        let model = server.model(cache: cache)
        await model.load()

        server.pass(to: 1801)
        await model.minutePassed(in: .active)
        #expect(model.agents.map(\.chip) == [.signal(.silent)])

        server.set(reachable: true)
        try server.set([Fixtures.working("active", silence: -1860)])
        server.pass(to: 1861)
        await model.minutePassed(in: .active)
        #expect(model.agents.map(\.chip) == [.signal(.active)])
        #expect(model.isOffline == false)
        withExtendedLifetime(container) {}
    }

    // MARK: The read before a light ages

    @Test("a row about to turn Quiet reads the list first and stays Active when the answer has a newer signal")
    func readsFirst() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()

        server.pass(to: 120)
        await model.minutePassed(in: .active)
        #expect(server.asks == 1)

        try server.set([Fixtures.working("active", silence: -115)])
        server.pass(to: 121)
        await model.minutePassed(in: .active)

        #expect(server.asks == 2)
        #expect(model.agents.map(\.chip) == [.signal(.active)])
    }

    @Test("a row whose new answer is still too old turns Quiet, and later Silent")
    func stillTooOld() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()

        server.pass(to: 121)
        try server.set([Fixtures.working("quiet", silence: 0)])
        await model.minutePassed(in: .active)
        #expect(model.agents.map(\.chip) == [.signal(.quiet)])
        #expect(server.asks == 2)

        server.pass(to: 1800)
        await model.minutePassed(in: .active)
        #expect(server.asks == 2)

        server.pass(to: 1801)
        try server.set([Fixtures.agent(stuck: true, tasks: [Fixtures.task("silent", silence: 0)])])
        await model.minutePassed(in: .active)
        #expect(model.agents.map(\.chip) == [.signal(.silent)])
        #expect(server.asks == 3)
    }

    @Test("a failed read lets the row turn Quiet, and the next minute asks again")
    func failedReadAges() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()

        server.set(reachable: false)
        server.pass(to: 121)
        await model.minutePassed(in: .active)
        #expect(model.agents.map(\.chip) == [.signal(.quiet)])
        #expect(model.isOffline)

        server.set(reachable: true)
        try server.set([Fixtures.working("active", silence: -175)])
        server.pass(to: 181)
        await model.minutePassed(in: .active)
        #expect(model.agents.map(\.chip) == [.signal(.active)])
        #expect(model.isOffline == false)
        #expect(server.asks == 3)
    }

    @Test("offline, a row ages at the limits with no read at all")
    func offlineAges() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let connection = ConnectivitySwitch(online: true)
        let model = server.model(connectivity: connection.connectivity)
        await model.load()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.listeners == 3 }
        connection.set(online: false)
        await waitUntil { model.isOnline == false }

        server.pass(to: 121)
        await model.minutePassed(in: .active)
        #expect(model.agents.map(\.chip) == [.signal(.quiet)])

        server.pass(to: 1801)
        await model.minutePassed(in: .active)
        #expect(model.agents.map(\.chip) == [.signal(.silent)])
        #expect(server.asks == 1)
    }

    @Test("ten rows about to age cause one read, and the one that did not signal is the one that turns Quiet")
    func tenRowsOneRead() async throws {
        let names = (0..<10).map { "Agent \($0)" }
        let server = try AgentsServer(names.map { Fixtures.working("active", silence: 0, named: $0) })
        let model = server.model()
        await model.load()

        server.pass(to: 125)
        try server.set(names.map { Fixtures.working($0 == "Agent 3" ? "quiet" : "active", silence: $0 == "Agent 3" ? 0 : -120, named: $0) })
        await model.minutePassed(in: .active)

        #expect(server.asks == 2)
        #expect(model.agents.filter { $0.chip == .signal(.quiet) }.map(\.avatar.name) == ["Agent 3"])
        #expect(model.agents.count { $0.chip == .signal(.active) } == 9)
    }

    @Test(
        "no second read within the same minute: the light holds until the next one",
        arguments: [(1.0, 2), (30, 2), (58, 2), (59, 3), (60, 3)]
    )
    func oneReadAMinute(after: TimeInterval, asks: Int) async throws {
        let agents = ["Claude", "Codex"]
        let server = try AgentsServer(agents.map { Fixtures.working("active", silence: 0, named: $0) })
        let model = server.model()
        await model.load()
        // Codex's newer signal runs out just after the first read.
        try server.set([
            Fixtures.working("active", silence: -121, named: "Claude"),
            Fixtures.working("active", silence: -1, named: "Codex"),
        ])
        server.pass(to: 121)
        await model.minutePassed(in: .active)
        #expect(server.asks == 2)

        try server.set(agents.map { Fixtures.working("active", silence: -180, named: $0) })
        server.pass(to: 121 + after)
        await model.minutePassed(in: .active)

        #expect(server.asks == asks)
        #expect(model.agents.map(\.chip) == [.signal(.active), .signal(.active)])
    }

    @Test("a list just loaded for another reason is not read again within the minute")
    func loadCountsAsAsked() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 115)])
        let model = server.model()
        await model.load()

        server.pass(to: 10)
        await model.minutePassed(in: .active)
        #expect(server.asks == 1)
        #expect(model.agents.map(\.chip) == [.signal(.active)])

        server.pass(to: 60)
        await model.minutePassed(in: .active)
        #expect(server.asks == 2)
    }

    @Test("a phone's clock set back after a read does not stop the reads for as long as it went back")
    func clockSetBack() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let live = ManualLive()
        let model = server.model(live: live)
        server.pass(to: 7200)
        await model.load()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        server.pass(to: 0)
        live.continuation.yield(.agents(try await Fixtures.answer([Fixtures.working("active", silence: 0, named: "Codex")])))
        await waitUntil { model.agents.first?.avatar.name == "Codex" }

        server.pass(to: 121)
        await model.minutePassed(in: .active)

        #expect(server.asks == 2)
    }

    @Test("an agent that sends a heartbeat every minute for an hour is never drawn Quiet, at no more than a read a minute")
    func anHourOfHeartbeats() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 10)])
        let model = server.model()
        await model.load()
        var drawn: Set<AgentChip> = []

        for minute in 1...60 {
            let passed = TimeInterval(minute * 60)
            // Its last heartbeat came ten seconds ago.
            try server.set([Fixtures.working("active", silence: 10 - passed)])
            server.pass(to: passed)
            await model.minutePassed(in: .active)
            drawn.formUnion(model.agents.map(\.chip))
        }

        #expect(drawn == [.signal(.active)])
        #expect((2...61).contains(server.asks), "\(server.asks) reads")
    }

    @Test("an agent that stops its heartbeats goes from Active to Quiet and Silent by itself, and back with its next one")
    func stopsAndStarts() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()
        var drawn: [AgentChip] = []

        for minute in 1...32 {
            server.pass(to: TimeInterval(minute * 60))
            let signal = minute > 30 ? "silent" : minute > 2 ? "quiet" : "active"
            try server.set([Fixtures.working(signal, silence: 0)])
            await model.minutePassed(in: .active)
            drawn += model.agents.map(\.chip).filter { $0 != drawn.last }
        }
        #expect(drawn == [.signal(.active), .signal(.quiet), .signal(.silent)])

        try server.set([Fixtures.working("active", silence: -33 * 60)])
        server.pass(to: 33 * 60)
        await model.load()
        #expect(model.agents.map(\.chip) == [.signal(.active)])
    }

    @Test("the read replaces the saved list")
    func ageingReadIsSaved() async throws {
        let container = try TemporaryContainer()
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let cache = Cache(container: container.url, now: { server.now })
        let model = server.model(cache: cache)
        await model.load()

        let newer = [Fixtures.working("active", silence: -115)]
        try server.set(newer)
        server.pass(to: 121)
        await model.minutePassed(in: .active)

        let saved = try #require(try await cache.cached(.agents))
        #expect(saved.value == (try await Fixtures.answer(newer)))
        #expect(saved.fetchedAt == server.now)
        withExtendedLifetime(container) {}
    }

    // MARK: Off the screen

    @Test("no read and no ageing while the app is in the background, and both on coming back")
    func inTheBackground() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()

        server.pass(to: 600)
        await model.minutePassed(in: .background)
        #expect(server.asks == 1)
        #expect(model.agents.map(\.chip) == [.signal(.active)])

        try server.set([Fixtures.working("quiet", silence: 0)])
        await model.minutePassed(in: .active)
        #expect(server.asks == 2)
        #expect(model.agents.map(\.chip) == [.signal(.quiet)])
    }

    @Test("an app that is not active but still shows, as under a system alert, reads and ages")
    func inactiveStillShows() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()

        server.pass(to: 121)
        try server.set([Fixtures.working("quiet", silence: 0)])
        await model.minutePassed(in: .inactive)

        #expect(server.asks == 2)
        #expect(model.agents.map(\.chip) == [.signal(.quiet)])
    }

    @Test("a read left on its way as the app went to the back is not waited for: coming back asks anew", arguments: [false, true])
    func readLeftBehind(loadsFirst: Bool) async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()
        server.holdNext()
        server.pass(to: 121)
        let minute = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()
        await model.minutePassed(in: .background)

        // Ten minutes on, the agent still works and the old read never answered.
        server.pass(to: 721)
        try server.set([Fixtures.working("active", silence: -720)])
        if loadsFirst { await model.load() }
        await model.minutePassed(in: .active)
        #expect(server.asks == 3)
        #expect(model.agents.map(\.chip) == [.signal(.active)])

        try server.set([Fixtures.working("quiet", silence: 0)])
        server.gate.open()
        await minute.value
        #expect(model.agents.map(\.chip) == [.signal(.active)])
    }

    @Test("a pull to refresh does not wait for a light's read that set out a minute ago: it asks anew")
    func refreshPastAStuckRead() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()
        server.holdNext()
        server.pass(to: 121)
        let minute = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()

        server.pass(to: 181)
        try server.set([Fixtures.working("active", silence: -180)])
        await model.refresh()
        #expect(server.asks == 3)
        #expect(model.agents.map(\.chip) == [.signal(.active)])

        // The old read still waits, and the next pull does not join it either.
        server.pass(to: 185)
        await model.refresh()
        #expect(server.asks == 4)

        server.gate.open()
        await minute.value
    }

    @Test("a pull to refresh just after the connection returned does not wait for the read stuck on the old one")
    func refreshAfterReconnecting() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let connection = ConnectivitySwitch(online: true)
        let model = server.model(connectivity: connection.connectivity)
        await model.load()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.listeners == 3 }
        server.holdNext()
        server.pass(to: 121)
        let minute = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()

        connection.set(online: false)
        await waitUntil { model.isOnline == false }
        server.pass(to: 130)
        try server.set([Fixtures.working("active", silence: -130)])
        connection.set(online: true)
        await waitUntil { model.agents.map(\.chip) == [.signal(.active)] && server.asks == 3 }

        server.pass(to: 140)
        await model.refresh()
        #expect(server.asks == 4)
        #expect(model.agents.map(\.chip) == [.signal(.active)])

        server.gate.open()
        await minute.value
    }

    @Test("a load that runs as the minute passes joins its read, before that read has set out")
    func loadJoinsAtOnce() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()
        server.pass(to: 121)

        let minute = Task { await model.minutePassed(in: .active) }
        let back = Task { await model.load() }
        await minute.value
        await back.value

        #expect(server.asks == 2)
    }

    @Test("a read a newer one overtook changes nothing, whether it fails or answers first", arguments: [false, true])
    func overtakenRead(answers: Bool) async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()
        server.holdNext()
        server.pass(to: 121)
        let old = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()
        await model.minutePassed(in: .background)
        server.holdNext()
        server.pass(to: 181)
        let new = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()

        try server.set([Fixtures.working("quiet", silence: 0, named: "Old")])
        server.set(reachable: answers)
        server.gate.open()
        await old.value
        #expect(model.isOffline == false)
        #expect(model.agents.map(\.avatar.name) == ["Claude"])
        #expect(model.agents.map(\.chip) == [.signal(.active)])

        try server.set([Fixtures.working("active", silence: -180, named: "New")])
        server.set(reachable: true)
        server.gate.open()
        await new.value
        #expect(model.agents.map(\.avatar.name) == ["New"])
    }

    @Test("no read while the list is off screen: one whose task ended as the minute passed asks nothing")
    func listGone() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()
        server.pass(to: 600)

        // Cancelled before it starts, as the list's task is when it goes.
        let leaving = Task { await model.minutePassed(in: .active) }
        leaving.cancel()
        await leaving.value

        #expect(server.asks == 1)
        #expect(model.agents.map(\.chip) == [.signal(.active)])
    }

    @Test("following the channel alone reads nothing as the time passes")
    func observingAloneReadsNothing() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let connection = ConnectivitySwitch(online: true)
        let model = server.model(live: ManualLive(), connectivity: connection.connectivity)
        await model.load()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.listeners == 3 }

        server.pass(to: 3600)
        await settle()

        #expect(server.asks == 1)
    }

    @Test("a minute before any list shows asks nothing")
    func nothingShown() async throws {
        let server = try AgentsServer([])
        let model = server.model()

        await model.minutePassed(in: .active)

        #expect(server.asks == 0)
        #expect(model.state == .loading)
    }

    // MARK: Races

    @Test("leaving the list while its read is on the way does not fail the read")
    func leavingMidRead() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()
        server.failCancelled()
        server.holdNext()
        server.pass(to: 121)
        let minute = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()

        try server.set([Fixtures.working("active", silence: -120)])
        minute.cancel()
        server.gate.open()
        await minute.value

        #expect(model.agents.map(\.chip) == [.signal(.active)])
        #expect(model.isOffline == false)
    }

    @Test("a light holds while its read is on the way, and ages when the read takes a whole minute")
    func slowRead() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()
        server.holdNext()
        server.pass(to: 121)
        let minute = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()

        server.pass(to: 150)
        await model.minutePassed(in: .active)
        #expect(model.agents.map(\.chip) == [.signal(.active)])
        server.pass(to: 181)
        await model.minutePassed(in: .active)
        #expect(model.agents.map(\.chip) == [.signal(.quiet)])
        #expect(server.asks == 2)

        try server.set([Fixtures.working("active", silence: -180)])
        server.gate.open()
        await minute.value
        #expect(model.agents.map(\.chip) == [.signal(.active)])
    }

    @Test("a push that lands during the read is not replaced by the read's older answer")
    func pushDuringRead() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let live = ManualLive()
        let model = server.model(live: live)
        await model.load()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        server.holdNext()
        server.pass(to: 121)
        let minute = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()

        live.continuation.yield(.agents(try await Fixtures.answer([Fixtures.working("waiting_for_you", silence: -121)])))
        await waitUntil { model.agents.first?.chip == .signal(.waitingForYou) }
        server.gate.open()
        await minute.value

        #expect(model.agents.map(\.chip) == [.signal(.waitingForYou)])
    }

    @Test("a sign-out during the read drops its answer, and the next person's list is asked for at once")
    func signOutDuringRead() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()
        server.holdNext()
        server.pass(to: 121)
        let minute = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()

        model.forget()
        await model.minutePassed(in: .active)
        #expect(server.asks == 2)
        try server.set([Fixtures.working("active", silence: -121, named: "Codex")])
        await model.load()
        #expect(server.asks == 3)
        #expect(model.agents.map(\.avatar.name) == ["Codex"])

        try server.set([Fixtures.working("active", silence: -121, named: "Claude")])
        server.gate.open()
        await minute.value
        #expect(model.agents.map(\.avatar.name) == ["Codex"])
    }

    @Test("coming back to the app while a light's read is on the way waits for that read")
    func loadJoinsTheRead() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0)])
        let model = server.model()
        await model.load()
        server.holdNext()
        server.pass(to: 121)
        let minute = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()

        let back = Task { await model.load() }
        await settle()
        #expect(server.asks == 2)
        try server.set([Fixtures.working("active", silence: -120)])
        server.gate.open()
        await back.value
        await minute.value

        #expect(server.asks == 2)
        #expect(model.agents.map(\.chip) == [.signal(.active)])
    }
}
