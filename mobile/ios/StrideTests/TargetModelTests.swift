import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// What the Target screen shows: the header, the "Why it's at risk" box from
/// the server's reasons, the progress, the goals, a read-only viewer's copy,
/// the 404 for anyone who may not view the target, and what it shows offline.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TargetModelTests {
    private nonisolated static let fetched = Date(timeIntervalSince1970: 1_795_000_000)
    private nonisolated static let notFound = Data(#"{"error": "Not Found"}"#.utf8)
    private static let english = Locale(identifier: "en")

    private static func model(_ data: Data? = nil, cache: Cache? = nil) -> TargetModel {
        let replacements = data.map { [Operations.GetMyTarget.id: $0] } ?? [:]
        return TargetModel(targetID: 3, api: FixtureAPI(replacing: replacements).client, cache: cache, now: { Self.fetched })
    }

    private static func notFoundAPI() -> FixtureAPI {
        FixtureAPI(replacing: [Operations.GetMyTarget.id: notFound], statuses: [Operations.GetMyTarget.id: 404])
    }

    private static func loaded(
        _ data: Data? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> TargetDetailContent {
        let model = model(data)
        await model.load()
        try #require(model.state == .target, sourceLocation: sourceLocation)
        return try #require(model.content, sourceLocation: sourceLocation)
    }

    /// The `getMyTarget` fixture's body with `edit` applied to its `data`
    /// object, which holds `target`, `goals` and `risk`.
    private static func targetData(editing edit: (inout [String: Any]) throws -> Void = { _ in }) throws -> Data {
        let fixture = try FixtureAPI.fixture(named: Operations.GetMyTarget.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var data = try #require(root["data"] as? [String: Any])
        try edit(&data)
        root["data"] = data
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// Sets one field of the fixture's target.
    private static func setTarget(_ key: String, _ value: Any, in data: inout [String: Any]) throws {
        var target = try #require(data["target"] as? [String: Any])
        target[key] = value
        data["target"] = target
    }

    private static func goal(
        id: Int,
        status: String = "in_progress",
        counts: [String: Int] = ["total": 9, "completed": 4, "doing": 2, "review": 1, "blocked": 0],
        waitingOnYou: Int = 0,
        hookFailed: Bool = false
    ) -> [String: Any] {
        [
            "id": id, "identifier": "G\(id)", "title": "Goal \(id)", "status": status,
            "board": ["id": 12, "name": "Mobile"], "target": ["id": 3, "name": "1.0 launch"],
            "counts": counts, "waiting_on_you": waitingOnYou, "hook_failed": hookFailed,
        ]
    }

    // MARK: The header and progress

    @Test("the header shows the name, status, dates and progress")
    func header() async throws {
        let content = try await Self.loaded()
        let header = content.header

        #expect(header.name == "1.0 launch")
        #expect(header.status == .atRisk)
        #expect(header.pill.label.resolved(in: Self.english) == TargetStatus.atRisk.label.resolved(in: Self.english))
        #expect(header.dates(in: Locale(identifier: "en_US"))?.resolved(in: Self.english) == "Due Dec 15, 2026 · est. Dec 19, 2026")
        #expect(header.progress == ProgressCounts(total: 20, done: 6))
        #expect(content.workDone(in: Locale(identifier: "en_US")) == "30% · 6 of 20 tasks")
        #expect(content.estimatedFinish(in: Locale(identifier: "en_US")) == "Dec 19, 2026")
        #expect(content.estimateSlipped)
    }

    @Test("an archived target's header shows Archived, and a live one's none")
    func archivedHeader() async throws {
        // The stub's archived target, which the UI test opens too.
        let data = try #require(try FixtureAPI.targetArchived[Operations.GetMyTarget.id])
        let archived = try await Self.loaded(data).header
        let live = try await Self.loaded().header

        #expect(archived.isArchived)
        let pill = try #require(archived.archivedPill)
        #expect(pill.label.resolved(in: Self.english) == "Archived")
        #expect(pill.label.resolved(in: Locale(identifier: "de")) == "Archiviert")
        #expect(live.isArchived == false)
        #expect(live.archivedPill == nil)
    }

    @Test("work done reads its percent as the locale writes it")
    func workDoneLocale() async throws {
        let content = try await Self.loaded()

        // German and French put a no-break space before the percent sign.
        #expect(content.workDone(in: Locale(identifier: "de_DE")) == "30\u{A0}% · 6 von 20 Aufgaben")
        #expect(content.workDone(in: Locale(identifier: "fr_FR")) == "30\u{A0}% · 6 sur 20 tâches")
    }

    @Test("a target with no tasks reads none done, and no estimate leaves the row out")
    func noTasksNoEstimate() async throws {
        let data = try Self.targetData { data in
            try Self.setTarget("total", 0, in: &data)
            try Self.setTarget("completed", 0, in: &data)
            try Self.setTarget("estimated_completion_date", NSNull(), in: &data)
            data["risk"] = NSNull()
        }
        let content = try await Self.loaded(data)

        #expect(content.workDone(in: Locale(identifier: "en_US")) == "0% · 0 of 0 tasks")
        #expect(content.estimatedFinish(in: Self.english) == nil)
        #expect(content.estimateSlipped == false)
        #expect(content.risk == nil)
    }

    // MARK: The risk box

    @Test("shows the risk box for at-risk with stalled goals")
    func riskBoxStalled() async throws {
        let content = try await Self.loaded()
        let risk = try #require(content.risk)

        #expect(risk.hasSlipped)
        let slip = try #require(risk.slip(in: Locale(identifier: "en_US")))
        #expect(slip.resolved(in: Self.english).contains("Dec 19, 2026"))
        #expect(slip.resolved(in: Self.english).contains("Dec 15, 2026"))
        let stalled = try #require(risk.stalled.first)
        #expect(risk.stalled.count == 1)
        #expect(stalled.heading == "G88 · Ship the Stride app")
        let agent = try #require(stalled.agents.first)
        #expect(stalled.agents.count == 1)
        #expect(agent.name == "Claude")
        #expect(agent.reasons == [.stuck])
        #expect(Self.english(.targetRiskHeading) == "Why it's at risk")
    }

    @Test("a slipped estimate alone shows the box with the slip sentence and no goals")
    func riskBoxSlipOnly() async throws {
        let data = try Self.targetData { data in
            data["risk"] = ["slipped": ["estimate": "2026-12-19", "target_date": "2026-12-15"], "stalled": []]
        }
        let risk = try #require(try await Self.loaded(data).risk)

        #expect(risk.stalled.isEmpty)
        let slip = try #require(risk.slip(in: Locale(identifier: "en_US")))
        #expect(
            slip.resolved(in: Self.english)
                == "Finishing at the current pace would land Dec 19, 2026, after the Dec 15, 2026 target. Reduce remaining work or move the target date."
        )
    }

    @Test("stalled goals alone show the box with no slip sentence")
    func riskBoxStalledOnly() async throws {
        let data = try Self.targetData { data in
            var risk = try #require(data["risk"] as? [String: Any])
            risk["slipped"] = NSNull()
            data["risk"] = risk
        }
        let content = try await Self.loaded(data)
        let risk = try #require(content.risk)

        #expect(risk.slip(in: Self.english) == nil)
        #expect(risk.stalled.count == 1)
        #expect(content.estimateSlipped == false)
    }

    @Test("a missed target shows no box")
    func missedNoBox() async throws {
        let data = try Self.targetData { try Self.setTarget("status", "missed", in: &$0) }
        let content = try await Self.loaded(data)

        #expect(content.header.status == .missed)
        #expect(content.risk == nil)
    }

    @Test("an on-track target shows no box, whatever the risk says")
    func onTrackNoBox() async throws {
        let data = try Self.targetData { try Self.setTarget("status", "on_track", in: &$0) }

        #expect(try await Self.loaded(data).risk == nil)
    }

    @Test("an at-risk target with no reason shows no empty box")
    func atRiskNoReason() async throws {
        let empty = try Self.targetData { $0["risk"] = ["slipped": NSNull(), "stalled": []] }
        let none = try Self.targetData { $0["risk"] = NSNull() }

        #expect(try await Self.loaded(empty).risk == nil)
        #expect(try await Self.loaded(none).risk == nil)
    }

    @Test(
        "the risk reason maps from the server's structured data",
        arguments: [
            (["stuck"], [StallReason.stuck]),
            (["dormant"], [.dormant]),
            (["stuck", "dormant"], [.stuck, .dormant]),
            (["stuck", "asleep"], [.stuck]),
        ]
    )
    func reasonsMap(sent: [String], shown: [StallReason]) async throws {
        let data = try Self.targetData { data in
            data["risk"] = [
                "slipped": NSNull(),
                "stalled": [["id": 1, "identifier": "G1", "title": "One", "agents": [["name": "Codex", "reasons": sent]]]],
            ]
        }
        let risk = try #require(try await Self.loaded(data).risk)
        let agent = try #require(risk.stalled.first?.agents.first)

        #expect(agent.name == "Codex")
        #expect(agent.reasons == shown)
    }

    @Test("a stuck agent reads in the blocked colours and a dormant one in review's")
    func reasonTones() {
        #expect(StallReason.stuck.tone == .blocked)
        #expect(StallReason.dormant.tone == .review)
        #expect(Self.english(StallReason.stuck.label) == Self.english(.agentStuck))
        #expect(Self.english(StallReason.dormant.label) == Self.english(.agentDormant))
    }

    @Test("the explainer reads in every locale", arguments: ["de", "en", "es", "fr", "ja", "pt", "zh-Hans"])
    func explainerLocales(identifier: String) async throws {
        let locale = Locale(identifier: identifier)
        let risk = try #require(try await Self.loaded().risk)
        let slip = try #require(risk.slip(in: locale)).resolved(in: locale)
        let estimate = try #require(TargetRow.formattedDay("2026-12-19", in: locale))
        let targetDate = try #require(TargetRow.formattedDay("2026-12-15", in: locale))
        let heading = LocalizedStringResource.targetRiskHeading.resolved(in: locale)

        #expect(slip.contains(estimate))
        #expect(slip.contains(targetDate))
        #expect(slip.contains("%") == false)
        #expect(heading.isEmpty == false)
        #expect(heading != "target_risk_heading")
        #expect((identifier == "en") == (heading == Self.english(.targetRiskHeading)))
        #expect((identifier == "en") == (slip == risk.slip(in: locale)?.resolved(in: Self.english)))
    }

    // MARK: The goals

    @Test("a goal row shows its board, progress, waiting on you and in progress")
    func goalRow() async throws {
        let content = try await Self.loaded()
        let row = try #require(content.goals.first)

        #expect(content.goals.count == 1)
        #expect(row.id == 4790)
        #expect(row.card.identifier == "G88")
        #expect(row.card.title == "Ship the Stride app")
        #expect(row.board == "Mobile")
        #expect(row.card.progress == ProgressCounts(total: 9, done: 4, review: 1, doing: 2))
        #expect(row.badge == nil)
        #expect(row.fraction(in: Self.english) == "4/9")
        #expect(row.note(in: Self.english) == "1 waiting on you · 2 in progress")
        #expect(Self.english(content.goalsSummary) == "0 of 1 done")
        #expect(content.showsNoGoals == false)
    }

    @Test("a goal whose hook failed shows Hook failed, and a completed one Done")
    func goalBadges() async throws {
        let data = try Self.targetData { data in
            data["goals"] = [
                Self.goal(id: 1, counts: ["total": 6, "completed": 6, "doing": 0, "review": 0, "blocked": 0], hookFailed: true),
                Self.goal(id: 2, status: "completed", counts: ["total": 4, "completed": 4, "doing": 0, "review": 0, "blocked": 0]),
                Self.goal(id: 3, status: "completed", counts: ["total": 2, "completed": 2, "doing": 0, "review": 0, "blocked": 0], hookFailed: true),
            ]
        }
        let content = try await Self.loaded(data)
        let failed = try #require(content.goals.first)
        let done = try #require(content.goals.dropFirst().first)
        let both = try #require(content.goals.last)

        #expect(failed.badge.map { Self.english($0.label) } == Self.english(.goalHookFailed))
        #expect(failed.badge?.tone == .blocked)
        // The failed hook is the badge, so the note does not repeat it.
        #expect(failed.note(in: Self.english) == nil)
        #expect(done.badge.map { Self.english($0.label) } == "Done")
        #expect(done.badge?.tone == .done)
        #expect(done.isDone)
        // A failed hook comes first, as the design puts it.
        #expect(both.badge?.tone == .blocked)
        #expect(Self.english(content.goalsSummary) == "2 of 3 done")
    }

    @Test("tapping a goal opens Goal status")
    func goalRoute() async throws {
        let row = try #require(try await Self.loaded().goals.first)

        #expect(row.route == .goal(4790))
    }

    @Test("a target with no goals shows the empty line")
    func noGoals() async throws {
        let data = try Self.targetData { data in
            data["goals"] = []
            data["risk"] = NSNull()
            try Self.setTarget("goal_count", 0, in: &data)
        }
        let content = try await Self.loaded(data)

        #expect(content.showsNoGoals)
        #expect(content.goals.isEmpty)
        #expect(Self.english(.targetNoGoals) == "No goals in this target yet.")
    }

    // MARK: Viewers and the 404

    @Test("a viewer's detail shows and is cached")
    func viewerShows() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let api = FixtureAPI(replacing: try FixtureAPI.targetForViewer).client
        let model = TargetModel(targetID: 3, api: api, cache: cache, now: { Self.fetched })
        await model.load()

        #expect(model.state == .target)
        #expect(model.isNotFound == false)
        #expect(model.content?.header.name == "1.0 launch")
        #expect(model.offlineBanner == nil)
        #expect(model.showsWebLink)
        let cached = try #require(try await cache.cached(.target(id: 3)))
        #expect(cached.value.target.owner == false)
        #expect(cached.value.target.canOpen == true)
        withExtendedLifetime(container) {}
    }

    @Test("a cached viewer detail reopens offline")
    func cachedViewerOffline() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let api = FixtureAPI(replacing: try FixtureAPI.targetForViewer).client
        let detail = try await api.getMyTarget(path: .init(id: 3)).ok.body.json.data
        try await cache.store(detail, for: .target(id: 3), since: cache.epoch)

        let unreachable = FixtureAPI(unreachable: [Operations.GetMyTarget.id]).client
        let model = TargetModel(targetID: 3, api: unreachable, cache: cache)
        await model.load()

        #expect(model.state == .target)
        #expect(model.content?.header.name == "1.0 launch")
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
        withExtendedLifetime(container) {}
    }

    @Test("a 404 clears the screen and the cached copy")
    func notFoundClears() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        await Self.model(cache: cache).load()
        #expect(try await cache.cached(.target(id: 3)) != nil)

        let model = TargetModel(targetID: 3, api: Self.notFoundAPI().client, cache: cache)
        await model.load()

        #expect(model.state == .notFound)
        #expect(model.content == nil)
        #expect(model.offlineBanner == nil)
        #expect(model.showsWebLink == false)
        // The cached copy goes, so it never shows after the 404.
        #expect(try await cache.cached(.target(id: 3)) == nil)

        // The not-found state's button sends the person to Goals.
        let router = AppRouter(api: FixtureAPI().client)
        router.push(.target(3), on: .agents)
        router.showGoals()
        #expect(router.selectedTab == .agents)
        #expect(router.paths[.agents].isEmpty)
        #expect(router.agents.side == .goals)
        withExtendedLifetime(container) {}
    }

    @Test("a viewer who loses access while the target is open sees the not-found state, and the copy goes")
    func accessLostWhileOpen() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let viewer = try #require(try FixtureAPI.targetForViewer[Operations.GetMyTarget.id])
        let lost = OSAllocatedUnfairLock(initialState: false)
        let api = FixtureAPI(
            answering: { id in
                guard id == Operations.GetMyTarget.id else { return nil }
                return lost.withLock { $0 } ? Self.notFound : viewer
            },
            status: { id in id == Operations.GetMyTarget.id && lost.withLock { $0 } ? 404 : nil }
        )
        let model = TargetModel(targetID: 3, api: api.client, cache: cache)
        await model.load()
        #expect(model.state == .target)
        #expect(try await cache.cached(.target(id: 3)) != nil)

        lost.withLock { $0 = true }
        await model.load()

        #expect(model.state == .notFound)
        #expect(model.content == nil)
        #expect(try await cache.cached(.target(id: 3)) == nil)
        withExtendedLifetime(container) {}
    }

    @Test("a viewer who becomes the owner while the target is open sees no difference, and the copy says owner")
    func ownershipMovesToViewer() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let viewer = try #require(try FixtureAPI.targetForViewer[Operations.GetMyTarget.id])
        let owns = OSAllocatedUnfairLock(initialState: false)
        let api = FixtureAPI(answering: { id in
            id == Operations.GetMyTarget.id && owns.withLock { $0 } == false ? viewer : nil
        })
        let model = TargetModel(targetID: 3, api: api.client, cache: cache)
        await model.load()
        let asViewer = try #require(model.content)
        #expect(try await cache.cached(.target(id: 3))?.value.target.owner == false)

        // The owner hands the target over; the next answer says owner true.
        owns.withLock { $0 = true }
        await model.load()

        #expect(model.state == .target)
        #expect(model.content == asViewer)
        #expect(model.showsWebLink)
        #expect(try await cache.cached(.target(id: 3))?.value.target.owner == true)
        withExtendedLifetime(container) {}
    }

    @Test("a target that comes back after a 404 shows again")
    func shownAfterNotFound() async throws {
        let gone = OSAllocatedUnfairLock(initialState: true)
        let api = FixtureAPI(
            answering: { id in id == Operations.GetMyTarget.id && gone.withLock { $0 } ? Self.notFound : nil },
            status: { id in id == Operations.GetMyTarget.id && gone.withLock { $0 } ? 404 : nil }
        )
        let model = TargetModel(targetID: 3, api: api.client)
        await model.load()
        #expect(model.state == .notFound)

        // Access comes back; the next answer is the target.
        gone.withLock { $0 = false }
        await model.load()

        #expect(model.state == .target)
        #expect(model.content != nil)
        #expect(model.showsWebLink)
    }

    @Test("the not-found copy reads in every locale", arguments: ["de", "en", "es", "fr", "ja", "pt", "zh-Hans"])
    func notFoundLocales(identifier: String) {
        let locale = Locale(identifier: identifier)
        let text = LocalizedStringResource.targetNotFound.resolved(in: locale)

        #expect(text.isEmpty == false)
        #expect(text != "target_not_found")
        #expect(text.contains("%") == false, "\(identifier): \(text)")
        #expect(text.contains("{") == false, "\(identifier): \(text)")
    }

    @Test("the not-found copy is translated, not English", arguments: ["de", "es", "fr", "ja", "pt", "zh-Hans"])
    func notFoundTranslated(identifier: String) {
        let english = LocalizedStringResource.targetNotFound.resolved(in: Locale(identifier: "en"))
        let text = LocalizedStringResource.targetNotFound.resolved(in: Locale(identifier: identifier))

        #expect(text != english, "\(identifier): \(text)")
    }

    @Test("the English not-found copy never says only the owner can open the target")
    func notFoundEnglish() {
        let text = LocalizedStringResource.targetNotFound.resolved(in: Locale(identifier: "en"))

        #expect(text == "This target can't be opened. It is gone, or you can no longer see it.")
        #expect(text.localizedCaseInsensitiveContains("owner") == false)
    }

    @Test("a failure after a 404 never shows a copy saved since")
    func failureAfterNotFound() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let answer = OSAllocatedUnfairLock(initialState: 404)
        let api = FixtureAPI(
            isOffline: { answer.withLock { $0 } == 0 },
            answering: { id in id == Operations.GetMyTarget.id && answer.withLock { $0 } == 404 ? Self.notFound : nil },
            status: { id in id == Operations.GetMyTarget.id && answer.withLock { $0 } == 404 ? 404 : nil }
        )
        let model = TargetModel(targetID: 3, api: api.client, cache: cache)
        await model.load()
        #expect(model.state == .notFound)

        // Another screen saves the target again; then this one's request fails.
        await Self.model(cache: cache).load()
        #expect(try await cache.cached(.target(id: 3)) != nil)
        answer.withLock { $0 = 0 }
        await model.load()

        #expect(model.state == .notFound)
        #expect(model.content == nil)
        withExtendedLifetime(container) {}
    }

    @Test("an answer the app cannot read is a failure, not a refusal")
    func unreadableAnswer() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        await Self.model(cache: cache).load()
        let model = Self.model(Data(#"{"data": {"target": 3}}"#.utf8), cache: cache)
        await model.load()

        #expect(model.state == .target)
        #expect(model.isNotFound == false)
        #expect(model.lastLoadFailed)
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
        #expect(try await cache.cached(.target(id: 3)) != nil)
        withExtendedLifetime(container) {}
    }

    // MARK: Offline, races and the web

    @Test("offline reads the cached target, and with nothing saved says so")
    func offline() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let online = Self.model(cache: cache)
        await online.load()
        #expect(online.offlineBanner == nil)

        let unreachable = FixtureAPI(unreachable: [Operations.GetMyTarget.id]).client
        let offline = TargetModel(targetID: 3, api: unreachable, cache: cache)
        await offline.load()
        #expect(offline.state == .target)
        #expect(offline.content?.header.name == "1.0 launch")
        #expect(offline.content?.risk != nil)
        #expect(offline.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))

        let other = TargetModel(targetID: 99, api: unreachable, cache: cache)
        await other.load()
        #expect(other.state == .nothingSaved)
        withExtendedLifetime(container) {}
    }

    @Test("a refresh error keeps the target shown")
    func refreshErrorKeeps() async {
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let model = TargetModel(
            targetID: 3,
            api: FixtureAPI(isOffline: { isOffline.withLock { $0 } }).client,
            now: { Self.fetched }
        )
        await model.load()

        isOffline.withLock { $0 = true }
        await model.load()

        #expect(model.content?.header.name == "1.0 launch")
        #expect(model.lastLoadFailed)
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
    }

    @Test("coming back online asks again, so a change made offline shows")
    func reconnectReloads() async throws {
        let connection = ConnectivitySwitch(online: true)
        let missed = OSAllocatedUnfairLock(initialState: false)
        let missedData = try Self.targetData { try Self.setTarget("status", "missed", in: &$0) }
        let api = FixtureAPI(answering: { id in
            id == Operations.GetMyTarget.id && missed.withLock { $0 } ? missedData : nil
        })
        let model = TargetModel(targetID: 3, api: api.client, connectivity: connection.connectivity)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.isListening }
        await model.load()
        #expect(model.content?.header.status == .atRisk)

        connection.set(online: false)
        await waitUntil { !model.isOnline }
        missed.withLock { $0 = true }
        connection.set(online: true)

        await waitUntil { model.content?.header.status == .missed }
        #expect(model.isOnline)
        #expect(model.content?.risk == nil)
    }

    @Test("an older answer that lands last never replaces the newer target")
    func olderAnswerLast() async throws {
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let missed = OSAllocatedUnfairLock(initialState: false)
        let gate = RequestGate()
        let missedData = try Self.targetData { try Self.setTarget("status", "missed", in: &$0) }
        let api = FixtureAPI(
            answering: { id in id == Operations.GetMyTarget.id && missed.withLock { $0 } ? missedData : nil },
            onRequest: { id, _, _ in if id == Operations.GetMyTarget.id { sent.withLock { $0 += 1 } } },
            hold: { id in
                if id == Operations.GetMyTarget.id, sent.withLock({ $0 }) == 1 { await gate.wait() }
            }
        )
        let model = TargetModel(targetID: 3, api: api.client)

        // The first load is held; the second answers that the target was
        // missed; then the first lands with the target as it was.
        let first = Task { await model.load() }
        await gate.untilHeld()
        missed.withLock { $0 = true }
        await model.load()
        #expect(model.content?.header.status == .missed)
        missed.withLock { $0 = false }
        gate.open()
        await first.value

        #expect(model.content?.header.status == .missed)
        #expect(sent.withLock { $0 } == 2)
    }

    @Test("the target's web page opens only while the target shows")
    func webLink() async throws {
        let model = Self.model()
        let url = try #require(model.webTargetURL)
        #expect(StrideWeb.isStridePage(url))
        #expect(url.path() == "/targets/3")
        #expect(url.query() == "web=1")
        #expect(model.showsWebLink == false)

        await model.load()
        #expect(model.showsWebLink)
    }

    @Test("with no client there is nothing to ask, so it keeps loading")
    func noClient() async {
        let model = TargetModel(targetID: 3, api: nil)
        await model.load()

        #expect(model.state == .loading)
        #expect(model.lastLoadFailed == false)
    }

    @Test("the router opens a target with its own model")
    func routerModel() {
        let model = AppRouter(api: FixtureAPI().client).targetModel(for: 7)

        #expect(model.targetID == 7)
        #expect(model.state == .loading)
    }

    private static func english(_ resource: LocalizedStringResource) -> String {
        resource.resolved(in: english)
    }
}
