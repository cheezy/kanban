import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// What the read-only task shows: its spec and comments, the empty lines of a
/// captured task, a task that is gone, an archived one, opening at the
/// comments, and what it shows offline.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TaskDetailModelTests {
    private nonisolated static let fetched = Date(timeIntervalSince1970: 1_795_000_000)
    private static let target = TaskTarget(taskID: 4812, boardID: 55)
    private nonisolated static let notFound = Data(#"{"error": "Not Found"}"#.utf8)

    private static func model(
        _ data: Data? = nil,
        statuses: [String: Int] = [:],
        target: TaskTarget = target
    ) -> TaskDetailModel {
        let replacements = data.map { [Operations.GetMyTask.id: $0] } ?? [:]
        return TaskDetailModel(target: target, api: FixtureAPI(replacing: replacements, statuses: statuses).client)
    }

    private static func loaded(
        _ data: Data? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> TaskDetailContent {
        let model = model(data)
        await model.load()
        try #require(model.state == .task, sourceLocation: sourceLocation)
        return try #require(model.content, sourceLocation: sourceLocation)
    }

    /// The `getMyTask` fixture's body with `edit` applied to its task, the
    /// `data` object.
    private static func taskData(editing edit: (inout [String: Any]) throws -> Void = { _ in }) throws -> Data {
        let fixture = try FixtureAPI.fixture(named: Operations.GetMyTask.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var task = try #require(root["data"] as? [String: Any])
        try edit(&task)
        root["data"] = task
        return try JSONSerialization.data(withJSONObject: root)
    }

    @Test("shows criteria, key files and security notes")
    func spec() async throws {
        let content = try await Self.loaded()

        #expect(content.taskID == 4812)
        #expect(content.boardID == 55)
        #expect(content.identifier == "W2701")
        #expect(content.title == "Add the member table")
        #expect(content.priority == .high)
        #expect(content.column == "Ready")
        #expect(content.description == "List the organization's members with their roles.")
        #expect(content.criteria == ["The table lists every member", "Each row shows the role"])
        #expect(content.keyFiles == [TaskKeyFile(path: "lib/kanban_web/live/org_live/members.ex", note: "New table")])
        #expect(content.securityNotes == ["Only organization admins see email addresses"])
        #expect(content.isArchived == false)
        #expect(content.hasMoreComments == false)
        let comment = try #require(content.comments.first)
        #expect(content.comments.count == 1)
        #expect(comment.author == "Sam Rivera")
        #expect(comment.content == "Released because the migration needs a decision: keep the old column?")
        #expect(comment.postedAt == Date(timeIntervalSince1970: 1_795_166_042))
    }

    @Test("a captured task with no criteria shows the empty line")
    func capturedTask() async throws {
        let data = try Self.taskData { task in
            task["created_via"] = "mobile"
            task["description"] = NSNull()
            task["acceptance_criteria"] = NSNull()
            task["key_files"] = []
            task["security_considerations"] = []
            task["comments"] = []
        }
        let content = try await Self.loaded(data)

        #expect(content.description == nil)
        #expect(content.criteria.isEmpty)
        #expect(content.keyFiles.isEmpty)
        #expect(content.securityNotes.isEmpty)
        #expect(content.comments.isEmpty)
        #expect(Self.english(.taskNoCriteria) == "No acceptance criteria yet")
        #expect(Self.english(.taskNoKeyFiles) == "No key files yet")
        #expect(Self.english(.taskNoComments) == "No comments yet")
    }

    @Test("blank lines and blank notes count as nothing")
    func blankLines() async throws {
        let data = try Self.taskData { task in
            task["description"] = "  \n "
            task["acceptance_criteria"] = "First\n\n   \r\nSecond  \n"
            task["security_considerations"] = ["", "  Keep tokens out of logs "]
            task["key_files"] = [
                ["file_path": "b.ex", "note": " ", "position": 1],
                ["file_path": "a.ex", "note": "Starts here", "position": 0],
                ["file_path": "c.ex", "note": NSNull(), "position": NSNull()],
            ]
        }
        let content = try await Self.loaded(data)

        #expect(content.description == nil)
        #expect(content.criteria == ["First", "Second"])
        #expect(content.securityNotes == ["Keep tokens out of logs"])
        #expect(content.keyFiles.map(\.path) == ["a.ex", "b.ex", "c.ex"])
        #expect(content.keyFiles.map(\.note) == ["Starts here", nil, nil])
    }

    @Test("a long description is kept whole, its lines included")
    func longDescription() async throws {
        let paragraph = String(repeating: "The member table lists every member of the organization. ", count: 80)
        let description = "\(paragraph)\n\n\(paragraph)"
        let content = try await Self.loaded(try Self.taskData { $0["description"] = description })

        #expect(content.description == description.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test("an agent's comment names the agent, and older comments are on the web")
    func agentComment() async throws {
        let data = try Self.taskData { task in
            task["has_more_comments"] = true
            task["comments"] = [[
                "id": 9121, "task_id": 4812, "content": "**Done** <b>here</b>",
                "author_name": "Unknown", "author_agent_name": "Claude",
                "mentioned_user_ids": [], "edited_at": NSNull(),
                "inserted_at": "2026-11-21T10:00:00Z", "updated_at": "2026-11-21T10:00:00Z",
            ]]
        }
        let content = try await Self.loaded(data)
        let comment = try #require(content.comments.first)

        #expect(comment.author == "Claude")
        // Kept as the server sent it, to be shown as plain text.
        #expect(comment.content == "**Done** <b>here</b>")
        #expect(content.hasMoreComments)
        #expect(Self.english(.taskOlderComments) == "Older comments are on the web")
    }

    @Test("a comment's time reads as the locale writes it, in the person's time zone")
    func commentTime() async throws {
        let comment = try #require(try await Self.loaded().comments.first)
        let utc = try #require(TimeZone(identifier: "UTC"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))

        // Posted at 09:14 UTC, 18:14 in Tokyo.
        let english = comment.postedText(in: Locale(identifier: "en_US"), timeZone: utc)
        let german = comment.postedText(in: Locale(identifier: "de_DE"), timeZone: utc)
        #expect(english.contains("Nov 20, 2026"))
        #expect(english.contains("9:14"))
        #expect(german.contains("20. Nov. 2026"))
        #expect(german.contains("9:14"))
        #expect(german != english)
        #expect(comment.postedText(in: Locale(identifier: "de_DE"), timeZone: tokyo).contains("18:14"))
    }

    @Test("a key file reads as its name in its folder")
    func keyFileReading() {
        let english = Locale(identifier: "en")
        let file = TaskKeyFile(path: "lib/kanban_web/live/org_live/members.ex", note: nil)

        #expect(file.placeReading(in: english) == "members.ex in lib/kanban_web/live/org_live")
        #expect(TaskKeyFile(path: "mix.exs", note: nil).placeReading(in: english) == "mix.exs")
    }

    @Test("a priority the app does not know shows no dot")
    func unknownPriority() async throws {
        // The contract always sends a priority, but may add values.
        let content = try await Self.loaded(try Self.taskData { $0["priority"] = "someday" })

        #expect(content.priority == nil)
        #expect(content.identifier == "W2701")
    }

    @Test("404 shows the task is gone and offers the web")
    func gone() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let online = TaskDetailModel(target: Self.target, api: FixtureAPI().client, cache: cache)
        await online.load()
        #expect(try await cache.cached(.task(taskID: 4812)) != nil)

        let api = FixtureAPI(replacing: [Operations.GetMyTask.id: Self.notFound], statuses: [Operations.GetMyTask.id: 404])
        let model = TaskDetailModel(target: Self.target, api: api.client, cache: cache)
        await model.load()

        #expect(model.state == .gone)
        #expect(model.content == nil)
        #expect(model.offlineBanner == nil)
        let url = try #require(model.webTaskURL)
        #expect(StrideWeb.isStridePage(url))
        #expect(url.path() == "/boards/55/tasks/4812/edit")
        #expect(url.query() == "web=1")
        // The cached copy goes, so it never reopens offline.
        #expect(try await cache.cached(.task(taskID: 4812)) == nil)
        #expect(Self.english(.taskGone) == "This task is no longer on your boards.")
        withExtendedLifetime(container) {}
    }

    @Test("an archived task says it was archived")
    func archived() async throws {
        let content = try await Self.loaded(try Self.taskData { $0["archived_at"] = "2026-11-22T08:00:00Z" })

        #expect(content.isArchived)
        #expect(content.title == "Add the member table")
        #expect(Self.english(.taskArchived) == "This task was archived.")
    }

    @Test("a task archived while open says so on the next load")
    func archivedWhileOpen() async throws {
        let archived = OSAllocatedUnfairLock(initialState: false)
        let archivedData = try Self.taskData { $0["archived_at"] = "2026-11-22T08:00:00Z" }
        let api = FixtureAPI(answering: { id in
            id == Operations.GetMyTask.id && archived.withLock { $0 } ? archivedData : nil
        })
        let model = TaskDetailModel(target: Self.target, api: api.client)
        await model.load()
        #expect(model.content?.isArchived == false)

        archived.withLock { $0 = true }
        await model.load()

        #expect(model.state == .task)
        #expect(model.content?.isArchived == true)
    }

    @Test("a task deleted while open turns into the gone state")
    func deletedWhileOpen() async throws {
        let deleted = OSAllocatedUnfairLock(initialState: false)
        let api = FixtureAPI(
            answering: { id in id == Operations.GetMyTask.id && deleted.withLock { $0 } ? Self.notFound : nil },
            status: { id in id == Operations.GetMyTask.id && deleted.withLock { $0 } ? 404 : nil }
        )
        let model = TaskDetailModel(target: TaskTarget(taskID: 4812, boardID: 55, opensAtComments: true), api: api.client)
        await model.load()
        #expect(model.state == .task)

        deleted.withLock { $0 = true }
        await model.load()

        #expect(model.state == .gone)
        #expect(model.content == nil)
        #expect(model.scrollTarget == nil)
    }

    @Test("opens scrolled to comments")
    func opensAtComments() async throws {
        let model = Self.model(target: TaskTarget(taskID: 4812, boardID: 55, opensAtComments: true))
        #expect(model.scrollTarget == .comments)

        await model.load()
        #expect(model.state == .task)
        #expect(model.scrollTarget == .comments)

        model.didScroll()
        #expect(model.scrollTarget == nil)
        // A refresh does not scroll again.
        await model.load()
        #expect(model.scrollTarget == nil)
    }

    @Test("a task opened from a board stays at the top")
    func opensAtTop() async {
        let model = Self.model()
        #expect(model.scrollTarget == nil)

        await model.load()
        #expect(model.state == .task)
        #expect(model.pendingScroll == nil)
    }

    @Test("the screen scrolls only once a task shows, and only once")
    func pendingScroll() async {
        let model = Self.model(target: TaskTarget(taskID: 4812, boardID: 55, opensAtComments: true))
        // Nothing to scroll in while it loads.
        #expect(model.state == .loading)
        #expect(model.pendingScroll == nil)

        await model.load()
        #expect(model.pendingScroll == .comments)
        model.didScroll()
        #expect(model.pendingScroll == nil)

        let gone = Self.model(
            Self.notFound,
            statuses: [Operations.GetMyTask.id: 404],
            target: TaskTarget(taskID: 4812, boardID: 55, opensAtComments: true)
        )
        await gone.load()
        #expect(gone.state == .gone)
        #expect(gone.pendingScroll == nil)
    }

    @Test("the task's web page opens from the screen")
    func canOpenOnWeb() async throws {
        let model = Self.model()
        // Before the answer, the route's board gives the page.
        #expect(model.canOpenOnWeb)
        #expect(model.webTaskURL?.path() == "/boards/55/tasks/4812/edit")

        // The server's board wins once the task shows.
        let moved = Self.model(try Self.taskData { $0["board_id"] = 77 })
        await moved.load()
        #expect(moved.canOpenOnWeb)
        #expect(moved.webTaskURL?.path() == "/boards/77/tasks/4812/edit")
    }

    @Test("with no client there is nothing to ask, so it keeps loading")
    func noClient() async {
        let model = TaskDetailModel(target: Self.target, api: nil)
        await model.load()

        #expect(model.state == .loading)
        #expect(model.content == nil)
        #expect(model.lastLoadFailed == false)
    }

    @Test("a failure after the task went keeps it gone, even with a copy saved")
    func failureAfterGone() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let answer = OSAllocatedUnfairLock(initialState: 404)
        let api = FixtureAPI(
            isOffline: { answer.withLock { $0 } == 0 },
            answering: { id in id == Operations.GetMyTask.id && answer.withLock { $0 } == 404 ? Self.notFound : nil },
            status: { id in id == Operations.GetMyTask.id && answer.withLock { $0 } == 404 ? 404 : nil }
        )
        let model = TaskDetailModel(target: Self.target, api: api.client, cache: cache)
        await model.load()
        #expect(model.state == .gone)

        // Another screen saves the task again; then this one's request fails.
        await TaskDetailModel(target: Self.target, api: FixtureAPI().client, cache: cache).load()
        #expect(try await cache.cached(.task(taskID: 4812)) != nil)
        answer.withLock { $0 = 0 }
        await model.load()

        #expect(model.state == .gone)
        #expect(model.content == nil)
        withExtendedLifetime(container) {}
    }

    @Test("offline reads the cached task, and with nothing saved says so")
    func offline() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let online = TaskDetailModel(target: Self.target, api: FixtureAPI().client, cache: cache, now: { Self.fetched })
        await online.load()
        #expect(online.offlineBanner == nil)

        let unreachable = FixtureAPI(unreachable: [Operations.GetMyTask.id]).client
        let offline = TaskDetailModel(target: Self.target, api: unreachable, cache: cache)
        await offline.load()
        #expect(offline.state == .task)
        #expect(offline.content?.identifier == "W2701")
        #expect(offline.content?.comments.count == 1)
        #expect(offline.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))

        let other = TaskDetailModel(target: TaskTarget(taskID: 9999, boardID: 55), api: unreachable, cache: cache)
        await other.load()
        #expect(other.state == .nothingSaved)
        withExtendedLifetime(container) {}
    }

    @Test("a refresh error keeps the task shown")
    func refreshErrorKeeps() async {
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let model = TaskDetailModel(
            target: Self.target,
            api: FixtureAPI(isOffline: { isOffline.withLock { $0 } }).client,
            now: { Self.fetched }
        )
        await model.load()

        isOffline.withLock { $0 = true }
        await model.load()

        #expect(model.content?.identifier == "W2701")
        #expect(model.lastLoadFailed)
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
    }

    @Test("coming back online asks again, so a change made offline shows")
    func reconnectReloads() async throws {
        let connection = ConnectivitySwitch(online: true)
        let archived = OSAllocatedUnfairLock(initialState: false)
        let archivedData = try Self.taskData { $0["archived_at"] = "2026-11-22T08:00:00Z" }
        let api = FixtureAPI(answering: { id in
            id == Operations.GetMyTask.id && archived.withLock { $0 } ? archivedData : nil
        })
        let model = TaskDetailModel(target: Self.target, api: api.client, connectivity: connection.connectivity)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.isListening }
        await model.load()
        #expect(model.content?.isArchived == false)

        connection.set(online: false)
        await waitUntil { !model.isOnline }
        archived.withLock { $0 = true }
        connection.set(online: true)

        await waitUntil { model.content?.isArchived == true }
        #expect(model.isOnline)
    }

    @Test("an older answer that lands last never replaces the newer task")
    func olderAnswerLast() async throws {
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let archived = OSAllocatedUnfairLock(initialState: false)
        let gate = RequestGate()
        let archivedData = try Self.taskData { $0["archived_at"] = "2026-11-22T08:00:00Z" }
        let api = FixtureAPI(
            answering: { id in id == Operations.GetMyTask.id && archived.withLock { $0 } ? archivedData : nil },
            onRequest: { id, _, _ in if id == Operations.GetMyTask.id { sent.withLock { $0 += 1 } } },
            hold: { id in
                if id == Operations.GetMyTask.id, sent.withLock({ $0 }) == 1 { await gate.wait() }
            }
        )
        let model = TaskDetailModel(target: Self.target, api: api.client)

        // The first load is held; the second answers that the task was
        // archived; then the first lands with the task as it was.
        let first = Task { await model.load() }
        await gate.untilHeld()
        archived.withLock { $0 = true }
        await model.load()
        #expect(model.content?.isArchived == true)
        archived.withLock { $0 = false }
        gate.open()
        await first.value

        #expect(model.content?.isArchived == true)
        #expect(sent.withLock { $0 } == 2)
    }

    @Test("the router opens a task with its own model")
    func routerModel() {
        let router = AppRouter(api: FixtureAPI().client)
        let target = TaskTarget(taskID: 4818, boardID: 7, opensAtComments: true)
        let model = router.taskModel(for: target)

        #expect(model.target == target)
        #expect(model.state == .loading)
        #expect(model.scrollTarget == .comments)
    }

    private static func english(_ resource: LocalizedStringResource) -> String {
        resource.resolved(in: Locale(identifier: "en"))
    }
}
