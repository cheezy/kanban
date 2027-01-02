import Foundation
import os
import SwiftUI
import Testing

@testable import Stride
@testable import StrideKit

/// The line under Working now: which idle agents stand under it and when they
/// go there, what the count leaves out, and what opens and closes its list.
/// The times are seconds after `AgentFixtures.moment`.
extension AgentsModelTests {
    private typealias Fixtures = AgentFixtures
    private nonisolated static let words = Locale(identifier: "en")

    /// The names in Working now and under the line.
    private struct Lists: Equatable, CustomStringConvertible {
        let shown: [String]
        let under: [String]

        var description: String { "shown \(shown), under \(under)" }
    }

    private static func lists(_ model: AgentsModel) -> Lists {
        Lists(shown: model.agents.map(\.avatar.name), under: model.older?.rows.map(\.avatar.name) ?? [])
    }

    private static func line(_ model: AgentsModel) -> String? { model.older?.line.resolved(in: words) }

    private static func busy(_ model: AgentsModel) -> String? { model.busySummary?.resolved(in: words) }

    // MARK: Who stands under the line

    @Test("An agent past its idle_until is under the line and the others are in Working now")
    func pastIsUnderTheLine() async throws {
        let model = try AgentsServer([
            Fixtures.working("active", silence: 10),
            Fixtures.agent("Codex", status: "idle"),
            Fixtures.idle("Cursor", until: 3600),
            Fixtures.idle("Aider", until: -60),
        ]).model()

        await model.load()

        #expect(Self.lists(model) == Lists(shown: ["Claude", "Codex", "Cursor"], under: ["Aider"]))
        #expect(Self.line(model) == "Show 1 not seen in 24 hours")
        #expect(model.older?.rows.map(\.chip) == [.idle])
    }

    @Test(
        "An agent is shown at its idle_until and folded one second later",
        arguments: [(0, false), (0.9, false), (1, true), (1.1, true)]
    )
    func boundary(seconds: TimeInterval, isUnder: Bool) async throws {
        let server = try AgentsServer([Fixtures.idle("Aider", until: 0)])
        server.pass(to: seconds)
        let model = server.model()

        await model.load()

        #expect(Self.lists(model) == (isUnder ? Lists(shown: [], under: ["Aider"]) : Lists(shown: ["Aider"], under: [])))
    }

    @Test("an idle_until inside a second counts from that second's start, as the server compares it", arguments: [(0.9, false), (1, true)])
    func boundaryInsideASecond(seconds: TimeInterval, isUnder: Bool) async throws {
        let server = try AgentsServer([Fixtures.agent("Aider", status: "idle", idleUntil: "2026-11-20T09:15:00.500Z")])
        server.pass(to: seconds)
        let model = server.model()

        await model.load()

        #expect(Self.lists(model).under == (isUnder ? ["Aider"] : []))
    }

    @Test("With no older agent there is no line")
    func noLine() async throws {
        let model = try AgentsServer([Fixtures.working("active", silence: 10), Fixtures.idle("Aider", until: 3600)]).model()

        await model.load()

        #expect(model.older == nil)
        #expect(Self.lists(model).shown == ["Claude", "Aider"])
    }

    @Test(
        "With only older agents the line shows, and neither the empty text nor the busy count",
        arguments: [false, true]
    )
    func onlyOlder(hasGoals: Bool) async throws {
        let goals = hasGoals ? [try Self.goal()] : []
        let model = try AgentsServer([Fixtures.idle("Aider", until: -60), Fixtures.idle("Cursor", until: -90)], goals: goals).model()

        await model.load()

        #expect(model.state == .roster)
        #expect(model.showsWorkingNow)
        #expect(Self.line(model) == "Show 2 not seen in 24 hours")
        #expect(model.busySummary == nil)
        #expect(model.showsGoals == hasGoals)
    }

    @Test("The busy count leaves the older agents out")
    func busyCountLeavesOlderOut() async throws {
        let model = try AgentsServer([
            Fixtures.working("active", silence: 10),
            Fixtures.idle("Codex", until: 3600),
            Fixtures.idle("Aider", until: -60),
            Fixtures.idle("Cursor", until: -90),
        ]).model()

        await model.load()

        #expect(Self.busy(model) == "1 of 2 busy")
    }

