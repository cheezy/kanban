import Foundation
import OpenAPIRuntime
import os
import SQLite3
import SwiftData
import Testing

@testable import StrideKit

@Suite(.timeLimit(.minutes(1)))
struct CacheTests {
    private let container: TemporaryDirectory
    private let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_795_000_000))
    private let api: any StrideAPI = FixtureAPI().client

    init() throws {
        container = try TemporaryDirectory()
    }

    // MARK: Storing and reading

    @Test("stores and reads the decisions list with its fetch time")
    func decisions() async throws {
        let cache = makeCache()
        let decisions = try await decisionList()

        let fetchedAt = try await cache.store(decisions, for: .decisions, since: cache.epoch)

        let cached = try #require(try await cache.cached(.decisions))
        #expect(cached.value == decisions)
        #expect(cached.fetchedAt == clock.withLock { $0 })
        #expect(fetchedAt == cached.fetchedAt)
    }

    @Test("an empty cache reads as nothing cached")
    func empty() async throws {
        let cache = makeCache()

        #expect(try await cache.cached(.decisions) == nil)
        #expect(try await cache.cached(.review(taskID: 1)) == nil)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v1")) == nil)
    }

    @Test("stores and reads the agents and their goals, kept only while unlocked")
    func agents() async throws {
        let cache = makeCache()
        let agents = try await api.listMyAgents().ok.body.json.data

        let fetchedAt = try await cache.store(agents, for: .agents, since: cache.epoch)

        let cached = try #require(try await cache.cached(.agents))
        #expect(cached.value == agents)
        #expect(cached.fetchedAt == fetchedAt)
        #expect(CacheKind.agents.limit == nil)
        #expect(CacheKind.agents.store == .whileUnlocked)
    }

    @Test("a list saved by 1.0 still opens without the fields 1.1 added, and the next answer replaces it")
    func agentsSavedBeforeTheSignals() async throws {
        let cache = makeCache()
        let fixture = try FixtureAPI.fixture(named: Operations.ListMyAgents.id)
        let saved = try await FixtureAPI(replacing: [Operations.ListMyAgents.id: Self.withoutSignals(fixture)])
            .client.listMyAgents().ok.body.json.data
        // What 1.0 wrote: none of the fields 1.1's lights and lines added.
        let written = try #require(String(data: JSONEncoder().encode(saved), encoding: .utf8))
        #expect(Self.signalFields.filter { written.contains("\"\($0)\"") } == [])
        try await cache.store(saved, for: .agents, since: cache.epoch)

        let opened = try #require(try await cache.cached(.agents)?.value)
        #expect(opened == saved)
        #expect(opened.agents.map(\.name) == ["Claude Opus 4.6", "Codex"])
        #expect(opened.agents.first?.currentTasks.first?.signal == nil)
        #expect(opened.agents.first?.liveReporting == nil)
        #expect(opened.signalMinutes == nil)

        let fetched = try await api.listMyAgents().ok.body.json.data
        try await cache.store(fetched, for: .agents, since: cache.epoch)

        #expect(try await cache.cached(.agents)?.value == fetched)
        #expect(fetched.signalMinutes != nil)
    }

    @Test("a list a 1.0 beta saved, before current_tasks, reads as nothing saved, and the next answer replaces it")
    func agentsSavedByABeta() async throws {
        let cache = makeCache()
        let fixture = try JSONSerialization.jsonObject(with: FixtureAPI.fixture(named: Operations.ListMyAgents.id))
        let data = try #require((fixture as? [String: Any])?["data"] as? [String: Any])
        let agents = try #require(data["agents"] as? [[String: Any]])
        // The keys of an agent in the contract at 1.0.0 beta 2.
        let known = [
            "name", "owner", "status", "stuck", "dormant", "last_active_at", "current_task", "today", "last_7d",
        ]
        let body: [String: Any] = [
            "agents": agents.map { agent in agent.filter { known.contains($0.key) } },
            "goals": try #require(data["goals"]),
        ]
        let saved = try JSONDecoder().decode(
            OpenAPIObjectContainer.self,
            from: JSONSerialization.data(withJSONObject: body)
        )
        try await cache.store(saved, for: CacheKey<OpenAPIObjectContainer>(kind: .agents, itemID: "me"), since: cache.epoch)

        #expect(try await cache.cached(.agents) == nil)

        let fetched = try await api.listMyAgents().ok.body.json.data
        try await cache.store(fetched, for: .agents, since: cache.epoch)
        #expect(try await cache.cached(.agents)?.value == fetched)
    }

    private static let signalFields = [
        "signal", "last_signal_at", "live_reporting", "signal_minutes", "step", "step_started_at", "waiting",
        "failed_hook", "idle_until", "idle_hours",
    ]

    /// A `listMyAgents` body as the server sent it to version 1.0.
    private static func withoutSignals(_ body: Data) throws -> Data {
        func strip(_ value: Any) -> Any {
            switch value {
            case let object as [String: Any]: object.filter { !signalFields.contains($0.key) }.mapValues(strip)
            case let list as [Any]: list.map(strip)
            default: value
            }
        }
        return try JSONSerialization.data(withJSONObject: strip(JSONSerialization.jsonObject(with: body)))
    }

    @Test("stores and reads the targets list, kept only while unlocked")
    func targets() async throws {
        let cache = makeCache()
        let targets = try await api.listMyTargets().ok.body.json.data.targets

        let fetchedAt = try await cache.store(targets, for: .targets, since: cache.epoch)

        let cached = try #require(try await cache.cached(.targets))
        #expect(cached.value == targets)
        #expect(cached.value.map(\.name) == ["1.0 launch", "SOC 2 evidence"])
        #expect(cached.fetchedAt == fetchedAt)
        #expect(CacheKind.targets.limit == nil)
        #expect(CacheKind.targets.store == .whileUnlocked)
    }

    @Test("stores and reads one target with its goals and risk, kept only while unlocked")
    func target() async throws {
        let cache = makeCache()
        let target = try await targetDetail()

        let fetchedAt = try await cache.store(target, for: .target(id: 3), since: cache.epoch)

        let cached = try #require(try await cache.cached(.target(id: 3)))
        #expect(cached.value == target)
        #expect(cached.value.goals.map(\.identifier) == ["G88"])
        #expect(cached.fetchedAt == fetchedAt)
        #expect(try await cache.cached(.target(id: 4)) == nil)
        #expect(CacheKind.target.limit == Cache.openedLimit)
        #expect(CacheKind.target.store == .whileUnlocked)
    }

    @Test("stores and reads one goal with its tasks by column, kept only while unlocked")
    func goal() async throws {
        let cache = makeCache()
        let goal = try await goalDetail()

        let fetchedAt = try await cache.store(goal, for: .goal(id: 4790), since: cache.epoch)

        let cached = try #require(try await cache.cached(.goal(id: 4790)))
        #expect(cached.value == goal)
        #expect(cached.value.goal.identifier == "G88")
        #expect(cached.fetchedAt == fetchedAt)
        #expect(try await cache.cached(.goal(id: 4791)) == nil)
        #expect(try await cache.cached(.target(id: 4790)) == nil)
        #expect(CacheKind.goal.limit == Cache.openedLimit)
        #expect(CacheKind.goal.store == .whileUnlocked)
    }

    @Test("stores each Goals filter's first page apart, kept only while unlocked")
    func goals() async throws {
        let cache = makeCache()
        let open = try await api.listMyGoals(query: .init(filter: .open)).ok.body.json.data
        let done = try FixtureAPI.goalList(.done)
        let doneAPI = FixtureAPI(replacing: [Operations.ListMyGoals.id: done]).client
        let doneList = try await doneAPI.listMyGoals(query: .init(filter: .done)).ok.body.json.data

        try await cache.store(open, for: .goals(filter: .open), since: cache.epoch)
        try await cache.store(doneList, for: .goals(filter: .done), since: cache.epoch)

        #expect(try await cache.cached(.goals(filter: .open))?.value == open)
        #expect(try await cache.cached(.goals(filter: .done))?.value == doneList)
        #expect(try await cache.cached(.goals(filter: .noTarget)) == nil)
        #expect(open != doneList)
        #expect(CacheKind.goals.limit == nil)
        #expect(CacheKind.goals.store == .whileUnlocked)
    }

    @Test("stores the notification settings and the person apart, kept only while unlocked")
    func settings() async throws {
        let cache = makeCache()
        let settings = try await api.getMyNotificationSettings().ok.body.json.data
        let me = try await api.getMe().ok.body.json.data

        let fetchedAt = try await cache.store(settings, for: .notificationSettings, since: cache.epoch)
        try await cache.store(me, for: .me, since: cache.epoch)

        let cached = try #require(try await cache.cached(.notificationSettings))
        #expect(cached.value == settings)
        #expect(cached.fetchedAt == fetchedAt)
        #expect(try await cache.cached(.me)?.value == me)
        #expect(CacheKind.settings.limit == nil)
        #expect(CacheKind.settings.store == .whileUnlocked)
    }

    @Test("a newer response replaces the older one, with its own fetch time")
    func replaces() async throws {
        let cache = makeCache()
        var decisions = try await decisionList()
        try await cache.store(decisions, for: .decisions, since: cache.epoch)

        decisions.summary.waiting = 99
        let later = advanceClock(by: 60)
        try await cache.store(decisions, for: .decisions, since: cache.epoch)

        let cached = try #require(try await cache.cached(.decisions))
        #expect(cached.value.summary.waiting == 99)
        #expect(cached.fetchedAt == later)
    }

    @Test("a value changed after its fetch keeps the time it was fetched")
    func keepsGivenFetchTime() async throws {
        let cache = makeCache()
        let decisions = try await decisionList()
        let fetched = clock.withLock { $0 }
        _ = advanceClock(by: 60)

        let stored = try await cache.store(decisions, for: .decisions, fetchedAt: fetched, since: cache.epoch)

        #expect(stored == fetched)
        #expect(try await cache.cached(.decisions)?.fetchedAt == fetched)
    }

    // MARK: The limits

    @Test("keeps only the last 20 opened reviews")
    func reviewLimit() async throws {
        let cache = makeCache()
        let review = try await reviewDetail()

        for taskID in 1...Cache.openedLimit {
            advanceClock(by: 1)
            try await cache.store(review, for: .review(taskID: taskID), since: cache.epoch)
        }
        // Opening the first again makes the second the oldest.
        advanceClock(by: 1)
        try await cache.store(review, for: .review(taskID: 1), since: cache.epoch)
        advanceClock(by: 1)
        try await cache.store(review, for: .review(taskID: 21), since: cache.epoch)

        #expect(try await cache.cached(.review(taskID: 2)) == nil)
        for taskID in [1] + Array(3...21) {
            #expect(try await cache.cached(.review(taskID: taskID)) != nil, "review \(taskID)")
        }
    }

    @Test("only the last 20 read-only tasks opened are kept")
    func taskLimit() async throws {
        let cache = makeCache()
        let task = try await taskDetail()

        for taskID in 1...Cache.openedLimit {
            advanceClock(by: 1)
            try await cache.store(task, for: .task(taskID: taskID), since: cache.epoch)
        }
        // Opening the first again makes the second the oldest.
        advanceClock(by: 1)
        try await cache.store(task, for: .task(taskID: 1), since: cache.epoch)
        advanceClock(by: 1)
        try await cache.store(task, for: .task(taskID: 21), since: cache.epoch)

        #expect(try await cache.cached(.task(taskID: 2)) == nil)
        for taskID in [1] + Array(3...21) {
            #expect(try await cache.cached(.task(taskID: taskID)) != nil, "task \(taskID)")
        }
        // The tasks do not crowd out the reviews: each kind keeps its own 20.
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        #expect(try await cache.cached(.review(taskID: 1)) != nil)
        #expect(try await cache.cached(.task(taskID: 3)) != nil)
    }

    @Test("only the last 20 targets opened are kept")
    func targetLimit() async throws {
        let cache = makeCache()
        let target = try await targetDetail()

        for id in 1...Cache.openedLimit {
            advanceClock(by: 1)
            try await cache.store(target, for: .target(id: id), since: cache.epoch)
        }
        // Opening the first again makes the second the oldest.
        advanceClock(by: 1)
        try await cache.store(target, for: .target(id: 1), since: cache.epoch)
        advanceClock(by: 1)
        try await cache.store(target, for: .target(id: 21), since: cache.epoch)

        #expect(try await cache.cached(.target(id: 2)) == nil)
        for id in [1] + Array(3...21) {
            #expect(try await cache.cached(.target(id: id)) != nil, "target \(id)")
        }
    }

    @Test("only the last 20 goals opened are kept")
    func goalLimit() async throws {
        let cache = makeCache()
        let goal = try await goalDetail()

        for id in 1...Cache.openedLimit {
            advanceClock(by: 1)
            try await cache.store(goal, for: .goal(id: id), since: cache.epoch)
        }
        // Opening the first again makes the second the oldest.
        advanceClock(by: 1)
        try await cache.store(goal, for: .goal(id: 1), since: cache.epoch)
        advanceClock(by: 1)
        try await cache.store(goal, for: .goal(id: 21), since: cache.epoch)

        #expect(try await cache.cached(.goal(id: 2)) == nil)
        for id in [1] + Array(3...21) {
            #expect(try await cache.cached(.goal(id: id)) != nil, "goal \(id)")
        }
    }

    @Test("the review just opened is kept even when the clock goes back")
    func clockBack() async throws {
        let cache = makeCache()
        let review = try await reviewDetail()
        for taskID in 1...Cache.openedLimit {
            advanceClock(by: 1)
            try await cache.store(review, for: .review(taskID: taskID), since: cache.epoch)
        }

        advanceClock(by: -3_600)
        try await cache.store(review, for: .review(taskID: 21), since: cache.epoch)

        #expect(try await cache.cached(.review(taskID: 21)) != nil)
        #expect(try await cache.cached(.review(taskID: 1)) == nil)
    }

    @Test("evicting a review removes its files")
    func evictionRemovesFiles() async throws {
        let cache = makeCache()
        let review = try await reviewDetail()
        let file = try await reviewFile()
        try await cache.store(review, for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(file, for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: cache.epoch)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v1")) != nil)

        for taskID in 2...(Cache.openedLimit + 1) {
            advanceClock(by: 1)
            try await cache.store(review, for: .review(taskID: taskID), since: cache.epoch)
        }

        #expect(try await cache.cached(.review(taskID: 1)) == nil)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v1")) == nil)
    }

    @Test("forgetting a review removes it and its files, and leaves the others")
    func forget() async throws {
        let cache = makeCache()
        let review = try await reviewDetail()
        try await cache.store(review, for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(try await reviewFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: cache.epoch)
        try await cache.store(review, for: .review(taskID: 2), since: cache.epoch)

        try await cache.forget(.review(taskID: 1))
        try await cache.forget(.review(taskID: 3))

        #expect(try await cache.cached(.review(taskID: 1)) == nil)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v1")) == nil)
        #expect(try await cache.cached(.review(taskID: 2)) != nil)
    }

    @Test("forgetting the reviews a queue no longer lists removes them and their files, and keeps the listed")
    func forgetReviewsNotListed() async throws {
        let cache = makeCache()
        let review = try await reviewDetail()
        let file = try await reviewFile()
        for taskID in [1, 2] {
            try await cache.store(review, for: .review(taskID: taskID), since: cache.epoch)
            try await cache.store(file, for: .reviewFile(taskID: taskID, index: 0, filesVersion: "v1"), since: cache.epoch)
        }

        try await cache.forgetReviews(notIn: [2], since: cache.epoch)

        #expect(try await cache.cached(.review(taskID: 1)) == nil)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v1")) == nil)
        #expect(try await cache.cached(.review(taskID: 2)) != nil)
        #expect(try await cache.cached(.reviewFile(taskID: 2, index: 0, filesVersion: "v1")) != nil)
    }

    @Test("a review whose load set out after the queue is kept, though the queue does not list it")
    func forgetReviewsKeepsNewer() async throws {
        let cache = makeCache()
        let queueSetOut = await cache.epoch
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)

        try await cache.forgetReviews(notIn: [], since: queueSetOut)

        #expect(try await cache.cached(.review(taskID: 1)) != nil)
    }

    @Test("a review whose load set out before the queue and was stored before its answer is removed")
    func forgetReviewsRemovesOneStoredWhileTheQueueWasOnItsWay() async throws {
        let cache = makeCache()
        let loadSetOut = await cache.epoch
        let queueSetOut = await cache.epoch
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: loadSetOut)

        try await cache.forgetReviews(notIn: [], since: queueSetOut)

        #expect(try await cache.cached(.review(taskID: 1)) == nil)
    }

    @Test("a queue older than the one already given removes nothing, though it refuses an older load of a review it left out")
    func olderQueueRemovesNothingButRefuses() async throws {
        let cache = makeCache()
        // The load set out before both queues, so the older one, applied,
        // would remove the review.
        let loadSetOut = await cache.epoch
        let olderQueue = await cache.epoch
        let loadBetween = await cache.epoch
        let newerQueue = await cache.epoch
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: loadSetOut)

        try await cache.forgetReviews(notIn: [1], since: newerQueue)
        try await cache.forgetReviews(notIn: [], since: olderQueue)

        #expect(try await cache.cached(.review(taskID: 1)) != nil)
        // It still left the review out, so a load that set out before it is
        // refused, and one that set out after it is kept.
        let review = try await reviewDetail()
        await #expect(throws: CacheError.superseded) {
            try await cache.store(review, for: .review(taskID: 1), since: loadSetOut)
        }
        await #expect(throws: CacheError.superseded) {
            try await cache.store(try await reviewFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: loadSetOut)
        }
        try await cache.store(review, for: .review(taskID: 1), since: loadBetween)
        #expect(try await cache.cached(.review(taskID: 1)) != nil)
    }

    @Test("a queue overtaken before it showed removes nothing, and refuses an older load of a review it left out")
    func overtakenQueueNoted() async throws {
        let cache = makeCache()
        let loadSetOut = await cache.epoch
        let overtaken = await cache.epoch
        let loadBetween = await cache.epoch
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: loadSetOut)

        await cache.noteOvertakenQueue(listing: [], since: overtaken)

        #expect(try await cache.cached(.review(taskID: 1)) != nil)
        let review = try await reviewDetail()
        await #expect(throws: CacheError.superseded) {
            try await cache.store(review, for: .review(taskID: 1), since: loadSetOut)
        }
        try await cache.store(review, for: .review(taskID: 1), since: loadBetween)
        #expect(try await cache.cached(.review(taskID: 1)) != nil)
    }

    @Test("a queue from before a wipe changes nothing")
    func queueFromBeforeAWipeIgnored() async throws {
        let cache = makeCache()
        // Moments start again after the wipe, so the old queue's moment is
        // past the store's and only the wipes count can keep the review.
        for _ in 1...5 { _ = await cache.epoch }
        let queueSetOut = await cache.epoch
        try await cache.wipe()
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)

        try await cache.forgetReviews(notIn: [], since: queueSetOut)

        #expect(try await cache.cached(.review(taskID: 1)) != nil)
    }

    @Test("forgetting reviews with none cached is a no-op, and leaves the other kinds")
    func forgetReviewsWithNoneCached() async throws {
        let cache = makeCache()
        try await cache.store(try await decisionList(), for: .decisions, since: cache.epoch)
        try await cache.store(try await taskDetail(), for: .task(taskID: 1), since: cache.epoch)

        try await cache.forgetReviews(notIn: [], since: cache.epoch)

        #expect(try await cache.cached(.decisions) != nil)
        #expect(try await cache.cached(.task(taskID: 1)) != nil)
    }

    // MARK: Refusing late stores

    @Test("a review and its file whose load set out before the review was forgotten are refused")
    func storeAfterForgetRefused() async throws {
        let cache = makeCache()
        let setOut = await cache.epoch
        // Nothing is cached yet: the forget still refuses the load on its way.
        try await cache.forget(.review(taskID: 1))

        await #expect(throws: CacheError.superseded) {
            try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: setOut)
        }
        await #expect(throws: CacheError.superseded) {
            try await cache.store(try await reviewFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: setOut)
        }
        #expect(try await cache.cached(.review(taskID: 1)) == nil)
    }

    @Test("a review whose load set out after it was forgotten, as a resubmission's, is kept with its file")
    func resubmissionKept() async throws {
        let cache = makeCache()
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.forget(.review(taskID: 1))

        let setOut = await cache.epoch
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: setOut)
        try await cache.store(try await reviewFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: setOut)

        #expect(try await cache.cached(.review(taskID: 1)) != nil)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v1")) != nil)
    }

    @Test("forgetting one review refuses no other kind and no other review")
    func forgetRefusesOnlyItsReview() async throws {
        let cache = makeCache()
        let setOut = await cache.epoch
        try await cache.forget(.review(taskID: 1))

        try await cache.store(try await reviewDetail(), for: .review(taskID: 2), since: setOut)
        try await cache.store(try await taskDetail(), for: .task(taskID: 1), since: setOut)

        #expect(try await cache.cached(.review(taskID: 2)) != nil)
        #expect(try await cache.cached(.task(taskID: 1)) != nil)
    }

    @Test("a review the queue did not list, whose load set out before the queue, is refused with its file")
    func storeBeforeQueueRefused() async throws {
        let cache = makeCache()
        let loadSetOut = await cache.epoch
        try await cache.forgetReviews(notIn: [2], since: cache.epoch)

        await #expect(throws: CacheError.superseded) {
            try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: loadSetOut)
        }
        await #expect(throws: CacheError.superseded) {
            try await cache.store(try await reviewFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: loadSetOut)
        }
        #expect(try await cache.cached(.review(taskID: 1)) == nil)
    }

    @Test("a review the queue listed, or whose load set out after the queue, is kept")
    func storeQueueListedOrNewerKept() async throws {
        let cache = makeCache()
        let loadSetOut = await cache.epoch
        try await cache.forgetReviews(notIn: [2], since: cache.epoch)

        try await cache.store(try await reviewDetail(), for: .review(taskID: 2), since: loadSetOut)
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)

        #expect(try await cache.cached(.review(taskID: 2)) != nil)
        #expect(try await cache.cached(.review(taskID: 1)) != nil)
    }

    @Test("a file whose ask set out before a queue that left its review out is refused, though the review was stored again since")
    func fileAskedBeforeTheQueueRefusedAfterAResubmission() async throws {
        let cache = makeCache()
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        let fileSetOut = await cache.epoch
        try await cache.forgetReviews(notIn: [], since: cache.epoch)
        // Resubmitted with a new files version, loaded after the queue.
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(try await reviewFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v2"), since: cache.epoch)

        await #expect(throws: CacheError.superseded) {
            try await cache.store(try await reviewFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: fileSetOut)
        }
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v2")) != nil)
    }

    @Test("a queue that left a review out still refuses an older load of it after a newer queue lists it again")
    func olderQueueThatLeftAReviewOutStillRefuses() async throws {
        let cache = makeCache()
        let loadSetOut = await cache.epoch
        try await cache.forgetReviews(notIn: [], since: cache.epoch)
        let loadBetween = await cache.epoch
        try await cache.forgetReviews(notIn: [1], since: cache.epoch)

        await #expect(throws: CacheError.superseded) {
            try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: loadSetOut)
        }
        await #expect(throws: CacheError.superseded) {
            try await cache.store(try await reviewFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: loadSetOut)
        }
        // A load that set out after the queue that left it out is kept.
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: loadBetween)
        #expect(try await cache.cached(.review(taskID: 1)) != nil)
    }

    @Test("a review pushed out for room no longer counts as stored after the queue, so the queue removes an older load of it")
    func evictedReviewForgetsItsStore() async throws {
        let cache = makeCache()
        let review = try await reviewDetail()
        let olderLoad = await cache.epoch
        let queueSetOut = await cache.epoch
        try await cache.store(review, for: .review(taskID: 1), since: cache.epoch)
        for taskID in 2...(Cache.openedLimit + 1) {
            advanceClock(by: 1)
            try await cache.store(review, for: .review(taskID: taskID), since: cache.epoch)
        }
        try #require(try await cache.cached(.review(taskID: 1)) == nil)
        advanceClock(by: 1)
        try await cache.store(review, for: .review(taskID: 1), since: olderLoad)

        try await cache.forgetReviews(notIn: [], since: queueSetOut)

        #expect(try await cache.cached(.review(taskID: 1)) == nil)
    }

    @Test("a wipe clears the forgotten reviews and the queue, so the next person's loads are kept")
    func wipeClearsRecords() async throws {
        let cache = makeCache()
        for _ in 1...5 { _ = await cache.epoch }
        try await cache.forget(.review(taskID: 1))
        try await cache.forgetReviews(notIn: [], since: cache.epoch)

        try await cache.wipe()

        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(try await reviewDetail(), for: .review(taskID: 2), since: cache.epoch)
        #expect(try await cache.cached(.review(taskID: 1)) != nil)
        #expect(try await cache.cached(.review(taskID: 2)) != nil)
    }

    @Test("a wipe clears when each review was stored, so a queue after it removes one stored again by the next person")
    func wipeClearsStoredMoments() async throws {
        let cache = makeCache()
        for _ in 1...5 { _ = await cache.epoch }
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)

        try await cache.wipe()

        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.forgetReviews(notIn: [], since: cache.epoch)
        #expect(try await cache.cached(.review(taskID: 1)) == nil)
    }

    // MARK: Scrubbing

    @Test("forgetting a cached review scrubs its store; forgetting nothing or another kind does not")
    func forgetScrubsOnlyARemovedReview() async throws {
        let scrubbed = OSAllocatedUnfairLock<[URL]>(initialState: [])
        let cache = makeCache(scrub: { url in scrubbed.withLock { $0.append(url) }; return true })
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(try await taskDetail(), for: .task(taskID: 1), since: cache.epoch)

        try await cache.forget(.review(taskID: 2))
        try await cache.forget(.task(taskID: 1))
        #expect(scrubbed.withLock { $0 }.isEmpty)

        try await cache.forget(.review(taskID: 1))
        let paths = scrubbed.withLock { $0 }.map { $0.path(percentEncoded: false) }
        #expect(paths == [try storeFile(.whileUnlocked).path(percentEncoded: false)])
    }

    @Test("a queue that removes a review scrubs its store; one that removes nothing does not")
    func forgetReviewsScrubsOnlyWhenRemoving() async throws {
        let scrubbed = OSAllocatedUnfairLock(initialState: 0)
        let cache = makeCache(scrub: { _ in scrubbed.withLock { $0 += 1 }; return true })
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)

        try await cache.forgetReviews(notIn: [1], since: cache.epoch)
        #expect(scrubbed.withLock { $0 } == 0)

        try await cache.forgetReviews(notIn: [], since: cache.epoch)
        #expect(scrubbed.withLock { $0 } == 1)
    }

    @Test("storing scrubs the store only when it drops a review past the limit")
    func evictionScrubsOnlyWhenDropping() async throws {
        let scrubbed = OSAllocatedUnfairLock(initialState: 0)
        let cache = makeCache(scrub: { _ in scrubbed.withLock { $0 += 1 }; return true })
        let review = try await reviewDetail()
        let task = try await taskDetail()
        for taskID in 1...Cache.openedLimit {
            advanceClock(by: 1)
            try await cache.store(review, for: .review(taskID: taskID), since: cache.epoch)
            try await cache.store(task, for: .task(taskID: taskID), since: cache.epoch)
        }
        try await cache.store(task, for: .task(taskID: Cache.openedLimit + 1), since: cache.epoch)
        #expect(scrubbed.withLock { $0 } == 0)

        advanceClock(by: 1)
        try await cache.store(review, for: .review(taskID: Cache.openedLimit + 1), since: cache.epoch)

        #expect(scrubbed.withLock { $0 } == 1)
        #expect(try await cache.cached(.review(taskID: 1)) == nil)
    }

    @Test("storing a file of a new files version scrubs the store; one of the same version does not")
    func newFilesVersionScrubs() async throws {
        let scrubbed = OSAllocatedUnfairLock(initialState: 0)
        let cache = makeCache(scrub: { _ in scrubbed.withLock { $0 += 1 }; return true })
        let file = try await reviewFile()
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(file, for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: cache.epoch)
        try await cache.store(file, for: .reviewFile(taskID: 1, index: 1, filesVersion: "v1"), since: cache.epoch)
        #expect(scrubbed.withLock { $0 } == 0)

        try await cache.store(file, for: .reviewFile(taskID: 1, index: 0, filesVersion: "v2"), since: cache.epoch)

        #expect(scrubbed.withLock { $0 } == 1)
    }

    @Test("a review this version cannot read goes with a scrub; another kind's goes without")
    func unreadableReviewScrubs() async throws {
        let scrubbed = OSAllocatedUnfairLock(initialState: 0)
        let cache = makeCache(scrub: { _ in scrubbed.withLock { $0 += 1 }; return true })
        let unreadable = ["not", "a", "review"]
        try await cache.store(unreadable, for: CacheKey<[String]>(kind: .task, itemID: "1"), since: cache.epoch)
        #expect(try await cache.cached(.task(taskID: 1)) == nil)
        #expect(scrubbed.withLock { $0 } == 0)

        try await cache.store(unreadable, for: CacheKey<[String]>(kind: .review, itemID: "1"), since: cache.epoch)
        #expect(try await cache.cached(.review(taskID: 1)) == nil)

        #expect(scrubbed.withLock { $0 } == 1)
    }

    @Test("a scrub stopped short is run again at the next store of a review, and one that ran owes nothing")
    func failedScrubRunsAgainAtTheNextStore() async throws {
        let answers = OSAllocatedUnfairLock(initialState: [false])
        let scrubbed = OSAllocatedUnfairLock(initialState: 0)
        let cache = makeCache(scrub: { _ in
            scrubbed.withLock { $0 += 1 }
            return answers.withLock { $0.isEmpty ? true : $0.removeFirst() }
        })
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.forget(.review(taskID: 1))
        try #require(scrubbed.withLock { $0 } == 1)

        try await cache.store(try await taskDetail(), for: .task(taskID: 1), since: cache.epoch)
        #expect(scrubbed.withLock { $0 } == 1)

        try await cache.store(try await reviewDetail(), for: .review(taskID: 2), since: cache.epoch)
        #expect(scrubbed.withLock { $0 } == 2)

        try await cache.store(try await reviewDetail(), for: .review(taskID: 3), since: cache.epoch)
        #expect(scrubbed.withLock { $0 } == 2)
    }

    @Test("a scrub owed runs at a forget or a queue that removes nothing")
    func failedScrubRunsAgainAtTheNextForget() async throws {
        let answers = OSAllocatedUnfairLock(initialState: [false, false])
        let scrubbed = OSAllocatedUnfairLock(initialState: 0)
        let cache = makeCache(scrub: { _ in
            scrubbed.withLock { $0 += 1 }
            return answers.withLock { $0.isEmpty ? true : $0.removeFirst() }
        })
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.forget(.review(taskID: 1))

        try await cache.forget(.review(taskID: 9))
        #expect(scrubbed.withLock { $0 } == 2)

        try await cache.forgetReviews(notIn: [], since: cache.epoch)
        #expect(scrubbed.withLock { $0 } == 3)

        try await cache.forgetReviews(notIn: [], since: cache.epoch)
        #expect(scrubbed.withLock { $0 } == 3)
    }

    @Test("a wipe owes no scrub, since it deletes the store files")
    func wipeOwesNoScrub() async throws {
        let scrubbed = OSAllocatedUnfairLock(initialState: 0)
        let cache = makeCache(scrub: { _ in scrubbed.withLock { $0 += 1 }; return false })
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.forget(.review(taskID: 1))
        try #require(scrubbed.withLock { $0 } == 1)

        try await cache.wipe()
        try await cache.store(try await reviewDetail(), for: .review(taskID: 2), since: cache.epoch)

        #expect(scrubbed.withLock { $0 } == 1)
    }

    @Test("a scrub stopped short is still owed after a relaunch, and one that ran is owed no more")
    func scrubOwedOutlivesTheProcess() async throws {
        let failing = makeCache(scrub: { _ in false })
        try await failing.store(try await reviewDetail(), for: .review(taskID: 1), since: failing.epoch)
        try await failing.forget(.review(taskID: 1))

        let scrubbed = OSAllocatedUnfairLock(initialState: 0)
        let counting: @Sendable (URL) -> Bool = { _ in scrubbed.withLock { $0 += 1 }; return true }
        let relaunched = makeCache(scrub: counting)
        try await relaunched.store(try await reviewDetail(), for: .review(taskID: 2), since: relaunched.epoch)
        #expect(scrubbed.withLock { $0 } == 1)

        let againRelaunched = makeCache(scrub: counting)
        try await againRelaunched.store(try await reviewDetail(), for: .review(taskID: 3), since: againRelaunched.epoch)
        #expect(scrubbed.withLock { $0 } == 1)
    }

    @Test("a wipe that cannot delete the cache folder owes a scrub, after a relaunch too")
    func failedWipeOwesAScrub() async throws {
        // A scrub stopped short first, so the debt is owed, and its marker
        // written, before the wipe deletes what it can of the folder.
        let failing = makeCache(scrub: { _ in false })
        try await failing.store(try await reviewDetail(), for: .review(taskID: 1), since: failing.epoch)
        try await failing.forget(.review(taskID: 1))
        let parent = container.url.path(percentEncoded: false)
        // The folder cannot leave a parent that refuses writes.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent)
        do {
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent) }
            await #expect(throws: CacheError.unavailable) {
                try await failing.wipe()
            }
        }

        let scrubbed = OSAllocatedUnfairLock(initialState: 0)
        let relaunched = makeCache(scrub: { _ in scrubbed.withLock { $0 += 1 }; return true })
        try await relaunched.store(try await reviewDetail(), for: .review(taskID: 2), since: relaunched.epoch)
        #expect(scrubbed.withLock { $0 } == 1)
    }

    @Test("a forget whose scrub a reader holds short still removes the review and throws nothing")
    func failedScrubKeepsTheForget() async throws {
        let ran = OSAllocatedUnfairLock(initialState: [Bool]())
        let cache = makeCache(scrub: { url in
            let answer = StoreScrub.run(url)
            ran.withLock { $0.append(answer) }
            return answer
        })
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(try await reviewFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: cache.epoch)
        let file = try storeFile(.whileUnlocked)

        var reader: OpaquePointer?
        defer { sqlite3_close_v2(reader) }
        try #require(sqlite3_open_v2(file.path(percentEncoded: false), &reader, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
        try #require(sqlite3_exec(reader, "BEGIN; SELECT count(*) FROM sqlite_master;", nil, nil, nil) == SQLITE_OK)

        await #expect(throws: Never.self) {
            try await cache.forget(.review(taskID: 1))
        }
        // The reader did stop the scrub short.
        try #require(ran.withLock { $0 } == [false])
        #expect(try await cache.cached(.review(taskID: 1)) == nil)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v1")) == nil)
    }

    @Test("this SQLite keeps a temporary copy in memory when the scrub asks it to")
    func tempStoreHonoured() throws {
        var handle: OpaquePointer?
        defer { sqlite3_close_v2(handle) }
        try #require(sqlite3_open_v2(":memory:", &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        for setting in StoreScrub.settings {
            try #require(sqlite3_exec(handle, setting, nil, nil, nil) == SQLITE_OK)
        }

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try #require(sqlite3_prepare_v2(handle, "PRAGMA temp_store", -1, &statement, nil) == SQLITE_OK)
        try #require(sqlite3_step(statement) == SQLITE_ROW)

        // 2 is MEMORY; a build that forces files would answer 1.
        #expect(sqlite3_column_int(statement, 0) == 2)
    }

    @Test("a forgotten review leaves no byte of its file in the store or its log")
    func forgetLeavesNoBytes() async throws {
        let cache = makeCache()
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(try await markedFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: cache.epoch)
        try #require(try storeHoldsMarker())

        try await cache.forget(.review(taskID: 1))

        #expect(try storeHoldsMarker() == false)
    }

    @Test("a review a queue removes leaves no byte of its file in the store or its log")
    func forgetReviewsLeavesNoBytes() async throws {
        let cache = makeCache()
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(try await markedFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: cache.epoch)
        try #require(try storeHoldsMarker())

        try await cache.forgetReviews(notIn: [], since: cache.epoch)

        #expect(try storeHoldsMarker() == false)
        #expect(try await cache.cached(.review(taskID: 1)) == nil)
    }

    @Test("the scrub keeps what is still cached readable")
    func scrubKeepsTheRest() async throws {
        let cache = makeCache()
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(try await reviewDetail(), for: .review(taskID: 2), since: cache.epoch)
        try await cache.store(try await reviewFile(), for: .reviewFile(taskID: 2, index: 0, filesVersion: "v1"), since: cache.epoch)

        try await cache.forget(.review(taskID: 1))

        #expect(try await cache.cached(.review(taskID: 2)) != nil)
        #expect(try await cache.cached(.reviewFile(taskID: 2, index: 0, filesVersion: "v1")) != nil)
        try await cache.store(try await reviewDetail(), for: .review(taskID: 3), since: cache.epoch)
        #expect(try await cache.cached(.review(taskID: 3)) != nil)

        // The first cache keeps its store open, so a scrub that broke the file
        // could still read back through it: a relaunched cache reads the file.
        let relaunched = makeCache()
        #expect(try await relaunched.cached(.review(taskID: 2)) != nil)
        #expect(try await relaunched.cached(.reviewFile(taskID: 2, index: 0, filesVersion: "v1")) != nil)
        #expect(try await relaunched.cached(.review(taskID: 3)) != nil)
    }

    @Test("a scrub says when a reader held the log, and runs clean once it lets go")
    func scrubReportsAHeldLog() async throws {
        let cache = makeCache(scrub: { _ in true })
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        let file = try storeFile(.whileUnlocked)

        // A read transaction opened while the log holds the store's frames
        // keeps a checkpoint from emptying it.
        var reader: OpaquePointer?
        defer { sqlite3_close_v2(reader) }
        try #require(sqlite3_open_v2(file.path(percentEncoded: false), &reader, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
        try #require(sqlite3_exec(reader, "BEGIN; SELECT count(*) FROM sqlite_master;", nil, nil, nil) == SQLITE_OK)

        #expect(StoreScrub.run(file) == false)

        try #require(sqlite3_exec(reader, "COMMIT", nil, nil, nil) == SQLITE_OK)
        #expect(StoreScrub.run(file))
    }

    @Test("a scrub of a store that cannot be opened reports it and creates no file")
    func scrubOfAMissingStore() throws {
        // The folder exists, so only the scrub's own open can keep the file
        // from being made.
        let missing = try storeFile(.whileUnlocked)

        #expect(StoreScrub.run(missing) == false)
        #expect(FileManager.default.fileExists(atPath: missing.path(percentEncoded: false)) == false)
    }

    @Test("a file is kept only with its review, and only for its files version")
    func fileNeedsReview() async throws {
        let cache = makeCache()
        let file = try await reviewFile()

        await #expect(throws: CacheError.parentNotCached) {
            try await cache.store(file, for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: cache.epoch)
        }

        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(file, for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: cache.epoch)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v2")) == nil)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v1"))?.value == file)
    }

    @Test("a file of a newer files version drops the review's older files")
    func newerFilesVersion() async throws {
        let cache = makeCache()
        let file = try await reviewFile()
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(try await reviewDetail(), for: .review(taskID: 2), since: cache.epoch)
        try await cache.store(file, for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: cache.epoch)
        try await cache.store(file, for: .reviewFile(taskID: 1, index: 1, filesVersion: "v1"), since: cache.epoch)
        try await cache.store(file, for: .reviewFile(taskID: 2, index: 0, filesVersion: "v1"), since: cache.epoch)

        try await cache.store(file, for: .reviewFile(taskID: 1, index: 0, filesVersion: "v2"), since: cache.epoch)

        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v1")) == nil)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 1, filesVersion: "v1")) == nil)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v2"))?.value == file)
        // Another review's files stay.
        #expect(try await cache.cached(.reviewFile(taskID: 2, index: 0, filesVersion: "v1"))?.value == file)
        #expect(try await cache.cached(.review(taskID: 1)) != nil)
    }

    // MARK: Wiping

    @Test("wipe removes everything")
    func wipe() async throws {
        let cache = makeCache()
        let marker = InstallMarker(container: container.url)
        try marker.create()
        try await cache.store(try await decisionList(), for: .decisions, since: cache.epoch)
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)
        try await cache.store(try await reviewFile(), for: .reviewFile(taskID: 1, index: 0, filesVersion: "v1"), since: cache.epoch)

        try await cache.wipe()

        #expect(try await cache.cached(.decisions) == nil)
        #expect(try await cache.cached(.review(taskID: 1)) == nil)
        #expect(try await cache.cached(.reviewFile(taskID: 1, index: 0, filesVersion: "v1")) == nil)
        #expect(marker.exists)

        // It keeps working after a wipe.
        try await cache.store(try await decisionList(), for: .decisions, since: cache.epoch)
        #expect(try await cache.cached(.decisions) != nil)
    }

    @Test("wipe leaves no file of the cache and keeps the install marker")
    func wipeRemovesFiles() async throws {
        let cache = makeCache()
        let marker = InstallMarker(container: container.url)
        try marker.create()
        try await cache.store(try await decisionList(), for: .decisions, since: cache.epoch)

        try await cache.wipe()

        let files = try FileManager.default.contentsOfDirectory(atPath: container.url.path(percentEncoded: false))
        #expect(files == [marker.url.lastPathComponent])
    }

    @Test("an answer that set out before a wipe is not kept")
    func supersededWrite() async throws {
        let cache = makeCache()
        let before = await cache.epoch

        try await cache.wipe()

        await #expect(throws: CacheError.superseded) {
            try await cache.store(try await decisionList(), for: .decisions, since: before)
        }
        #expect(try await cache.cached(.decisions) == nil)
        try await cache.store(try await decisionList(), for: .decisions, since: cache.epoch)
        #expect(try await cache.cached(.decisions) != nil)
    }

    // MARK: Two readers

    @Test("the widget's cache reads what the app stored")
    func secondReader() async throws {
        let app = makeCache()
        let widget = makeCache()
        let decisions = try await decisionList()

        try await app.store(decisions, for: .decisions, since: app.epoch)

        #expect(try await widget.cached(.decisions)?.value == decisions)
    }

    @Test("a write during a read is consistent")
    func writeDuringRead() async throws {
        let writerClock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 0))
        let app = Cache(container: container.url, now: { writerClock.withLock { $0 } })
        let widget = makeCache()
        var first = try await decisionList()
        first.summary.waiting = 0
        try await app.store(first, for: .decisions, since: app.epoch)
        let start = first

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                var decisions = start
                for count in 1...40 {
                    decisions.summary.waiting = count
                    writerClock.withLock { $0 = Date(timeIntervalSince1970: TimeInterval(count)) }
                    try await app.store(decisions, for: .decisions, since: app.epoch)
                }
            }
            group.addTask {
                for _ in 0..<40 {
                    // Each read has the count and the fetch time of one write.
                    let cached = try #require(try await widget.cached(.decisions))
                    #expect(TimeInterval(cached.value.summary.waiting) == cached.fetchedAt.timeIntervalSince1970)
                    await Task.yield()
                }
            }
            try await group.waitForAll()
        }

        #expect(try await widget.cached(.decisions)?.value.summary.waiting == 40)
    }

    // MARK: Versions and damage

    @Test("a corrupt store is reset")
    func corruptStore() async throws {
        let file = try storeFile(.afterFirstUnlock)
        try Data("not a database, nor ever was".utf8).write(to: file)
        let cache = makeCache()

        #expect(try await cache.cached(.decisions) == nil)
        try await cache.store(try await decisionList(), for: .decisions, since: cache.epoch)
        #expect(try await cache.cached(.decisions) != nil)
    }

    @Test("a store from another version of the schema is reset")
    func otherSchemaVersion() async throws {
        let file = try storeFile(.afterFirstUnlock)
        do {
            let schema = Schema(versionedSchema: OtherCacheSchema.self)
            let other = try ModelContainer(
                for: schema,
                configurations: ModelConfiguration(schema: schema, url: file, cloudKitDatabase: .none)
            )
            let context = ModelContext(other)
            context.insert(OtherCacheSchema.Entry(name: "left by another version", size: 3))
            try context.save()
        }
        let cache = makeCache()

        #expect(try await cache.cached(.decisions) == nil)
        try await cache.store(try await decisionList(), for: .decisions, since: cache.epoch)
        #expect(try await makeCache().cached(.decisions) != nil)
    }

    @Test("a response this version cannot read is nothing cached, and goes")
    func unreadablePayload() async throws {
        let cache = makeCache()
        let elsewhere = CacheKey<[String]>(kind: .decisions, itemID: "me")
        try await cache.store(["not", "a", "decision", "list"], for: elsewhere, since: cache.epoch)

        #expect(try await cache.cached(.decisions) == nil)
        #expect(try await cache.cached(elsewhere) == nil)
    }

    @Test("a store it cannot read is kept, not reset")
    func unreadableStore() async throws {
        let decisions = try await decisionList()
        try await makeCache().store(decisions, for: .decisions, since: Cache.Epoch.first)
        let file = try storeFile(.afterFirstUnlock)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path(percentEncoded: false))
        let locked = makeCache()

        await #expect(throws: CacheError.unavailable) { try await locked.cached(.decisions) }

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path(percentEncoded: false))
        #expect(try await locked.cached(.decisions)?.value == decisions)
    }

    // MARK: Where it lives

    @Test("keeps the decisions readable after the first unlock, the rest only while unlocked, out of backups")
    func protection() async throws {
        let recorded = OSAllocatedUnfairLock<[String: FileProtectionType]>(initialState: [:])
        let cache = Cache(container: container.url, now: { .now }) { protection, directory in
            recorded.withLock { $0[directory.lastPathComponent] = protection }
            try Cache.makeDirectory(protection: protection, at: directory)
        }

        try await cache.store(try await decisionList(), for: .decisions, since: cache.epoch)
        try await cache.store(try await reviewDetail(), for: .review(taskID: 1), since: cache.epoch)

        #expect(recorded.withLock { $0 } == [
            "AfterFirstUnlock": .completeUntilFirstUserAuthentication,
            "WhileUnlocked": .complete
        ])
        let folder = container.url.appending(path: "Cache", directoryHint: .isDirectory)
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test("lives in the app group container")
    func appGroup() async throws {
        let named = AppGroup(infoDictionary: [
            AppGroup.identifierKey: "group.example",
            AppGroup.keychainAccessGroupKey: "TEAM.example.shared"
        ])
        let group = try #require(named)
        let unentitled = Cache(group: group, resolve: { _ in nil })
        #expect(unentitled == nil)

        let url = container.url
        let entitled = Cache(group: group, resolve: { $0 == "group.example" ? url : nil })
        let cache = try #require(entitled)
        try await cache.store(try await decisionList(), for: .decisions, since: cache.epoch)

        let store = url.appending(path: "Cache/AfterFirstUnlock/Cache.store", directoryHint: .notDirectory)
        #expect(FileManager.default.fileExists(atPath: store.path(percentEncoded: false)))
    }

    // MARK: Helpers

    private func makeCache(scrub: @escaping @Sendable (URL) -> Bool = { StoreScrub.run($0) }) -> Cache {
        let clock = clock
        return Cache(container: container.url, now: { clock.withLock { $0 } }, scrub: scrub)
    }

    /// Text no fixture holds, put in a review file's path, for finding the
    /// file's bytes in the store's files. No slash, which JSON escapes.
    private static let marker = "W3030-scrub-marker-7f3c9a1e5d"

    private func markedFile(sourceLocation: SourceLocation = #_sourceLocation) async throws -> Components.Schemas.ReviewFileDiff {
        let encoded = try JSONEncoder().encode(try await reviewFile())
        let decoded = try JSONSerialization.jsonObject(with: encoded)
        var object = try #require(decoded as? [String: Any], sourceLocation: sourceLocation)
        object["path"] = Self.marker
        return try JSONDecoder().decode(
            Components.Schemas.ReviewFileDiff.self,
            from: try JSONSerialization.data(withJSONObject: object)
        )
    }

    /// Whether the WhileUnlocked store or its write-ahead log holds the marker.
    private func storeHoldsMarker() throws -> Bool {
        let store = try storeFile(.whileUnlocked)
        let log = store.deletingLastPathComponent().appending(path: "Cache.store-wal", directoryHint: .notDirectory)
        let marker = Data(Self.marker.utf8)
        return try [store, log].contains { file in
            guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return false }
            return try Data(contentsOf: file).range(of: marker) != nil
        }
    }

    @discardableResult
    private func advanceClock(by seconds: TimeInterval) -> Date {
        clock.withLock { now in
            now = now.addingTimeInterval(seconds)
            return now
        }
    }

    private func storeFile(_ store: CacheStore) throws -> URL {
        let directory = container.url.appending(path: "Cache/\(store.rawValue)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "Cache.store", directoryHint: .notDirectory)
    }

    private func decisionList() async throws -> Components.Schemas.DecisionList {
        try await api.listMyDecisions().ok.body.json.data
    }

    private func reviewDetail() async throws -> Components.Schemas.ReviewDetail {
        try await api.getMyReview(path: .init(taskId: 1)).ok.body.json.data
    }

    private func taskDetail() async throws -> Components.Schemas.MeTaskDetail {
        try await api.getMyTask(path: .init(id: 1)).ok.body.json.data
    }

    private func targetDetail() async throws -> Components.Schemas.MeTargetDetail {
        try await api.getMyTarget(path: .init(id: 3)).ok.body.json.data
    }

    private func goalDetail() async throws -> Components.Schemas.MeGoalDetail {
        try await api.getMyGoal(path: .init(id: 4790)).ok.body.json.data
    }

    private func reviewFile() async throws -> Components.Schemas.ReviewFileDiff {
        try await api.getMyReviewFile(path: .init(taskId: 1, index: 0)).ok.body.json.data
    }
}

extension Cache.Epoch {
    /// The epoch of a cache that has never been wiped.
    static var first: Self { Self(wipes: 0, moment: 0) }
}

/// A schema no version of the app has, standing for one from a newer or older build.
enum OtherCacheSchema: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(9, 0, 0) }

    static var models: [any PersistentModel.Type] { [Entry.self] }

    @Model
    final class Entry {
        var name: String
        var size: Int

        init(name: String, size: Int) {
            self.name = name
            self.size = size
        }
    }
}
