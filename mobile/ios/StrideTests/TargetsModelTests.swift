import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// What the Targets side shows: the header's count per status, each row from
/// the server's fields, which rows open the Target screen, and what it shows
/// with no targets, offline and after a refresh.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TargetsModelTests {
    private nonisolated static let english = Locale(identifier: "en")
    private nonisolated static let fetched = Date(timeIntervalSince1970: 1_795_000_000)

    @Test("counts each status for the header")
    func headerCounts() async throws {
        let data = try Self.data { targets in
            targets += [
                Self.target(id: 11, status: "at_risk"),
                Self.target(id: 12, status: "missed"),
                Self.target(id: 13, status: "complete"),
                Self.target(id: 14, status: "on_track"),
            ]
        }
        let model = TargetsModel(api: Self.api(data))

        await model.load()

        #expect(model.state == .list)
        #expect(model.statusCounts.map(\.status) == [.onTrack, .atRisk, .missed, .complete])
        #expect(model.statusCounts.map(\.count) == [2, 2, 1, 1])
        #expect(model.heading.resolved(in: Self.english) == "Targets · 2 at risk")
        #expect(model.count == 6)
        #expect(model.statusTileRows(atAccessibilitySize: false).map { $0.map(\.status) } == [[.onTrack, .atRisk, .missed, .complete]])
        #expect(model.statusTileRows(atAccessibilitySize: true).map { $0.map(\.status) } == [[.onTrack], [.atRisk], [.missed], [.complete]])
    }

    @Test("each row is the server's target, in the server's order")
    func rows() async throws {
        let model = TargetsModel(api: FixtureAPI().client)

        await model.load()

        let launch = try #require(model.rows.first)
        #expect(model.rows.map(\.name) == ["1.0 launch", "SOC 2 evidence"])
        #expect(launch.status == .atRisk)
        #expect(launch.pill.label.resolved(in: Self.english) == "At-risk")
        #expect(launch.pill.tone == .doing)
        #expect(launch.progress == ProgressCounts(total: 20, done: 6))
        #expect(launch.counts(in: Self.english) == "6 of 20 tasks · 5 goals")
        let dates = try #require(launch.dates(in: Locale(identifier: "en_US")))
        #expect(dates.resolved(in: Self.english) == "Due Dec 15, 2026 · est. Dec 19, 2026")
    }

    @Test("a row with can_open true opens the target")
    func canOpenOpens() async throws {
        let model = TargetsModel(api: FixtureAPI().client)
        let router = AppRouter(api: nil)
        await model.load()
        let owned = try #require(model.rows.first)
        let viewed = try #require(model.rows.last)

        // The fixture's second target is one the person views, not owns.
        #expect(owned.route == .target(3))
        #expect(owned.opens)
        #expect(viewed.route == .target(7))
        #expect(viewed.opens)

        router.select(.agents)
        router.push(try #require(viewed.route), on: .agents)
        #expect(router.paths[.agents] == [.target(7)])
    }

    @Test("a row with can_open false does not open, even for its owner")
    func canOpenFalseStays() async throws {
        let data = try Self.data { targets in
            targets = [
                Self.target(id: 21, status: "on_track", owner: true, canOpen: false),
                Self.target(id: 22, status: "on_track", owner: false, canOpen: false),
            ]
        }
        let model = TargetsModel(api: Self.api(data))

        await model.load()

        // The row has no owner-only line to show: `TargetRow` keeps only
        // whether it opens.
        #expect(model.rows.map(\.id) == [21, 22])
        #expect(model.rows.allSatisfy { $0.route == nil })
        #expect(model.rows.allSatisfy { $0.opens == false })
    }

    @Test("a row without can_open opens only for its owner")
    func noCanOpenFallsBackToOwner() async throws {
        let data = try Self.data { targets in
            targets = [
                Self.target(id: 31, status: "on_track", owner: true),
                Self.target(id: 32, status: "on_track", owner: false),
            ]
        }
        let model = TargetsModel(api: Self.api(data))

        await model.load()

        let owned = try #require(model.rows.first)
        let other = try #require(model.rows.last)
        #expect(owned.route == .target(31))
        #expect(owned.opens)
        #expect(other.route == nil)
        #expect(other.opens == false)
    }

    @Test("a target with no estimate shows its due date alone")
    func noEstimate() async throws {
        let model = TargetsModel(api: FixtureAPI().client)
        await model.load()
        let other = try #require(model.rows.last)

        #expect(other.estimate == nil)
        let dates = try #require(other.dates(in: Locale(identifier: "en_US")))
        #expect(dates.resolved(in: Self.english) == "Due Jan 31, 2027")
    }

    @Test("a date the app cannot read leaves the dates out, and a bad estimate leaves only the due date")
    func unreadableDates() async throws {
        let data = try Self.data { targets in
            targets = [
                Self.target(id: 1, status: "on_track", date: "soon"),
                Self.target(id: 2, status: "on_track", estimate: "later"),
            ]
        }
        let model = TargetsModel(api: Self.api(data))
        await model.load()

        try #require(model.rows.count == 2)
        #expect(model.rows.first?.dates(in: Self.english) == nil)
        let dates = try #require(model.rows.last?.dates(in: Locale(identifier: "en_US")))
        #expect(dates.resolved(in: Self.english) == "Due Dec 15, 2026")
    }

    @Test("a row built from MeTarget JSON with archived_at set is archived")
    func archivedRow() async throws {
        let data = try Self.data { targets in
            var archived = Self.target(id: 21, status: "complete")
            archived["archived_at"] = "2026-11-22T08:00:00Z"
            targets = [archived, Self.target(id: 22, status: "on_track")]
        }
        let model = TargetsModel(api: Self.api(data))
        await model.load()

        let archived = try #require(model.rows.first)
        let live = try #require(model.rows.last)
        #expect(archived.isArchived)
        let pill = try #require(archived.archivedPill)
        #expect(pill.label.resolved(in: Self.english) == "Archived")
        #expect(pill.tone == .backlog)
        #expect(live.isArchived == false)
        #expect(live.archivedPill == nil)
    }

    @Test("a row whose archived_at is absent or null is live", arguments: [false, true])
    func liveRow(sendsNull: Bool) async throws {
        let data = try Self.data { targets in
            var target = Self.target(id: 23, status: "on_track")
            if sendsNull { target["archived_at"] = NSNull() }
            targets = [target]
        }
        let model = TargetsModel(api: Self.api(data))
        await model.load()

        let row = try #require(model.rows.first)
        #expect(row.isArchived == false)
        #expect(row.archivedPill == nil)
    }

    @Test("each status reads as the web's label", arguments: [
        ("on_track", "On-track", StatusTone.ready),
        ("at_risk", "At-risk", .doing),
        ("missed", "Missed", .blocked),
        ("complete", "Complete", .done),
        ("a_future_status", "Unknown status", .backlog),
    ])
    func statusLabels(raw: String, label: String, tone: StatusTone) async throws {
        let data = try Self.data { targets in targets = [Self.target(id: 1, status: raw)] }
        let model = TargetsModel(api: Self.api(data))

        await model.load()

        let row = try #require(model.rows.first)
        #expect(row.pill.label.resolved(in: Self.english) == label)
        #expect(row.pill.tone == tone)
        #expect(model.statusCounts.map(\.count).reduce(0, +) == (row.status == nil ? 0 : 1))
    }

    @Test("no targets shows the empty state")
    func empty() async {
        let data = Data(#"{"data": {"targets": []}}"#.utf8)
        let model = TargetsModel(api: Self.api(data))
        #expect(model.state == .loading)
        #expect(model.count == nil)

        await model.load()

        #expect(model.state == .empty)
        #expect(model.count == 0)
        #expect(model.statusCounts.map(\.count) == [0, 0, 0, 0])
        #expect(model.heading.resolved(in: Self.english) == "Targets · 0 at risk")
    }

    @Test("pull to refresh replaces the cache")
    func refreshReplacesCache() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let second = OSAllocatedUnfairLock(initialState: false)
        let renamed = try Self.data { targets in targets[0]["name"] = "1.0 launch, moved" }
        let api = FixtureAPI(answering: { id in
            id == Operations.ListMyTargets.id && second.withLock({ $0 }) ? renamed : nil
        }).client
        let agents = AgentsModel(api: api, cache: cache, now: { Self.fetched })
        agents.side = .targets
        await agents.targets.load()
        #expect(try await cache.cached(.targets)?.value.first?.name == "1.0 launch")

        second.withLock { $0 = true }
        await agents.refresh()

        #expect(agents.targets.rows.first?.name == "1.0 launch, moved")
        #expect(try await cache.cached(.targets)?.value.first?.name == "1.0 launch, moved")
        withExtendedLifetime(container) {}
    }

    @Test("a refresh on the Agents side asks for the roster, not the targets")
    func refreshFollowsTheSide() async {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let api = FixtureAPI(onRequest: { id, _, _ in asked.withLock { $0.append(id) } }).client
        let agents = AgentsModel(api: api)

        await agents.refresh()
        agents.side = .targets
        await agents.refresh()

        #expect(asked.withLock { $0 } == [Operations.ListMyAgents.id, Operations.ListMyTargets.id])
    }

    @Test("a refresh that fails keeps the list shown and marks it offline")
    func failedRefreshKeeps() async {
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let model = TargetsModel(api: FixtureAPI(isOffline: { isOffline.withLock { $0 } }).client, now: { Self.fetched })
        await model.load()

        isOffline.withLock { $0 = true }
        await model.load()

        #expect(model.rows.count == 2)
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))

        isOffline.withLock { $0 = false }
        await model.load()
        #expect(model.isOffline == false)
        #expect(model.offlineBanner == nil)
    }

    @Test("offline, the cached list shows with when it was fetched")
    func offlineShowsCache() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        await TargetsModel(api: FixtureAPI().client, cache: cache, now: { Self.fetched }).load()

        let unreachable = FixtureAPI(unreachable: [Operations.ListMyTargets.id]).client
        let offline = TargetsModel(api: unreachable, cache: cache, now: { .now })
        await offline.load()

        #expect(offline.rows.map(\.name) == ["1.0 launch", "SOC 2 evidence"])
        #expect(offline.isOffline)
        #expect(offline.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
        withExtendedLifetime(container) {}
    }

    @Test("offline with nothing saved says so, rather than loading for ever")
    func nothingSaved() async {
        let model = TargetsModel(api: FixtureAPI(unreachable: [Operations.ListMyTargets.id]).client)

        await model.load()

        #expect(model.state == .nothingSaved)
        #expect(model.offlineBanner == nil)
    }

    @Test("an older answer that lands after a newer one does not replace it")
    func olderAnswerDropped() async throws {
        let gate = RequestGate()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let answers = OSAllocatedUnfairLock(initialState: 0)
        let renamed = try Self.data { targets in targets[0]["name"] = "newer" }
        // FixtureAPI picks the answer after the hold, so count answers, not
        // calls: the newer load answers first with "newer", and the older
        // one, let go afterwards, answers with the fixture's "1.0 launch".
        let api = FixtureAPI(
            answering: { id in
                guard id == Operations.ListMyTargets.id else { return nil }
                let answer = answers.withLock { count in
                    count += 1
                    return count
                }
                return answer == 1 ? renamed : nil
            },
            hold: { id in
                guard id == Operations.ListMyTargets.id else { return }
                let call = calls.withLock { count in
                    count += 1
                    return count
                }
                if call == 1 { await gate.wait() }
            }
        ).client
        let model = TargetsModel(api: api)

        let older = Task { await model.load() }
        await gate.untilHeld()
        await model.load()
        #expect(model.rows.first?.name == "newer")
        gate.open()
        await older.value

        #expect(model.rows.first?.name == "newer")
    }

    @Test("the switch's Targets segment counts the targets, and the banner follows the side")
    func switchCount() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        // The roster was fetched before, so offline it shows with its banner.
        await AgentsModel(api: FixtureAPI().client, cache: cache, now: { Self.fetched }).load()
        let agents = AgentsModel(api: FixtureAPI(unreachable: [Operations.ListMyAgents.id]).client, cache: cache, now: { .now })
        #expect(agents.count(for: .targets) == nil)

        await agents.targets.load()
        await agents.load()
        #expect(AgentsSide.allCases.map(agents.count(for:)) == [nil, 2, nil])

        // The roster could not be fetched, but the targets were.
        #expect(agents.sideBanner == OfflineBannerContent(fetchedAt: Self.fetched))
        agents.side = .targets
        #expect(agents.sideBanner == nil)
        // The Goals side has its own list, not asked for here.
        agents.side = .goals
        #expect(agents.sideBanner == nil)
        withExtendedLifetime(container) {}
    }

    @Test("the Targets banner shows on Targets alone, while the roster is the server's")
    func targetsBannerOnTargets() async {
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let targets = TargetsModel(api: FixtureAPI(isOffline: { isOffline.withLock { $0 } }).client, now: { Self.fetched })
        await targets.load()
        isOffline.withLock { $0 = true }
        await targets.load()
        let both = AgentsModel(api: FixtureAPI().client, targets: targets, now: { Self.fetched })
        await both.load()

        #expect(both.sideBanner == nil)
        both.side = .targets
        #expect(both.sideBanner == OfflineBannerContent(fetchedAt: Self.fetched))
    }

    @Test("coming back online asks again")
    func reconnectReloads() async throws {
        let connection = ConnectivitySwitch(online: true)
        let renamed = OSAllocatedUnfairLock(initialState: false)
        let renamedData = try Self.data { targets in targets[0]["name"] = "1.0 launch, moved" }
        let api = FixtureAPI(answering: { id in
            id == Operations.ListMyTargets.id && renamed.withLock({ $0 }) ? renamedData : nil
        }).client
        let model = TargetsModel(api: api, connectivity: connection.connectivity)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.isListening }
        await model.load()
        #expect(model.rows.first?.name == "1.0 launch")

        connection.set(online: false)
        await waitUntil { !model.isOnline }
        #expect(model.isOffline)
        renamed.withLock { $0 = true }
        connection.set(online: true)

        await waitUntil { model.rows.first?.name == "1.0 launch, moved" }
        #expect(model.isOffline == false)
    }

    @Test("a sign-out drops the targets the router's Agents tab shows")
    func signOutClears() async {
        let router = AppRouter(api: FixtureAPI().client)
        await router.refresh()
        #expect(router.agents.targets.rows.count == 2)
        router.agents.side = .targets

        router.follow(.signIn)

        #expect(router.agents.targets.rows.isEmpty)
        #expect(router.agents.targets.state == .loading)
        #expect(router.agents.count(for: .targets) == nil)
        #expect(router.agents.side == .agents)
    }

    @Test("an answer that lands after a sign-out is not shown")
    func answerAfterForgetDropped() async {
        let gate = RequestGate()
        let api = FixtureAPI(hold: { id in
            if id == Operations.ListMyTargets.id { await gate.wait() }
        }).client
        let model = TargetsModel(api: api)

        let load = Task { await model.load() }
        await gate.untilHeld()
        model.forget()
        gate.open()
        await load.value

        #expect(model.rows.isEmpty)
        #expect(model.state == .loading)
    }

    @Test("every locale reads the dates, the counts and the heading in full", arguments: ["de", "en", "es", "fr", "ja", "pt", "zh"])
    func everyLocale(identifier: String) async throws {
        let locale = Locale(identifier: identifier)
        let model = TargetsModel(api: FixtureAPI().client)
        await model.load()
        let launch = try #require(model.rows.first)
        let other = try #require(model.rows.last)

        let texts = [
            try #require(launch.dates(in: locale)).resolved(in: locale),
            try #require(other.dates(in: locale)).resolved(in: locale),
            launch.counts(in: locale),
            model.heading.resolved(in: locale),
            LocalizedStringResource.targetsFooter.resolved(in: locale),
            launch.pill.label.resolved(in: locale),
            LocalizedStringResource.targetsArchived.resolved(in: locale),
        ]
        for text in texts {
            #expect(text.isEmpty == false, "\(identifier)")
            #expect(text.contains("%") == false, "\(identifier): \(text)")
            #expect(text.contains("{") == false, "\(identifier): \(text)")
        }
        #expect(texts[0].contains("2026") && texts[0].contains("15") && texts[0].contains("19"), "\(identifier): \(texts[0])")
        #expect(texts[1].contains("2027") && texts[1].contains("31"), "\(identifier): \(texts[1])")
        #expect(texts[2].contains("6") && texts[2].contains("20") && texts[2].contains("5"), "\(identifier): \(texts[2])")

        // Every pill reads in the locale, and no two say the same.
        let labels = (TargetStatus.allCases.map(\.label) + [.targetsStatusUnknown]).map { $0.resolved(in: locale) }
        for label in labels {
            #expect(label.isEmpty == false && label.contains("%") == false, "\(identifier): \(label)")
        }
        #expect(Set(labels).count == 5, "\(identifier): \(labels)")
        if identifier != "en" {
            let english = (TargetStatus.allCases.map(\.label) + [.targetsStatusUnknown]).map { $0.resolved(in: Self.english) }
            #expect(zip(labels, english).allSatisfy { $0 != $1 }, "\(identifier) reads English: \(labels)")
        }
    }

    // MARK: Fixtures

    /// The `listMyTargets` fixture's body with `edit` applied to its targets.
    private static func data(editing edit: (inout [[String: Any]]) throws -> Void = { _ in }) throws -> Data {
        let fixture = try FixtureAPI.fixture(named: Operations.ListMyTargets.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var body = try #require(root["data"] as? [String: Any])
        var targets = try #require(body["targets"] as? [[String: Any]])
        try edit(&targets)
        body["targets"] = targets
        root["data"] = body
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// One target with the fixture's counts, owned by the person unless
    /// `owner` is false, with `can_open` only when `canOpen` names it, as a
    /// server before W2975 sends none.
    private static func target(
        id: Int,
        status: String,
        date: String = "2026-12-15",
        estimate: Any = NSNull(),
        owner: Bool = true,
        canOpen: Bool? = nil
    ) -> [String: Any] {
        var target: [String: Any] = [
            "id": id, "name": "Target \(id)", "status": status, "target_date": date,
            "estimated_completion_date": estimate, "goal_count": 1, "completed": 0, "total": 1, "owner": owner,
        ]
        if let canOpen { target["can_open"] = canOpen }
        return target
    }

    private static func api(_ data: Data) -> some StrideAPI {
        FixtureAPI(replacing: [Operations.ListMyTargets.id: data]).client
    }
}