    @Test("the last agent in Working now going under the line takes the busy count with it")
    func lastShownAgentFolds() async throws {
        let server = try AgentsServer([Fixtures.idle("Codex", until: 60), Fixtures.idle("Aider", until: -60)])
        let model = server.model()
        await model.load()
        try #require(Self.busy(model) == "0 of 1 busy")

        server.pass(to: 61)
        await model.minutePassed(in: .active)

        #expect(Self.lists(model) == Lists(shown: [], under: ["Codex", "Aider"]))
        #expect(model.busySummary == nil)
        #expect(model.state == .roster)
    }

    @Test("an agent whose activity nobody knows, which the server sends with 1970, is under the line")
    func unknownActivity() async throws {
        let model = try AgentsServer([Fixtures.agent("Cursor", status: "idle", idleUntil: "1970-01-01T00:00:00Z")]).model()

        await model.load()

        #expect(Self.lists(model) == Lists(shown: [], under: ["Cursor"]))
    }

    @Test("an agent between tasks is never under the line, whatever idle_until it was sent with")
    func betweenTasksStays() async throws {
        let model = try AgentsServer([
            Fixtures.agent(status: "idle", idleUntil: "2026-11-19T09:15:00Z", between: [Fixtures.session("after_goal")]),
        ]).model()

        await model.load()

        #expect(Self.lists(model) == Lists(shown: ["Claude"], under: []))
        #expect(Self.busy(model) == "1 of 1 busy")
    }

    // MARK: Two agents with one name

    @Test("two older agents with one name and different owners are two rows under the line")
    func oneNameTwoOwners() async throws {
        let model = try AgentsServer([
            Fixtures.idle("Aider", owner: 12, until: -60),
            Fixtures.idle("Aider", owner: 13, until: -90),
        ]).model()

        await model.load()

        #expect(model.older?.rows.map(\.id) == ["12/Aider", "13/Aider"])
        #expect(Self.line(model) == "Show 2 not seen in 24 hours")
    }

    @Test("when one of two agents with one name works again, only that owner's leaves the line")
    func oneNameOneWorksAgain() async throws {
        let server = try AgentsServer([
            Fixtures.idle("Aider", owner: 12, until: -60),
            Fixtures.idle("Aider", owner: 13, until: -90),
        ])
        let model = server.model()
        await model.load()

        try server.set([
            Fixtures.agent("Aider", owner: 13, tasks: [Fixtures.task("active", silence: 0)]),
            Fixtures.idle("Aider", owner: 12, until: -60),
        ])
        await model.load()

        #expect(model.agents.map(\.id) == ["13/Aider"])
        #expect(model.older?.rows.map(\.id) == ["12/Aider"])
    }

    // MARK: While the tab is open

    @Test("The fold moves on with the minute, and a sign-out closes the list")
    func movesOnThenSignsOut() async throws {
        let server = try AgentsServer([Fixtures.idle("Codex", until: 90), Fixtures.idle("Aider", until: -60)])
        let model = server.model()
        await model.load()
        model.toggleOlder()

        server.pass(to: 60)
        await model.minutePassed(in: .active)
        #expect(Self.lists(model) == Lists(shown: ["Codex"], under: ["Aider"]))
        server.pass(to: 120)
        await model.minutePassed(in: .active)
        #expect(Self.lists(model) == Lists(shown: [], under: ["Codex", "Aider"]))
        #expect(model.isOlderOpen)

        model.forget()

        #expect(model.isOlderOpen == false)
        #expect(model.older == nil)
        #expect(model.state == .loading)
    }

    @Test("the line opens and closes its list")
    func opensAndCloses() async throws {
        let model = try AgentsServer([Fixtures.idle("Aider", until: -60)]).model()
        await model.load()
        try #require(model.isOlderOpen == false)

        model.toggleOlder()
        #expect(model.isOlderOpen)

        model.toggleOlder()
        #expect(model.isOlderOpen == false)
    }

    @Test("A live update keeps the list open and moves an agent that works again back to Working now")
    func liveKeepsTheListOpen() async throws {
        let live = ManualLive()
        let model = try AgentsServer([Fixtures.idle("Aider", until: -60), Fixtures.idle("Cursor", until: -90)]).model(live: live)
        await model.load()
        model.toggleOlder()
        let following = Task { await model.followLive() }
        defer { following.cancel() }

        live.continuation.yield(.agents(try await Fixtures.answer([
            Fixtures.working("active", silence: 0, named: "Aider"),
            Fixtures.idle("Cursor", until: -90),
        ])))
        await waitUntil { model.agents.isEmpty == false }

        #expect(Self.lists(model) == Lists(shown: ["Aider"], under: ["Cursor"]))
        #expect(model.isOlderOpen)
        #expect(Self.busy(model) == "1 of 1 busy")
    }

