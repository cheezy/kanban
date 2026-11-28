import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// What the Boards tab shows: the picker's groups, the chosen board's header
/// and column chips, its cards, what it shows offline, and a board that goes
/// while the person looks.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct BoardsModelTests {
    private nonisolated static let fetched = Date(timeIntervalSince1970: 1_795_000_000)
    /// The body of a 404, which the client decodes as the documented error.
    private nonisolated static let notFound = Data(#"{"error": "Not Found"}"#.utf8)
    private static let english = Locale(identifier: "en")
    private static let german = Locale(identifier: "de")

    // MARK: Fixtures

    private static func fixtures() throws -> [String: Data] {
        try FixtureAPI.boardsAcrossWorkspaces
    }

    /// The fixture's board list, changed by `edit`.
    private static func boardsData(_ edit: (inout [[String: Any]]) -> Void) throws -> Data {
        let list = try #require(try fixtures()[Operations.ListMyBoards.id])
        var body = try #require(try JSONSerialization.jsonObject(with: list) as? [String: Any])
        var boards = try #require(body["data"] as? [[String: Any]])
        edit(&boards)
        body["data"] = boards
        return try JSONSerialization.data(withJSONObject: body)
    }

    /// The fixture's column page, changed by `edit`.
    private static func columnData(_ edit: (inout [String: Any]) throws -> Void) throws -> Data {
        let page = try #require(try fixtures()[Operations.GetMyBoardColumn.id])
        var body = try #require(try JSONSerialization.jsonObject(with: page) as? [String: Any])
        var data = try #require(body["data"] as? [String: Any])
        try edit(&data)
        body["data"] = data
        return try JSONSerialization.data(withJSONObject: body)
    }

    private static func api(
        replacing replacements: [String: Data] = [:],
        statuses: [String: Int] = [:],
        unreachable: Set<String> = [],
        answering answer: @escaping @Sendable (String) -> Data? = { _ in nil },
        hold: @escaping @Sendable (String) async -> Void = { _ in }
    ) throws -> FixtureAPI {
        let base = try fixtures().merging(replacements) { _, replacement in replacement }
        return FixtureAPI(replacing: base, statuses: statuses, unreachable: unreachable, answering: answer, hold: hold)
    }

    private static func loaded(_ api: FixtureAPI, cache: Cache? = nil) async -> BoardsModel {
        let model = BoardsModel(api: api.client, cache: cache, now: { fetched })
        await model.load()
        return model
    }

    // MARK: The picker

    @Test("groups boards by workspace, then Personal, then shared")
    func groupsByWorkspace() async throws {
        let model = await Self.loaded(try Self.api())

        #expect(model.groups.map(\.kind) == [
            .workspace(id: 3, name: "Engineering"),
            .workspace(id: 4, name: "Go to market"),
            .personal,
            .shared,
        ])
        #expect(model.groups.map { $0.boards.map(\.name) } == [
            ["Mobile", "Stride Development"],
            ["Sales"],
            ["My board"],
            ["Partner launch"],
        ])
        #expect(model.groups.map { $0.heading(in: Self.english) } == [
            "Engineering", "Go to market", "Personal", "Shared with you",
        ])
        #expect(model.groups.map { $0.heading(in: Self.german) }.suffix(2) == ["Persönlich", "Mit Ihnen geteilt"])
        // The first board in the picker's order shows first.
        #expect(model.selectedBoardID == 13)
    }

    @Test("a board shared from another Organization is never named, and an unknown group joins it")
    func sharedNeverNamed() async throws {
        let data = try Self.boardsData { boards in
            // A workspace board the server sent with no workspace, and a
            // group the app does not know yet.
            boards.append(["id": 40, "name": "Agency", "access": "modify", "group": "workspace",
                           "counts": ["backlog": 0, "ready": 0, "doing": 0, "review": 0, "done": 0],
                           "idle_agents": 0])
            boards.append(["id": 41, "name": "Alpha", "access": "read_only", "group": "guild",
                           "workspace": ["id": 77, "name": "Other Org", "slug": "other"],
                           "counts": ["backlog": 0, "ready": 0, "doing": 0, "review": 0, "done": 0],
                           "idle_agents": 0])
            // A shared board that names the other Organization's workspace.
            boards.append(["id": 42, "name": "Beta", "access": "read_only", "group": "shared",
                           "workspace": ["id": 78, "name": "Partner Org", "slug": "partner"],
                           "counts": ["backlog": 0, "ready": 0, "doing": 0, "review": 0, "done": 0],
                           "idle_agents": 0])
        }
        let model = await Self.loaded(try Self.api(replacing: [Operations.ListMyBoards.id: data]))

        let shared = try #require(model.groups.last)
        #expect(shared.kind == .shared)
        #expect(shared.boards.map(\.name) == ["Agency", "Alpha", "Beta", "Partner launch"])
        let headings = model.groups.map { $0.heading(in: Self.english) }
        #expect(headings.contains("Other Org") == false)
        #expect(headings.contains("Partner Org") == false)
    }

    @Test("workspaces and boards of the same name keep a stable order")
    func sameNames() async throws {
        let counts = ["backlog": 0, "ready": 0, "doing": 0, "review": 0, "done": 0]
        let data = try Self.boardsData { boards in
            boards = [
                ["id": 9, "name": "Ops", "access": "owner", "group": "workspace",
                 "workspace": ["id": 6, "name": "Team", "slug": "team-b"], "counts": counts, "idle_agents": 0],
                ["id": 8, "name": "Ops", "access": "owner", "group": "workspace",
                 "workspace": ["id": 5, "name": "Team", "slug": "team-a"], "counts": counts, "idle_agents": 0],
                ["id": 7, "name": "Ops", "access": "owner", "group": "workspace",
                 "workspace": ["id": 5, "name": "Team", "slug": "team-a"], "counts": counts, "idle_agents": 0],
            ]
        }
        let model = await Self.loaded(try Self.api(replacing: [Operations.ListMyBoards.id: data]))

        #expect(model.groups.map(\.kind) == [.workspace(id: 5, name: "Team"), .workspace(id: 6, name: "Team")])
        #expect(model.groups.first?.boards.map(\.id) == [7, 8])
    }

    // MARK: The header and chips

    @Test("column chips show counts")
    func chipCounts() async throws {
        let model = await Self.loaded(try Self.api())
        let header = try #require(model.header)

        #expect(header.name == "Mobile")
        #expect(BoardColumn.allCases.map(header.count(of:)) == [2, 3, 0, 0, nil])
        #expect(BoardColumn.allCases.map { $0.label.resolved(in: Self.english) } == [
            "Backlog", "Ready", "Doing", "Review", "Done",
        ])

        await model.open(boardID: 12)
        #expect(try #require(model.header).count(of: .backlog) == 5)
    }

    @Test("the header says who is idle and whether Ready is empty, with the board's initials")
    func headerStatus() async throws {
        let model = await Self.loaded(try Self.api())
        #expect(model.header?.status(in: Self.english) == "0 agents idle · 3 tasks in Ready")
        #expect(model.header?.initials == "MO")

        await model.open(boardID: 12)
        #expect(model.header?.status(in: Self.english) == "1 agent idle · Ready is empty")
        #expect(model.header?.status(in: Self.german) == "1 Agent wartet · Bereit ist leer")
        #expect(model.header?.initials == "SD")

        await model.open(boardID: 14)
        #expect(model.header?.status(in: Self.english) == "2 agents idle · 1 task in Ready")
        #expect(model.header?.initials == "SA")
        #expect(model.header?.isReadOnly == false)

        await model.open(boardID: 31)
        #expect(model.header?.isReadOnly == true)
    }

    @Test("VoiceOver hears Read-only on a board the person can only read")
    func headerReading() async throws {
        let model = await Self.loaded(try Self.api())
        let status = try #require(model.header?.status(in: Self.english))
        #expect(model.header?.reading(in: Self.english) == status)

        await model.open(boardID: 31)
        // The locale's list format joins the two: a comma for a bare "en",
        // "and" for a region's English, "und" in German.
        let english = try #require(model.header?.reading(in: Self.english))
        let german = try #require(model.header?.reading(in: Self.german))
        #expect(english.hasPrefix("0 agents idle · Ready is empty") && english.hasSuffix("Read-only"))
        #expect(german.hasPrefix("0 Agenten warten · Bereit ist leer") && german.hasSuffix("Nur lesen"))
        #expect(english.count > "0 agents idle · Ready is emptyRead-only".count)
    }

    @Test("Done is read-only, and each chip asks for its own column")
    func doneReadOnly() async throws {
        #expect(BoardColumn.allCases.filter(\.isReadOnly) == [.done])

        let model = await Self.loaded(try Self.api())
        await model.choose(.done)

        #expect(model.column == .done)
        #expect(model.column.isReadOnly)
        #expect(model.columnState == .cards)

        // Choosing the column already shown asks nothing more.
        await model.choose(.done)
        #expect(model.column == .done)
    }

    // MARK: Cards

    @Test("a captured card reads 0 criteria, 0 files")
    func capturedCard() async throws {
        let model = await Self.loaded(try Self.api())
        let captured = try #require(model.cards.first { $0.identifier == "W2720" })

        #expect(captured.counts.map { $0.resolved(in: Self.english) } == [
            "0 criteria", "0 key files", "No security notes",
        ])
        #expect(captured.label == nil)
        #expect(captured.priority == .medium)
    }

    @Test("a card shows its priority, first label and counts")
    func cardFields() async throws {
        let model = await Self.loaded(try Self.api())
        let first = try #require(model.cards.first)

        #expect(model.cards.map(\.identifier) == ["D431", "W2714", "W2715", "W2716", "W2720"])
        #expect(first.title == "Invite link still works after the seat is removed")
        #expect(first.priority == .critical)
        #expect(first.label == BoardCardContent.Label(name: "security", color: .red))
        #expect(first.counts.map { $0.resolved(in: Self.english) } == [
            "3 criteria", "2 key files", "2 security notes",
        ])
        #expect(model.cards[2].counts.map { $0.resolved(in: Self.english) }.last == "1 security note")
        #expect(model.cards.map { $0.label?.color } == [.red, .orange, .purple, .blue, nil])
        #expect(model.target(for: first) == TaskTarget(taskID: 4901, boardID: 13))
    }

    @Test("an unknown priority shows no dot and an unknown label colour is grey")
    func unknownValues() async throws {
        let data = try Self.columnData { page in
            var tasks = try #require(page["tasks"] as? [[String: Any]])
            var first = try #require(tasks.first)
            first["priority"] = "urgent"
            first["label"] = ["id": 1, "name": "new", "color": "magenta"]
            tasks[0] = first
            page["tasks"] = tasks
        }
        let model = await Self.loaded(try Self.api(replacing: [Operations.GetMyBoardColumn.id: data]))

        #expect(model.cards.first?.priority == nil)
        #expect(model.cards.first?.label?.color == .gray)
    }

    @Test("every label colour has its own ink and soft token")
    func labelColours() {
        #expect(Set(LabelColor.allCases.map(\.ink)).count == LabelColor.allCases.count)
        #expect(Set(LabelColor.allCases.map(\.soft)).count == LabelColor.allCases.count)
        #expect(LabelColor(apiName: "teal") == .teal)
        #expect(LabelColor(apiName: "") == .gray)
    }

    @Test("a board with no Backlog tasks says the column is empty")
    func emptyColumn() async throws {
        let data = try Self.columnData { page in
            page["tasks"] = [[String: Any]]()
            page["total"] = 0
        }
        let model = await Self.loaded(try Self.api(replacing: [Operations.GetMyBoardColumn.id: data]))

        #expect(model.state == .board)
        #expect(model.columnState == .empty)
        #expect(model.cards.isEmpty)
        #expect(model.column.emptyMessage(in: Self.english).resolved(in: Self.english) == "Nothing in Backlog.")
        #expect(BoardColumn.review.emptyMessage(in: Self.german).resolved(in: Self.german) == "Nichts in Überprüfung.")
    }

    @Test("Show more adds the next page's cards once each")
    func showMore() async throws {
        let firstPage = try Self.columnData { $0["next_page"] = 2 }
        let secondPage = try Self.columnData { page in
            var tasks = try #require(page["tasks"] as? [[String: Any]])
            var first = try #require(tasks.first)
            first["id"] = 4999
            first["identifier"] = "W2799"
            tasks[0] = first
            page["tasks"] = tasks
            page["page"] = 2
            page["next_page"] = NSNull()
        }
        let pages = OSAllocatedUnfairLock(initialState: 0)
        let api = try Self.api(answering: { id in
            guard id == Operations.GetMyBoardColumn.id else { return nil }
            let count = pages.withLock { count in
                count += 1
                return count
            }
            return count == 1 ? firstPage : secondPage
        })
        let model = await Self.loaded(api)
        #expect(model.nextPage == 2)

        await model.loadMore()

        // The four cards the second page repeats are not added twice.
        #expect(model.cards.map(\.identifier) == ["D431", "W2714", "W2715", "W2716", "W2720", "W2799"])
        #expect(model.nextPage == nil)
        #expect(model.isLoadingMore == false)

        // With no next page, Show more asks nothing.
        await model.loadMore()
        #expect(pages.withLock { $0 } == 2)
    }

    @Test("a Show more that fails keeps the cards and can be asked again")
    func showMoreFails() async throws {
        let firstPage = try Self.columnData { $0["next_page"] = 2 }
        let pages = OSAllocatedUnfairLock(initialState: 0)
        let column = Operations.GetMyBoardColumn.id
        let api = FixtureAPI(
            replacing: try Self.fixtures().merging([column: firstPage]) { _, page in page },
            status: { id in
                guard id == column else { return nil }
                let count = pages.withLock { count in
                    count += 1
                    return count
                }
                return count == 1 ? nil : 500
            }
        )
        let model = await Self.loaded(api)

        await model.loadMore()

        #expect(model.cards.count == 5)
        #expect(model.nextPage == 2)
        #expect(model.isLoadingMore == false)
    }

    @Test("a Show more that lands after another chip was chosen adds nothing")
    func showMoreAfterColumnChange() async throws {
        let firstPage = try Self.columnData { $0["next_page"] = 2 }
        let secondPage = try Self.columnData { page in
            var tasks = try #require(page["tasks"] as? [[String: Any]])
            var first = try #require(tasks.first)
            first["id"] = 4999
            first["identifier"] = "W2799"
            tasks[0] = first
            page["tasks"] = tasks
            page["next_page"] = NSNull()
        }
        let sent = OSAllocatedUnfairLock(initialState: 0)
        // Answers go out in the order the requests are let through: the
        // first page, Ready's page, then the held Show more, last.
        let answered = OSAllocatedUnfairLock(initialState: 0)
        let gate = RequestGate()
        let api = try Self.api(
            replacing: [Operations.GetMyBoardColumn.id: firstPage],
            answering: { id in
                guard id == Operations.GetMyBoardColumn.id else { return nil }
                let count = answered.withLock { count in
                    count += 1
                    return count
                }
                return count == 3 ? secondPage : nil
            },
            hold: { id in
                guard id == Operations.GetMyBoardColumn.id else { return }
                let count = sent.withLock { count in
                    count += 1
                    return count
                }
                if count == 2 { await gate.wait() }
            }
        )
        let model = await Self.loaded(api)

        let more = Task { await model.loadMore() }
        await gate.untilHeld()
        await model.choose(.ready)
        gate.open()
        await more.value

        #expect(model.column == .ready)
        #expect(model.cards.map(\.identifier).contains("W2799") == false)
        #expect(model.cards.count == 5)
        #expect(model.isLoadingMore == false)
    }

    @Test("a Show more that lands after a sign-out adds nothing")
    func showMoreAfterForget() async throws {
        let firstPage = try Self.columnData { $0["next_page"] = 2 }
        let gate = RequestGate()
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let api = try Self.api(
            replacing: [Operations.GetMyBoardColumn.id: firstPage],
            hold: { id in
                guard id == Operations.GetMyBoardColumn.id else { return }
                let count = sent.withLock { count in
                    count += 1
                    return count
                }
                if count == 2 { await gate.wait() }
            }
        )
        let model = await Self.loaded(api)

        // No column is asked for between the two, so only the sign-out tells
        // the held page from a current one.
        let more = Task { await model.loadMore() }
        await gate.untilHeld()
        model.forget()
        gate.open()
        await more.value

        #expect(model.cards.isEmpty)
        #expect(model.state == .loading)
    }

    // MARK: States

    @Test("no boards shows the empty state")
    func noBoards() async throws {
        let data = Data(#"{"data": []}"#.utf8)
        let model = BoardsModel(api: try Self.api(replacing: [Operations.ListMyBoards.id: data]).client)
        #expect(model.state == .loading)

        await model.load()

        #expect(model.state == .empty)
        #expect(model.header == nil)
        #expect(model.groups.isEmpty)
        #expect(model.selectedBoardID == nil)
        #expect(model.cards.isEmpty)
    }

    @Test("with no client the tab shows the empty state")
    func noClient() async {
        let model = BoardsModel(api: nil)
        await model.load()
        await model.loadColumn()
        await model.loadMore()

        #expect(model.state == .empty)
    }

    @Test("offline reads cached columns")
    func offlineCached() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let online = await Self.loaded(try Self.api(), cache: cache)
        #expect(online.offlineBanner == nil)
        await online.choose(.ready)

        let unreachable = try Self.api(unreachable: [Operations.ListMyBoards.id, Operations.GetMyBoardColumn.id])
        let offline = BoardsModel(api: unreachable.client, cache: cache)
        await offline.load()

        #expect(offline.state == .board)
        #expect(offline.groups.count == 4)
        #expect(offline.columnState == .cards)
        #expect(offline.cards.count == 5)
        #expect(offline.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))

        await offline.choose(.ready)
        #expect(offline.columnState == .cards)

        // A column never opened online has nothing saved.
        await offline.choose(.doing)
        #expect(offline.columnState == .nothingSaved)
        withExtendedLifetime(container) {}
    }

    @Test("offline with nothing saved says so")
    func offlineNothing() async throws {
        let unreachable = try Self.api(unreachable: [Operations.ListMyBoards.id])
        let model = BoardsModel(api: unreachable.client)
        await model.load()

        #expect(model.state == .nothingSaved)
        #expect(model.offlineBanner == nil)
    }

    @Test("a failed refresh keeps the boards shown")
    func refreshFailureKeeps() async throws {
        let offline = OSAllocatedUnfairLock(initialState: false)
        let flaky = FixtureAPI(
            replacing: try Self.fixtures(),
            isOffline: { offline.withLock { $0 } }
        )
        let model = BoardsModel(api: flaky.client, now: { Self.fetched })
        await model.load()

        offline.withLock { $0 = true }
        await model.load()

        #expect(model.state == .board)
        #expect(model.cards.count == 5)
        // Offline, the column's request fails too; it keeps its cards.
        #expect(model.listLoadFailed)
        #expect(model.columnLoadFailed)
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
    }

    @Test("a column that answers again clears its own failure")
    func columnRecovers() async throws {
        let failing = OSAllocatedUnfairLock(initialState: false)
        let column = Operations.GetMyBoardColumn.id
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            status: { id in id == column && failing.withLock { $0 } ? 500 : nil }
        )
        let model = BoardsModel(api: api.client, now: { Self.fetched })
        await model.load()

        failing.withLock { $0 = true }
        await model.choose(.ready)
        #expect(model.columnLoadFailed)
        #expect(model.listLoadFailed == false)
        #expect(model.isOffline)

        failing.withLock { $0 = false }
        await model.choose(.doing)
        #expect(model.columnLoadFailed == false)
        #expect(model.isOffline == false)
        #expect(model.offlineBanner == nil)
    }

    @Test("an older list answer that lands after a newer failure neither replaces it nor clears it")
    func olderListAfterFailure() async throws {
        let sent = OSAllocatedUnfairLock(initialState: 0)
        // The second request fails; the first, held until then, answers.
        let failNext = OSAllocatedUnfairLock(initialState: false)
        let gate = RequestGate()
        let list = Operations.ListMyBoards.id
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            status: { id in
                guard id == list else { return nil }
                return failNext.withLock { fail in
                    defer { fail = false }
                    return fail ? 500 : nil
                }
            },
            hold: { id in
                guard id == list else { return }
                let count = sent.withLock { count in
                    count += 1
                    return count
                }
                if count == 1 { await gate.wait() } else { failNext.withLock { $0 = true } }
            }
        )
        let model = BoardsModel(api: api.client, now: { Self.fetched })

        let older = Task { await model.load() }
        await gate.untilHeld()
        await model.load()
        #expect(model.listLoadFailed)
        gate.open()
        await older.value

        #expect(model.listLoadFailed)
        #expect(model.groups.isEmpty)
        #expect(model.state == .nothingSaved)
    }

    @Test("coming back online asks again")
    func reconnectReloads() async throws {
        let connection = ConnectivitySwitch(online: true)
        let renamed = OSAllocatedUnfairLock(initialState: false)
        let renamedData = try Self.boardsData { $0[1]["name"] = "Apps" }
        let api = try Self.api(answering: { id in
            id == Operations.ListMyBoards.id && renamed.withLock { $0 } ? renamedData : nil
        })
        let model = BoardsModel(api: api.client, connectivity: connection.connectivity)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.isListening }
        await model.load()
        #expect(model.header?.name == "Mobile")

        connection.set(online: false)
        await waitUntil { !model.isOnline }
        #expect(model.isOffline)
        renamed.withLock { $0 = true }
        connection.set(online: true)

        await waitUntil { model.header?.name == "Apps" }
    }

    // MARK: A board that goes

    @Test("access removed while viewing: a 404 says the board went and forgets its columns")
    func columnGone() async throws {
        let container = try TemporaryContainer()
        let clock = OSAllocatedUnfairLock(initialState: Self.fetched)
        let cache = Cache(container: container.url, now: { clock.withLock { $0 } })
        let online = await Self.loaded(try Self.api(), cache: cache)
        #expect(online.selectedBoardID == 13)

        // The first column read answers 404; the next one, for the board
        // shown in its place, answers. The status is picked before the body,
        // so the body clears the flag.
        let gone = OSAllocatedUnfairLock(initialState: true)
        let column = Operations.GetMyBoardColumn.id
        let flipping = BoardsModel(
            api: FixtureAPI(
                replacing: try Self.fixtures(),
                answering: { id in
                    guard id == column else { return nil }
                    return gone.withLock { first in
                        defer { first = false }
                        return first ? Self.notFound : nil
                    }
                },
                status: { id in id == column && gone.withLock { $0 } ? 404 : nil }
            ).client,
            cache: cache,
            now: { Self.fetched }
        )
        // The saved list keeps the time the shown list was fetched, not the
        // time the board went.
        clock.withLock { $0 = Self.fetched.addingTimeInterval(3_600) }
        await flipping.load()

        #expect(flipping.boardGone)
        #expect(flipping.selectedBoardID == 12)
        #expect(flipping.groups.flatMap(\.boards).map(\.id).contains(13) == false)
        #expect(flipping.columnState == .cards)
        #expect(try await cache.cached(.boardColumn(boardID: 13, column: "Backlog")) == nil)
        #expect(try await cache.cached(.boards)?.value.map(\.id).contains(13) == false)
        #expect(try await cache.cached(.boards)?.fetchedAt == Self.fetched)

        flipping.dismissBoardGone()
        #expect(flipping.boardGone == false)
        withExtendedLifetime(container) {}
    }

    @Test("a board dropped from the list while shown says it went and shows the next")
    func droppedFromList() async throws {
        let dropped = OSAllocatedUnfairLock(initialState: false)
        let without = try Self.boardsData { boards in boards.removeAll { $0["id"] as? Int == 13 } }
        let api = try Self.api(answering: { id in
            id == Operations.ListMyBoards.id && dropped.withLock { $0 } ? without : nil
        })
        let model = await Self.loaded(api)
        await model.choose(.ready)
        #expect(model.selectedBoardID == 13)
        #expect(model.boardGone == false)

        dropped.withLock { $0 = true }
        await model.load()

        #expect(model.boardGone)
        #expect(model.selectedBoardID == 12)
        #expect(model.column == .backlog)
        #expect(model.columnState == .cards)

        // Choosing a board closes the notice.
        await model.open(boardID: 14)
        #expect(model.boardGone == false)
    }

    @Test("every board gone leaves the empty state")
    func allGone() async throws {
        let api = try Self.api(
            statuses: [Operations.GetMyBoardColumn.id: 404],
            answering: { id in id == Operations.GetMyBoardColumn.id ? Self.notFound : nil }
        )
        let model = await Self.loaded(api)

        #expect(model.boardGone)
        #expect(model.groups.isEmpty)
        #expect(model.state == .empty)
    }

    // MARK: Choosing and races

    @Test("a board chosen before the list comes shows once the list holds it")
    func chosenBeforeList() async throws {
        let model = BoardsModel(api: try Self.api().client)
        #expect(model.select(boardID: 14, column: .ready))

        await model.load()

        #expect(model.selectedBoardID == 14)
        #expect(model.column == .ready)
        #expect(model.header?.name == "Sales")
        #expect(model.boardGone == false)
        #expect(model.select(boardID: 14, column: .ready) == false)
    }

    @Test("an older column answer that lands last never replaces the newer one")
    func olderColumnLast() async throws {
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let gate = RequestGate()
        let api = try Self.api(hold: { id in
            guard id == Operations.GetMyBoardColumn.id else { return }
            let count = sent.withLock { count in
                count += 1
                return count
            }
            if count == 2 { await gate.wait() }
        })
        let model = await Self.loaded(api)

        let slow = Task { await model.choose(.ready) }
        await gate.untilHeld()
        await model.choose(.doing)
        #expect(model.column == .doing)
        gate.open()
        await slow.value

        #expect(model.column == .doing)
        #expect(model.columnState == .cards)
    }

    @Test("an older answer for the same column that lands last never replaces the newer one")
    func olderSameColumnLast() async throws {
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let answered = OSAllocatedUnfairLock(initialState: 0)
        let gate = RequestGate()
        let empty = try #require(FixtureAPI.emptyBoardColumn[Operations.GetMyBoardColumn.id])
        let api = try Self.api(
            // The load's answer comes first, the newer one second; the older
            // one, held, answers last with an empty column.
            answering: { id in
                guard id == Operations.GetMyBoardColumn.id else { return nil }
                let count = answered.withLock { count in
                    count += 1
                    return count
                }
                return count == 3 ? empty : nil
            },
            hold: { id in
                guard id == Operations.GetMyBoardColumn.id else { return }
                let count = sent.withLock { count in
                    count += 1
                    return count
                }
                if count == 2 { await gate.wait() }
            }
        )
        let model = await Self.loaded(api)

        let older = Task { await model.loadColumn() }
        await gate.untilHeld()
        await model.loadColumn()
        gate.open()
        await older.value

        #expect(model.columnState == .cards)
        #expect(model.cards.count == 5)
    }

    @Test("an answer that set out before a sign-out is dropped")
    func forgetDropsAnswer() async throws {
        let gate = RequestGate()
        let api = try Self.api(hold: { id in
            if id == Operations.ListMyBoards.id { await gate.wait() }
        })
        let model = BoardsModel(api: api.client)

        let loading = Task { await model.load() }
        await gate.untilHeld()
        model.forget()
        gate.open()
        await loading.value

        #expect(model.state == .loading)
        #expect(model.groups.isEmpty)
        #expect(model.selectedBoardID == nil)
    }

    @Test("a sign-out forgets everything shown")
    func forget() async throws {
        let model = await Self.loaded(try Self.api())
        await model.choose(.review)

        model.forget()

        #expect(model.state == .loading)
        #expect(model.groups.isEmpty)
        #expect(model.header == nil)
        #expect(model.column == .backlog)
        #expect(model.cards.isEmpty)
        #expect(model.nextPage == nil)
        #expect(model.boardGone == false)
    }
}
