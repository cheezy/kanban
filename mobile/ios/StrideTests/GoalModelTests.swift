import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// What the Goal screen shows: the header with the target row's counts, the
/// tasks in the web's column order, the archived line, where each task
/// opens, the 404 when the goal goes, and what it shows offline.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct GoalModelTests {
    private nonisolated static let fetched = Date(timeIntervalSince1970: 1_795_000_000)
    private nonisolated static let notFound = Data(#"{"error": "Not Found"}"#.utf8)
    private static let english = Locale(identifier: "en")

    private static func model(_ data: Data? = nil, cache: Cache? = nil) throws -> GoalModel {
        let body = try data ?? everyColumn()
        return GoalModel(
            goalID: 4790,
            api: FixtureAPI(replacing: [Operations.GetMyGoal.id: body]).client,
            cache: cache,
            now: { Self.fetched }
        )
    }

    private static func loaded(
        _ data: Data? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> GoalDetailContent {
        let model = try model(data)
        await model.load()
        try #require(model.state == .goal, sourceLocation: sourceLocation)
        return try #require(model.content, sourceLocation: sourceLocation)
    }

    /// The goal with a task in every column.
    private static func everyColumn() throws -> Data {
        try #require(try FixtureAPI.goalWithEveryColumn[Operations.GetMyGoal.id])
    }

    /// The goal with a task in every column, with `edit` applied to its
    /// `data` object, which holds `goal`, `agents`, `archived_done` and
    /// `groups`.
    private static func goalData(editing edit: (inout [String: Any]) throws -> Void) throws -> Data {
        var root = try #require(try JSONSerialization.jsonObject(with: everyColumn()) as? [String: Any])
        var data = try #require(root["data"] as? [String: Any])
        try edit(&data)
        root["data"] = data
        return try JSONSerialization.data(withJSONObject: root)
    }

    private static func group(
        _ content: GoalDetailContent,
        _ column: BoardColumn,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> GoalTaskGroup {
        try #require(content.groups.first { $0.column == column }, sourceLocation: sourceLocation)
    }

    private static func row(
        _ content: GoalDetailContent,
        _ identifier: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> GoalTaskRow {
        let rows = content.groups.flatMap(\.rows)
        return try #require(rows.first { $0.identifier == identifier }, sourceLocation: sourceLocation)
    }

    /// The tasks of the group whose status is `status`.
    private static func tasks(_ status: String, in data: [String: Any]) throws -> [[String: Any]] {
        let groups = try #require(data["groups"] as? [[String: Any]])
        let group = try #require(groups.first { $0["status"] as? String == status })
        return try #require(group["tasks"] as? [[String: Any]])
    }

    // MARK: The groups

    @Test("groups tasks in the web's order")
    func groupsInWebOrder() async throws {
        // The server's groups arrive backwards; the screen still reads
        // Backlog, Ready, Doing, Review, Done.
        let data = try Self.goalData { data in
            // An Array: a bare reversed() is a ReversedCollection, which
            // JSONSerialization cannot write.
            data["groups"] = try Array(#require(data["groups"] as? [[String: Any]]).reversed())
        }
        let content = try await Self.loaded(data)

        #expect(content.groups.map(\.column) == [.backlog, .ready, .doing, .review, .done])
        #expect(content.groups.map { $0.rows.map(\.identifier) } == [["W2763"], ["W2764"], ["W2762"], ["W2765", "D640"], ["W2761"]])
        #expect(content.groups.map { $0.count(in: Self.english) } == ["1", "1", "1", "2", "1"])
        #expect(content.groups.map(\.identifier) == ["goal-group-backlog", "goal-group-ready", "goal-group-doing", "goal-group-review", "goal-group-done"])
    }

    @Test("a column the server leaves out shows empty, and an unknown status is dropped")
    func missingAndUnknownColumns() async throws {
        let data = try Self.goalData { data in
            let groups = try #require(data["groups"] as? [[String: Any]])
            let unknown: [String: Any] = ["status": "icebox", "tasks": try Self.tasks("backlog", in: data)]
            data["groups"] = groups.filter { $0["status"] as? String != "ready" } + [unknown]
        }
        let content = try await Self.loaded(data)

        #expect(content.groups.map(\.column) == BoardColumn.allCases)
        #expect(try Self.group(content, .ready).showsEmpty)
        #expect(try Self.group(content, .backlog).rows.map(\.identifier) == ["W2763"])
        // Six rows less Ready's one; the unknown column's copy of Backlog is dropped.
        #expect(content.groups.flatMap(\.rows).count == 5)
    }

    @Test(
        "each group's dot takes its column's status colour",
        arguments: [
            (BoardColumn.backlog, StatusTone.backlog),
            (.ready, .ready),
            (.doing, .doing),
            (.review, .review),
            (.done, .done),
        ]
    )
    func groupTone(column: BoardColumn, tone: StatusTone) {
        #expect(GoalTaskGroup(column: column, rows: []).tone == tone)
    }

    @Test("a goal with no tasks shows five empty groups and no archived line")
    func noTasks() async throws {
        let data = try #require(try FixtureAPI.goalWithNoTasks[Operations.GetMyGoal.id])
        let content = try await Self.loaded(data)

        #expect(content.groups.map(\.column) == BoardColumn.allCases)
        #expect(content.groups.allSatisfy { $0.showsEmpty })
        #expect(content.groups.allSatisfy { $0.archivedLine == nil })
        #expect(content.header.card.progress == ProgressCounts(total: 0, done: 0))
        #expect(content.agentNames(in: Self.english) == nil)
        #expect(content.avatars.isEmpty)
        #expect(BoardColumn.ready.emptyMessage(in: Self.english).resolved(in: Self.english) == "Nothing in Ready.")
    }

    @Test("shows 2 archived when done tasks are archived")
    func archivedLine() async throws {
        let content = try await Self.loaded()
        let done = try Self.group(content, .done)

        #expect(done.archivedCount == 2)
        #expect(done.archivedLine?.resolved(in: Self.english) == "2 archived")
        #expect(content.groups.filter { $0.column != .done }.allSatisfy { $0.archivedLine == nil })

        let none = try await Self.loaded(try Self.goalData { $0["archived_done"] = 0 })
        #expect(try Self.group(none, .done).archivedLine == nil)
    }

    // MARK: The header

    @Test("the header's counts match the goal's row on its target, archived work included")
    func headerMatchesTargetRow() async throws {
        let content = try await Self.loaded()
        let target = try await FixtureAPI().client.getMyTarget(path: .init(id: 3)).ok.body.json.data
        let onTarget = try #require(target.goals.first { $0.identifier == "G88" })

        // The fixture's 4 done count its 2 archived done tasks, which the
        // groups leave out, as the target's row does.
        #expect(content.header == TargetGoalRow(onTarget))
        #expect(content.header.card.progress == ProgressCounts(total: 9, done: 4, review: 1, doing: 2, blocked: 0))
        #expect(content.header.fraction(in: Self.english) == "4/9")
        #expect(content.groups.flatMap(\.rows).count < content.header.card.progress.total)
        #expect(content.identifier == "G88")
        #expect(content.identifierLine == "G88 · Mobile")
        #expect(content.header.card.title == "Ship the Stride app")
    }

    @Test("a goal on a target says so, and one with no target says nothing")
    func partOf() async throws {
        let content = try await Self.loaded()
        #expect(content.partOf?.resolved(in: Self.english) == "Part of 1.0 launch")

        let noTarget = try await Self.loaded(try Self.goalData { data in
            var goal = try #require(data["goal"] as? [String: Any])
            goal["target"] = NSNull()
            data["goal"] = goal
        })
        #expect(noTarget.partOf == nil)
    }

    @Test("the agents read as a list in each locale, with at most three avatars")
    func agents() async throws {
        let two = try await Self.loaded()
        #expect(two.agentNames(in: Locale(identifier: "en_US")) == "Claude and Codex")
        #expect(two.agentNames(in: Locale(identifier: "de")) == "Claude und Codex")
        #expect(two.avatars.map(\.name) == ["Claude", "Codex"])

        let four = try await Self.loaded(try Self.goalData { $0["agents"] = ["Claude", "Codex", "", "Cursor", "Aider"] })
        #expect(four.avatars.map(\.name) == ["Claude", "Codex", "Cursor"])
        let names = try #require(four.agentNames(in: Locale(identifier: "ja")))
        #expect(names.contains("、"))
        #expect(names.contains(", ") == false)
        #expect(["Claude", "Codex", "Cursor", "Aider"].allSatisfy { names.contains($0) })
    }

    // MARK: The rows

    @Test("a reviewable Review task opens the review")
    func reviewableOpensReview() async throws {
        let content = try await Self.loaded()

        #expect(try Self.row(content, "W2765").route == .review(4804))
    }

    @Test("needs_review false opens the read-only task")
    func needsReviewFalseOpensTask() async throws {
        // Marked reviewable too, so needs_review alone decides the route.
        let data = try Self.goalData { data in
            var groups = try #require(data["groups"] as? [[String: Any]])
            let index = try #require(groups.firstIndex { $0["status"] as? String == "review" })
            var tasks = try Self.tasks("review", in: data)
            let d640 = try #require(tasks.firstIndex { $0["identifier"] as? String == "D640" })
            #expect(tasks[d640]["needs_review"] as? Bool == false)
            tasks[d640]["reviewable"] = true
            groups[index]["tasks"] = tasks
            data["groups"] = groups
        }
        let content = try await Self.loaded(data)

        #expect(try Self.row(content, "D640").route == .task(TaskTarget(taskID: 4805, boardID: 12)))
    }

    @Test("a Review task the person cannot review opens the read-only task")
    func notReviewableOpensTask() async throws {
        let data = try Self.goalData { data in
            var groups = try #require(data["groups"] as? [[String: Any]])
            let index = try #require(groups.firstIndex { $0["status"] as? String == "review" })
            var tasks = try Self.tasks("review", in: data)
            tasks[0]["reviewable"] = false
            groups[index]["tasks"] = tasks
            data["groups"] = groups
        }
        let content = try await Self.loaded(data)

        #expect(try Self.row(content, "W2765").route == .task(TaskTarget(taskID: 4804, boardID: 12)))
    }

    @Test("a task outside Review opens the read-only task, even one marked reviewable")
    func outsideReviewOpensTask() async throws {
        let data = try Self.goalData { data in
            var groups = try #require(data["groups"] as? [[String: Any]])
            let index = try #require(groups.firstIndex { $0["status"] as? String == "done" })
            var tasks = try Self.tasks("done", in: data)
            tasks[0]["reviewable"] = true
            groups[index]["tasks"] = tasks
            data["groups"] = groups
        }
        let content = try await Self.loaded(data)

        #expect(try Self.row(content, "W2761").route == .task(TaskTarget(taskID: 4806, boardID: 12)))
        #expect(try Self.row(content, "W2763").route == .task(TaskTarget(taskID: 4802, boardID: 12)))
    }

    @Test("a row shows the agent on it, and none when there is none")
    func rowAgent() async throws {
        let data = try Self.goalData { data in
            var groups = try #require(data["groups"] as? [[String: Any]])
            let index = try #require(groups.firstIndex { $0["status"] as? String == "ready" })
            var tasks = try Self.tasks("ready", in: data)
            tasks[0]["agent"] = ""
            groups[index]["tasks"] = tasks
            data["groups"] = groups
        }
        let content = try await Self.loaded(data)

        #expect(try Self.row(content, "W2762").agent == AgentAvatarContent(name: "Claude"))
        #expect(try Self.row(content, "W2763").agent == nil)
        #expect(try Self.row(content, "W2764").agent == nil)
        #expect(try Self.row(content, "W2765").title == "Route a review from the goal")
    }

    @Test("the time in its column reads short on screen and in words to VoiceOver")
    func timeInColumn() async throws {
        let content = try await Self.loaded()
        let row = try Self.row(content, "W2762")
        let twoHoursOn = row.since.addingTimeInterval(2 * 3600 + 120)

        #expect(row.column == .doing)
        #expect(row.age(at: twoHoursOn, in: Self.english) == "2h")
        #expect(row.ageReading(at: twoHoursOn, in: Self.english) == "In Doing for 2 hours")
        #expect(row.ageReading(at: twoHoursOn, in: Locale(identifier: "de")) == "Spalte In Arbeit, seit 2 Stunden")
        // A clock behind the server's never reads a negative time.
        #expect(row.age(at: row.since.addingTimeInterval(-60), in: Self.english) == "0m")
    }

    @Test("the bar's title is the identifier once the goal shows, and Goal before")
    func title() async throws {
        let model = try Self.model()
        #expect(model.title(in: Self.english) == "Goal")

        await model.load()
        #expect(model.title(in: Self.english) == "G88")
    }

    // MARK: The 404

    @Test("a 404 shows the goal gone and forgets the cached copy")
    func goneForgets() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        try await Self.model(cache: cache).load()
        #expect(try await cache.cached(.goal(id: 4790)) != nil)

        let api = FixtureAPI(replacing: [Operations.GetMyGoal.id: Self.notFound], statuses: [Operations.GetMyGoal.id: 404])
        let model = GoalModel(goalID: 4790, api: api.client, cache: cache)
        await model.load()

        #expect(model.state == .gone)
        #expect(model.content == nil)
        #expect(model.offlineBanner == nil)
        #expect(model.title(in: Self.english) == "Goal")
        #expect(try await cache.cached(.goal(id: 4790)) == nil)
        withExtendedLifetime(container) {}
    }

    @Test("a goal archived while open turns gone and forgets the copy")
    func pullTheRug() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let archived = OSAllocatedUnfairLock(initialState: false)
        let api = FixtureAPI(
            answering: { id in id == Operations.GetMyGoal.id && archived.withLock { $0 } ? Self.notFound : nil },
            status: { id in id == Operations.GetMyGoal.id && archived.withLock { $0 } ? 404 : nil }
        )
        let model = GoalModel(goalID: 4790, api: api.client, cache: cache)
        await model.load()
        #expect(model.state == .goal)
        #expect(try await cache.cached(.goal(id: 4790)) != nil)

        archived.withLock { $0 = true }
        await model.load()

        #expect(model.state == .gone)
        #expect(model.content == nil)
        #expect(try await cache.cached(.goal(id: 4790)) == nil)
        withExtendedLifetime(container) {}
    }

    @Test("a failure after a 404 never shows a copy saved since")
    func failureAfterGone() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let answer = OSAllocatedUnfairLock(initialState: 404)
        let api = FixtureAPI(
            isOffline: { answer.withLock { $0 } == 0 },
            answering: { id in id == Operations.GetMyGoal.id && answer.withLock { $0 } == 404 ? Self.notFound : nil },
            status: { id in id == Operations.GetMyGoal.id && answer.withLock { $0 } == 404 ? 404 : nil }
        )
        let model = GoalModel(goalID: 4790, api: api.client, cache: cache)
        await model.load()
        #expect(model.state == .gone)

        // Another screen saves the goal again; then this one's request fails.
        try await Self.model(cache: cache).load()
        #expect(try await cache.cached(.goal(id: 4790)) != nil)
        answer.withLock { $0 = 0 }
        await model.load()

        #expect(model.state == .gone)
        #expect(model.content == nil)
        withExtendedLifetime(container) {}
    }

    @Test("an answer the app cannot read is a failure, not a 404")
    func unreadableAnswer() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        try await Self.model(cache: cache).load()
        let model = try Self.model(Data(#"{"data": {"goal": 4790}}"#.utf8), cache: cache)
        await model.load()

        #expect(model.state == .goal)
        #expect(model.isGone == false)
        #expect(model.lastLoadFailed)
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
        #expect(try await cache.cached(.goal(id: 4790)) != nil)
        withExtendedLifetime(container) {}
    }

    // MARK: Offline and races

    @Test("offline reads the cached goal, and with nothing saved says so")
    func offline() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let online = try Self.model(cache: cache)
        await online.load()
        #expect(online.offlineBanner == nil)

        let unreachable = FixtureAPI(unreachable: [Operations.GetMyGoal.id]).client
        let offline = GoalModel(goalID: 4790, api: unreachable, cache: cache)
        await offline.load()
        #expect(offline.state == .goal)
        #expect(offline.content?.identifier == "G88")
        #expect(offline.content?.groups.flatMap(\.rows).count == 6)
        #expect(offline.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))

        let other = GoalModel(goalID: 99, api: unreachable, cache: cache)
        await other.load()
        #expect(other.state == .nothingSaved)
        withExtendedLifetime(container) {}
    }

    @Test("a refresh error keeps the goal shown")
    func refreshErrorKeeps() async throws {
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let model = GoalModel(
            goalID: 4790,
            api: FixtureAPI(isOffline: { isOffline.withLock { $0 } }).client,
            now: { Self.fetched }
        )
        await model.load()

        isOffline.withLock { $0 = true }
        await model.load()

        #expect(model.content?.identifier == "G88")
        #expect(model.lastLoadFailed)
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
    }

    @Test("coming back online asks again, so a change made offline shows")
    func reconnectReloads() async throws {
        let connection = ConnectivitySwitch(online: true)
        let changed = OSAllocatedUnfairLock(initialState: false)
        let emptied = try #require(try FixtureAPI.goalWithNoTasks[Operations.GetMyGoal.id])
        let api = FixtureAPI(answering: { id in
            id == Operations.GetMyGoal.id && changed.withLock { $0 } ? emptied : nil
        })
        let model = GoalModel(goalID: 4790, api: api.client, connectivity: connection.connectivity)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.isListening }
        await model.load()
        #expect(model.content?.groups.flatMap(\.rows).count == 1)

        connection.set(online: false)
        await waitUntil { !model.isOnline }
        changed.withLock { $0 = true }
        connection.set(online: true)

        await waitUntil { model.content?.groups.flatMap(\.rows).isEmpty == true }
        #expect(model.isOnline)
    }

    @Test("an older answer that lands last never replaces the newer goal")
    func olderAnswerLast() async throws {
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let emptied = OSAllocatedUnfairLock(initialState: false)
        let gate = RequestGate()
        let noTasks = try #require(try FixtureAPI.goalWithNoTasks[Operations.GetMyGoal.id])
        let api = FixtureAPI(
            answering: { id in id == Operations.GetMyGoal.id && emptied.withLock { $0 } ? noTasks : nil },
            onRequest: { id, _, _ in if id == Operations.GetMyGoal.id { sent.withLock { $0 += 1 } } },
            hold: { id in
                if id == Operations.GetMyGoal.id, sent.withLock({ $0 }) == 1 { await gate.wait() }
            }
        )
        let model = GoalModel(goalID: 4790, api: api.client)

        // The first load is held; the second answers that every task left
        // the goal; then the first lands with the goal as it was.
        let first = Task { await model.load() }
        await gate.untilHeld()
        emptied.withLock { $0 = true }
        await model.load()
        #expect(model.content?.groups.allSatisfy { $0.showsEmpty } == true)
        emptied.withLock { $0 = false }
        gate.open()
        await first.value

        #expect(model.content?.groups.allSatisfy { $0.showsEmpty } == true)
        #expect(sent.withLock { $0 } == 2)
    }

    @Test("a load cancelled on its way, as when a push hides the screen, is not read as offline")
    func cancelledLoad() async {
        let gate = RequestGate()
        let api = FixtureAPI(
            isOffline: { true },
            hold: { id in if id == Operations.GetMyGoal.id { await gate.wait() } }
        )
        let model = GoalModel(goalID: 4790, api: api.client)

        // The held request ends when its task is cancelled, and then fails
        // as a dropped connection would.
        let load = Task { await model.load() }
        await gate.untilHeld()
        load.cancel()
        await load.value

        #expect(model.lastLoadFailed == false)
        #expect(model.state == .loading)
    }

    @Test("with no client there is nothing to ask, so it keeps loading")
    func noClient() async {
        let model = GoalModel(goalID: 4790, api: nil)
        await model.load()

        #expect(model.state == .loading)
        #expect(model.lastLoadFailed == false)
    }

    @Test("the router opens a goal with its own model, and a gone goal's Show Goals opens Goals")
    func routerModel() {
        let router = AppRouter(api: FixtureAPI().client)
        let model = router.goalModel(for: 7)
        #expect(model.goalID == 7)
        #expect(model.state == .loading)

        router.push(.goal(7), on: .agents)
        router.showGoals()
        #expect(router.selectedTab == .agents)
        #expect(router.paths[.agents].isEmpty)
        #expect(router.agents.side == .goals)
    }
}