    @Test("when the last older agent works again the line goes, and its list is still open once one is back")
    func lastOlderWorksAgain() async throws {
        let server = try AgentsServer([Fixtures.idle("Aider", until: -60)])
        let model = server.model()
        await model.load()
        try #require(Self.lists(model).under == ["Aider"])
        model.toggleOlder()

        try server.set([Fixtures.working("active", silence: 0, named: "Aider")])
        await model.load()
        #expect(Self.lists(model) == Lists(shown: ["Aider"], under: []))

        try server.set([Fixtures.idle("Aider", until: -60)])
        await model.load()
        #expect(Self.lists(model) == Lists(shown: [], under: ["Aider"]))
        #expect(model.isOlderOpen)
    }

    @Test("when the last older agent runs a hook between tasks the line goes too, and it counts as busy")
    func lastOlderRunsAHook() async throws {
        let server = try AgentsServer([Fixtures.idle("Aider", until: -60)])
        let model = server.model()
        await model.load()
        try #require(Self.lists(model).under == ["Aider"])
        model.toggleOlder()

        try server.set([Fixtures.agent("Aider", status: "idle", between: [Fixtures.session("after_goal")])])
        await model.load()

        #expect(model.older == nil)
        #expect(model.agents.map(\.chip) == [.between])
        #expect(Self.busy(model) == "1 of 1 busy")
    }

    @Test("an agent goes under the line at its minute while a light's read is still on its way")
    func foldWaitsForNoRead() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0), Fixtures.idle("Codex", until: 90)])
        let model = server.model()
        await model.load()
        try #require(Self.lists(model) == Lists(shown: ["Claude", "Codex"], under: []))
        server.holdNext()
        server.pass(to: 121)

        let minute = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()
        #expect(Self.lists(model) == Lists(shown: ["Claude"], under: ["Codex"]))

        server.set(reachable: false)
        server.gate.open()
        await minute.value
        #expect(Self.lists(model) == Lists(shown: ["Claude"], under: ["Codex"]))
    }

    @Test("an agent goes under the line at its minute though the list was asked for within that minute")
    func foldsWithinTheMinuteOfARead() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 100), Fixtures.idle("Codex", until: 25)])
        let model = server.model()
        await model.load()
        try #require(Self.lists(model) == Lists(shown: ["Claude", "Codex"], under: []))

        // Claude's light is due too, and holds until the next minute's read.
        server.pass(to: 30)
        await model.minutePassed(in: .active)

        #expect(server.asks == 1)
        #expect(Self.lists(model) == Lists(shown: ["Claude"], under: ["Codex"]))
        #expect(model.agents.map(\.chip) == [.signal(.active)])
    }

    @Test("a sign-out while a read is on its way leaves no older agent, and its answer brings none")
    func signOutDuringARead() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0), Fixtures.idle("Aider", until: -60)])
        let model = server.model()
        await model.load()
        try #require(Self.lists(model).under == ["Aider"])
        server.holdNext()
        server.pass(to: 121)
        let minute = Task { await model.minutePassed(in: .active) }
        await server.gate.untilHeld()

        model.forget()
        server.gate.open()
        await minute.value

        #expect(Self.lists(model) == Lists(shown: [], under: []))
        #expect(model.state == .loading)
    }

    @Test("nothing moves under the line in the background, and what is due does on coming back")
    func inTheBackgroundNothingFolds() async throws {
        let server = try AgentsServer([Fixtures.idle("Codex", until: 60)])
        let model = server.model()
        await model.load()

        server.pass(to: 600)
        await model.minutePassed(in: .background)
        #expect(Self.lists(model) == Lists(shown: ["Codex"], under: []))

        await model.minutePassed(in: .active)
        #expect(Self.lists(model) == Lists(shown: [], under: ["Codex"]))
    }

    // MARK: Offline and saved lists

    @Test("A failed reload keeps the saved roster and folds by the current time")
    func failedReloadFolds() async throws {
        let container = try TemporaryContainer()
        let server = try AgentsServer([Fixtures.working("active", silence: 0), Fixtures.idle("Codex", until: 3600)])
        let cache = Cache(container: container.url, now: { server.now })
        let model = server.model(cache: cache)
        await model.load()
        try #require(Self.lists(model) == Lists(shown: ["Claude", "Codex"], under: []))
        server.set(reachable: false)

        server.pass(to: 3601)
        await model.load()
        #expect(Self.lists(model) == Lists(shown: ["Claude"], under: ["Codex"]))

        // The app started again offline, with only the saved roster.
        let restarted = server.model(cache: cache)
        await restarted.load()
        #expect(restarted.isOffline)
        #expect(Self.lists(restarted) == Lists(shown: ["Claude"], under: ["Codex"]))
        withExtendedLifetime(container) {}
    }

    @Test("A saved roster without the new fields shows every agent and no line")
    func savedWithoutTheFields() async throws {
        let container = try TemporaryContainer()
        let server = try AgentsServer([Fixtures.agent("Codex", status: "idle"), Fixtures.agent("Aider", status: "idle")], idleHours: nil)
        let cache = Cache(container: container.url, now: { server.now })
        await server.model(cache: cache).load()
        server.set(reachable: false)
        server.pass(to: 7 * 24 * 3600)
        let model = server.model(cache: cache)

        await model.load()

        #expect(Self.lists(model) == Lists(shown: ["Codex", "Aider"], under: []))
        #expect(model.older == nil)
        #expect(Self.busy(model) == "0 of 2 busy")
        withExtendedLifetime(container) {}
    }

    @Test("an answer that says no hours folds nobody, since the line could not say how long")
    func noHoursNoLine() async throws {
        let model = try AgentsServer([Fixtures.idle("Aider", until: -60)], idleHours: nil).model()

        await model.load()

        #expect(Self.lists(model) == Lists(shown: ["Aider"], under: []))
    }

    @Test("with no connection an agent still goes under the line at its minute, and nothing is asked")
    func foldsOffline() async throws {
        let server = try AgentsServer([Fixtures.idle("Codex", until: 60)])
        let connection = ConnectivitySwitch(online: true)
        let model = server.model(connectivity: connection.connectivity)
        await model.load()
        try #require(Self.lists(model) == Lists(shown: ["Codex"], under: []))
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        // The list, its targets and its goals each listen.
        await waitUntil { connection.listeners == 3 }
        connection.set(online: false)
        await waitUntil { model.isOnline == false }

        server.pass(to: 61)
        await model.minutePassed(in: .active)

        #expect(Self.lists(model) == Lists(shown: [], under: ["Codex"]))
        #expect(server.asks == 1)
    }

    // MARK: A phone's clock that is out

    @Test("a phone an hour ahead folds by the server's time while a working agent's light tells it")
    func clockAheadHeldByALight() async throws {
        let server = try AgentsServer([Fixtures.working("active", silence: 0), Fixtures.idle("Codex", until: 600)])
        server.pass(to: 3600)
        let model = server.model()
        await model.load()
        try #require(Self.lists(model) == Lists(shown: ["Claude", "Codex"], under: []))
        server.set(reachable: false)

        // The light says it was 120 seconds past at most as the answer came.
        server.pass(to: 3600 + 480)
        await model.minutePassed(in: .active)
        #expect(Self.lists(model).under.isEmpty)
        server.pass(to: 3600 + 481)
        await model.minutePassed(in: .active)
        #expect(Self.lists(model).under == ["Codex"])
    }

    @Test("with idle agents alone nothing tells the phone it is an hour ahead, so one folds up to an hour early")
    func clockAheadWithIdleAgentsAlone() async throws {
        let server = try AgentsServer([Fixtures.idle("Codex", until: 1800), Fixtures.idle("Cursor", until: 3600)])
        server.pass(to: 3600)
        let model = server.model()

        await model.load()

        #expect(Self.lists(model) == Lists(shown: ["Cursor"], under: ["Codex"]))
    }

    @Test("once the phone's clock is set right, an agent it folded early is back in Working now")
    func clockSetRight() async throws {
        let server = try AgentsServer([Fixtures.idle("Codex", until: 1800)])
        server.pass(to: 3600)
        let model = server.model()
        await model.load()
        try #require(Self.lists(model).under == ["Codex"])

        server.pass(to: 60)
        await model.load()

        #expect(Self.lists(model) == Lists(shown: ["Codex"], under: []))
    }

    // MARK: The contract and the words

    @Test("The shared fixture's idle_until and idle_hours reach the screen")
    func sharedFixture() async throws {
        // 2026-11-20T09:14:02Z and 2026-11-21T07:02:40Z, as the fixture says.
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_795_166_042))
        let codexUntil = Date(timeIntervalSince1970: 1_795_244_560)
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let model = AgentsModel(api: FixtureAPI(isOffline: { isOffline.withLock { $0 } }).client, now: { clock.withLock { $0 } })
        await model.load()
        isOffline.withLock { $0 = true }

        clock.withLock { $0 = codexUntil }
        await model.minutePassed(in: .active)
        #expect(Self.lists(model) == Lists(shown: ["Claude Opus 4.6", "Codex"], under: []))

        clock.withLock { $0 = codexUntil.addingTimeInterval(1) }
        await model.minutePassed(in: .active)
        #expect(Self.lists(model) == Lists(shown: ["Claude Opus 4.6"], under: ["Codex"]))
        #expect(model.older?.hours == 24)
    }

    @Test(
        "The line has its one and other forms in every locale",
        arguments: [
            ("de", "1 anzeigen, seit 36 Stunden nicht gesehen", "3 anzeigen, seit 36 Stunden nicht gesehen"),
            ("en", "Show 1 not seen in 36 hours", "Show 3 not seen in 36 hours"),
            ("es", "Mostrar 1 no visto en 36 horas", "Mostrar 3 no vistos en 36 horas"),
            ("fr", "Afficher 1 agent non vu depuis 36 heures", "Afficher 3 agents non vus depuis 36 heures"),
            ("ja", "36 時間見られていない 1 件を表示", "36 時間見られていない 3 件を表示"),
            ("pt", "Mostrar 1 não visto há 36 horas", "Mostrar 3 não vistos há 36 horas"),
            ("zh-Hans", "显示 36 小时内未出现的 1 个", "显示 36 小时内未出现的 3 个"),
        ]
    )
    func lineInEveryLocale(identifier: String, one: String, other: String) async throws {
        let locale = Locale(identifier: identifier)
        let agents = [-60.0, -90, -120].map { Fixtures.idle("Aider \($0)", until: $0) }
        let single = try AgentsServer([agents[0]], idleHours: 36).model()
        let several = try AgentsServer(agents, idleHours: 36).model()

        await single.load()
        await several.load()

        #expect(single.older?.line.resolved(in: locale) == one)
        #expect(several.older?.line.resolved(in: locale) == other)
    }

    @Test(
        "VoiceOver hears whether the list is open, in every locale",
        arguments: [
            ("de", "Erweitert", "Reduziert"), ("en", "Expanded", "Collapsed"), ("es", "Desplegada", "Plegada"),
            ("fr", "Développée", "Réduite"), ("ja", "展開済み", "折りたたみ済み"), ("pt", "Expandida", "Recolhida"),
            ("zh-Hans", "已展开", "已折叠"),
        ]
    )
    func valueInEveryLocale(identifier: String, open: String, closed: String) {
        let locale = Locale(identifier: identifier)

        #expect(OlderAgents.value(isOpen: true).resolved(in: locale) == open)
        #expect(OlderAgents.value(isOpen: false).resolved(in: locale) == closed)
    }

    @Test("the chevron points down over an open list and to the line's words while it is closed")
    func chevron() {
        #expect(OlderAgents.chevron(isOpen: true) == "chevron.down")
        #expect(OlderAgents.chevron(isOpen: false) == "chevron.right")
    }

    /// Japanese and Chinese write no spaces and break between any two
    /// characters, so they have no word to break.
    @Test(
        "every word of the line fits beside its chevron at the largest text in the narrowest window",
        arguments: ["de", "en", "es", "fr", "pt"]
    )
    func lineFitsAtTheLargestText(identifier: String) throws {
        // The line keeps room for the wider chevron, the one over an open list.
        let chevron = Image(systemName: OlderAgents.chevron(isOpen: true)).textStyle(.footnote).dynamicTypeSize(.accessibility5)
        let chevronWidth = UIHostingController(rootView: chevron).sizeThatFits(in: CGSize(width: 320, height: 320)).width
        // An iPad's 320 points, less the screen's and the card's margins and
        // the gap after the chevron.
        let room = 320 - 2 * 16 - 2 * 14 - 12 - chevronWidth
        let measure = StrideTextStyle.footnote.measurer(at: .accessibilityExtraExtraExtraLarge, weight: .medium)
        let line = OlderAgents(rows: [], hours: 24).line.resolved(in: Locale(identifier: identifier))
        let widest = try #require(line.split(separator: " ").map { measure(String($0)) }.max())

        #expect(widest <= room, "the widest word of \(line) measures \(widest) points in \(room)")
    }

    /// The shared fixture's goal.
    private static func goal() throws -> [String: Any] {
        let fixture = try FixtureAPI.fixture(named: Operations.ListMyAgents.id)
        let root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        let body = try #require(root["data"] as? [String: Any])
        let goals = try #require(body["goals"] as? [[String: Any]])
        return try #require(goals.first)
    }
}
