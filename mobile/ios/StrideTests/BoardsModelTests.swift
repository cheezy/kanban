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
        let data = try BoardFixtures.listData { boards in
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
        let data = try BoardFixtures.listData { boards in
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
        // The list counts the Backlog as 2; the chosen column's page says 5.
        #expect(BoardColumn.allCases.map(header.count(of:)) == [5, 3, 0, 0, nil])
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
        let data = try BoardFixtures.columnData { page in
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
        let data = try BoardFixtures.columnData { page in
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
        let firstPage = try BoardFixtures.columnData { $0["next_page"] = 2 }
        let secondPage = try BoardFixtures.columnData { page in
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
        let firstPage = try BoardFixtures.columnData { $0["next_page"] = 2 }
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
        let firstPage = try BoardFixtures.columnData { $0["next_page"] = 2 }
        let secondPage = try BoardFixtures.columnData { page in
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
        let firstPage = try BoardFixtures.columnData { $0["next_page"] = 2 }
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

    // MARK: Goals over their tasks

    private typealias SectionID = BoardColumnSections.Section.ID

    /// A goal as a page sends it, with `done` of its 7 tasks done: G88 (4790)
    /// by default, or the goal `id` and `identifier` name.
    private static func goalJSON(_ id: Int = 4790, _ identifier: String = "G88", done: Int = 2) -> [String: Any] {
        ["id": id, "identifier": identifier, "title": "Ship the Stride app", "done": done, "total": 7]
    }

    /// A page of the fixture's cards with the first replaced by W2799, under
    /// the goal `goal`, and naming `goals`.
    private static func pageWithW2799(
        goal: Int?,
        goals: [[String: Any]],
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Data {
        try BoardFixtures.columnData(editing: { page in
            var tasks = try #require(page["tasks"] as? [[String: Any]], sourceLocation: sourceLocation)
            var first = try #require(tasks.first, sourceLocation: sourceLocation)
            first["id"] = 4999
            first["identifier"] = "W2799"
            first["parent_id"] = goal ?? NSNull()
            tasks[0] = first
            page["tasks"] = tasks
            page["goals"] = goals
            page["page"] = 2
            page["next_page"] = NSNull()
        }, sourceLocation: sourceLocation)
    }

    @Test("a goal heads its tasks at its first task's place, and the chips never count it")
    func goalHeadsItsTasks() async throws {
        let model = await Self.loaded(try Self.api())
        let header = try #require(model.header)

        #expect(model.grouped.sections.map(\.id) == [SectionID.task(4901), .goal(4790), .task(4904), .task(4905)])
        let group = try #require(model.grouped.sections.dropFirst().first)
        #expect(group.goal?.identifier == "G88")
        #expect(group.goal?.title == "Ship the Stride app")
        #expect(group.tasks.map(\.identifier) == ["W2714", "W2715"])
        // The five tasks, as the page's total says; the goal is not a card.
        #expect(model.cards.count == 5)
        #expect(header.count(of: .backlog) == 5)
        #expect(model.grouped.sections.map(\.tasks.count).reduce(0, +) == 5)
    }

    @Test("Show more puts a later page's task under its goal, with the later counts")
    func showMoreJoinsGoal() async throws {
        let firstPage = try BoardFixtures.columnData { $0["next_page"] = 2 }
        let secondPage = try Self.pageWithW2799(goal: 4790, goals: [Self.goalJSON(done: 3)])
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

        await model.loadMore()

        #expect(model.grouped.sections.map(\.id) == [SectionID.task(4901), .goal(4790), .task(4904), .task(4905)])
        let group = try #require(model.grouped.sections.dropFirst().first)
        #expect(group.tasks.map(\.identifier) == ["W2714", "W2715", "W2799"])
        #expect(group.goal?.done == 3)
    }

    @Test("a goal with tasks in two columns heads its tasks in each, with that column page's counts")
    func goalHeadsTasksInSecondColumn() async throws {
        // Backlog's page sends G88 with 2 done; Ready's page holds the same
        // cards and sends G88 with 5 done, as a later read would.
        let readyPage = try BoardFixtures.columnData { $0["goals"] = [Self.goalJSON(done: 5)] }
        let pages = OSAllocatedUnfairLock(initialState: 0)
        let api = try Self.api(answering: { id in
            guard id == Operations.GetMyBoardColumn.id else { return nil }
            let count = pages.withLock { count in
                count += 1
                return count
            }
            return count == 1 ? nil : readyPage
        })
        let model = await Self.loaded(api)
        let backlogGroup = try #require(model.grouped.sections.first { $0.id == .goal(4790) })
        try #require(backlogGroup.goal?.done == 2)

        await model.choose(.ready)

        #expect(model.column == .ready)
        #expect(model.grouped.sections.map(\.id) == [SectionID.task(4901), .goal(4790), .task(4904), .task(4905)])
        let group = try #require(model.grouped.sections.first { $0.id == .goal(4790) })
        #expect(group.tasks.map(\.identifier) == ["W2714", "W2715"])
        #expect(group.goal?.done == 5)
    }

    @Test("a goal archived between two loads leaves its tasks loose")
    func archivedGoalLeavesTasksLoose() async throws {
        let withoutGoals = try BoardFixtures.columnData { $0["goals"] = [[String: Any]]() }
        let pages = OSAllocatedUnfairLock(initialState: 0)
        let api = try Self.api(answering: { id in
            guard id == Operations.GetMyBoardColumn.id else { return nil }
            let count = pages.withLock { count in
                count += 1
                return count
            }
            return count == 1 ? nil : withoutGoals
        })
        let model = await Self.loaded(api)
        try #require(model.grouped.sections.contains { $0.goal != nil })

        await model.load()

        #expect(model.grouped.sections.map(\.id) == model.cards.map { SectionID.task($0.id) })
        #expect(model.cards.count == 5)
    }

    @Test("drops the old column's goals when the column changes mid-load")
    func columnChangeDropsGoals() async throws {
        let firstPage = try BoardFixtures.columnData { $0["next_page"] = 2 }
        // Ready names no goal, so its W2714 and W2715 stand alone, while the
        // held Show more's page names G88 and another goal, G90.
        let readyPage = try BoardFixtures.columnData { $0["goals"] = [[String: Any]]() }
        let latePage = try Self.pageWithW2799(goal: 4800, goals: [Self.goalJSON(), Self.goalJSON(4800, "G90")])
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
                return [2: readyPage, 3: latePage][count]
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
        try #require(model.grouped.sections.contains { $0.goal?.identifier == "G88" })

        let more = Task { await model.loadMore() }
        await gate.untilHeld()
        await model.choose(.ready)
        gate.open()
        await more.value

        #expect(model.column == .ready)
        #expect(model.cards.count == 5)
        #expect(model.grouped.sections.map(\.id) == model.cards.map { SectionID.task($0.id) })
        #expect(model.grouped.sections.map(\.id).contains(.goal(4800)) == false)
        #expect(answered.withLock { $0 } == 3)
    }

    // MARK: Counts that follow the cards

    /// A column page whose total is `total`, with the fixture's five cards.
    private static func page(total: Int) throws -> [String: Data] {
        [Operations.GetMyBoardColumn.id: try BoardFixtures.columnData { $0["total"] = total }]
    }

    @Test("a column's chip counts its page's total, never its cards")
    func chipCountsPageTotal() async throws {
        // Mobile's list counts Backlog as 2 and Ready as 3, and the page holds
        // five cards, so a total of 4 can only come from the page.
        let model = await Self.loaded(try Self.api(replacing: try Self.page(total: 4)))
        let header = try #require(model.header)

        #expect(model.cards.count == 5)
        #expect(BoardColumn.allCases.map(header.count(of:)) == [4, 3, 0, 0, nil])

        await model.choose(.ready)
        #expect(model.header?.count(of: .ready) == 4)
        #expect(model.header?.status(in: Self.english) == "0 agents idle · 4 tasks in Ready")
    }

    @Test("choosing a column or a board asks for the list again, and the other chips take its counts")
    func chooseRefreshesList() async throws {
        let lists = OSAllocatedUnfairLock(initialState: 0)
        let later = try BoardFixtures.listData { boards in
            boards = boards.map { board in
                guard board["id"] as? Int == 13 else { return board }
                var board = board
                board["counts"] = ["backlog": 6, "ready": 1, "doing": 2, "review": 1, "done": 8]
                return board
            }
        }
        let api = try Self.api(
            replacing: try Self.page(total: 4),
            answering: { id in
                guard id == Operations.ListMyBoards.id else { return nil }
                let count = lists.withLock { count in
                    count += 1
                    return count
                }
                return count > 1 ? later : nil
            }
        )
        let model = await Self.loaded(api)
        #expect(model.header?.count(of: .backlog) == 4)

        await model.choose(.review)

        #expect(lists.withLock { $0 } == 2)
        let header = try #require(model.header)
        #expect(BoardColumn.allCases.map(header.count(of:)) == [6, 1, 2, 4, nil])

        await model.open(boardID: 12)
        #expect(lists.withLock { $0 } == 3)
        #expect(model.header?.count(of: .backlog) == 4)
    }

    @Test("a list that set out before a column's answer never replaces the column's total")
    func olderListKeepsColumnTotal() async throws {
        let lists = OSAllocatedUnfairLock(initialState: 0)
        let gate = RequestGate()
        let api = try Self.api(
            replacing: try Self.page(total: 8),
            hold: { id in
                guard id == Operations.ListMyBoards.id else { return }
                let count = lists.withLock { count in
                    count += 1
                    return count
                }
                if count == 2 { await gate.wait() }
            }
        )
        let model = await Self.loaded(api)

        let choosing = Task { await model.choose(.ready) }
        await gate.untilHeld()
        // The column answers while the list it set out after is held.
        await waitUntil { model.cards.isEmpty == false }
        #expect(model.header?.count(of: .ready) == 8)
        gate.open()
        await choosing.value

        #expect(model.header?.count(of: .ready) == 8)
        #expect(model.header?.count(of: .doing) == 0)
    }

    @Test("a list asked beside a column asks for the column again only when it moved the selection")
    func listMovesSelection() async throws {
        let dropped = OSAllocatedUnfairLock(initialState: false)
        let without = try BoardFixtures.listData { boards in boards.removeAll { $0["id"] as? Int == 13 } }
        let heard = HeardRequests()
        let api = heard.fixtures(replacing: try Self.fixtures(), answering: { id in
            id == Operations.ListMyBoards.id && dropped.withLock { $0 } ? without : nil
        })
        let model = await Self.loaded(api)
        let columns = { heard.operations.filter { $0 == Operations.GetMyBoardColumn.id }.count }

        let before = columns()
        await model.choose(.ready)
        #expect(columns() == before + 1)

        // The list beside Review no longer holds the board, so the next
        // board's Backlog is asked for in its place.
        dropped.withLock { $0 = true }
        await model.choose(.review)
        #expect(columns() == before + 3)
        #expect(model.boardGone)
        #expect(model.selectedBoardID == 12)
        #expect(model.column == .backlog)
        #expect(model.columnState == .cards)
    }

    @Test("offline the chips show the saved list's counts beside the saved cards")
    func offlineSavedCounts() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let online = await Self.loaded(try Self.api(replacing: try Self.page(total: 9)), cache: cache)
        #expect(online.header?.count(of: .backlog) == 9)

        let unreachable = try Self.api(unreachable: [Operations.ListMyBoards.id, Operations.GetMyBoardColumn.id])
        let offline = BoardsModel(api: unreachable.client, cache: cache)
        await offline.load()

        #expect(offline.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
        #expect(offline.cards.count == 5)
        // The saved list counts the Backlog as 2 beside its five saved cards.
        let header = try #require(offline.header)
        #expect(BoardColumn.allCases.map(header.count(of:)) == [2, 3, 0, 0, nil])
        withExtendedLifetime(container) {}
    }

    @Test("a list that fails while the column answers keeps the earlier list's counts beside the column's total")
    func failedListBesideColumnTotal() async throws {
        let listFails = OSAllocatedUnfairLock(initialState: false)
        let list = try BoardFixtures.listData { boards in
            boards = boards.map { board in
                guard board["id"] as? Int == 13 else { return board }
                var board = board
                board["counts"] = ["backlog": 2, "ready": 3, "doing": 2, "review": 1, "done": 8]
                return board
            }
        }
        let readyPage = try BoardFixtures.columnData { $0["total"] = 7 }
        let base = try Self.fixtures()
            .merging([Operations.ListMyBoards.id: list]) { _, list in list }
            .merging(try Self.page(total: 4)) { _, page in page }
        // The asks made once the list fails: (lists, columns).
        let asks = OSAllocatedUnfairLock(initialState: (lists: 0, columns: 0))
        let api = FixtureAPI(
            replacing: base,
            answering: { id in
                guard id == Operations.GetMyBoardColumn.id, listFails.withLock({ $0 }) else { return nil }
                asks.withLock { $0.columns += 1 }
                return readyPage
            },
            status: { id in
                guard id == Operations.ListMyBoards.id, listFails.withLock({ $0 }) else { return nil }
                asks.withLock { $0.lists += 1 }
                return 500
            }
        )
        let model = await Self.loaded(api)
        #expect(model.header?.count(of: .backlog) == 4)

        listFails.withLock { $0 = true }
        await model.choose(.ready)

        // Ready takes its page's 7 (the list said 3), the Backlog keeps its
        // page's 4, and Doing and Review keep the earlier list's 2 and 1.
        #expect(asks.withLock { $0.lists } == 1)
        #expect(asks.withLock { $0.columns } == 1)
        #expect(model.listLoadFailed)
        #expect(model.columnLoadFailed == false)
        let header = try #require(model.header)
        #expect(BoardColumn.allCases.map(header.count(of:)) == [4, 7, 2, 1, nil])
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
        let renamedData = try BoardFixtures.listData { $0[1]["name"] = "Apps" }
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

    @Test("a list sent beside a column that answers 404 never puts the gone board back")
    func olderListKeepsBoardGone() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let gate = RequestGate()
        let holdList = OSAllocatedUnfairLock(initialState: false)
        let gone = OSAllocatedUnfairLock(initialState: false)
        let columnsAsked = OSAllocatedUnfairLock(initialState: 0)
        let list = Operations.ListMyBoards.id
        let column = Operations.GetMyBoardColumn.id
        // Once Mobile goes, every read of its columns answers 404.
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            onSend: { id, _ in if id == column { columnsAsked.withLock { $0 += 1 } } },
            answeringPath: { id, path in
                id == column && path.contains("/boards/13/") && gone.withLock({ $0 }) ? (404, Self.notFound) : nil
            },
            hold: { id in
                guard id == list, holdList.withLock({ held in defer { held = false }; return held }) else { return }
                await gate.wait()
            }
        )
        let model = await Self.loaded(api, cache: cache)
        #expect(model.selectedBoardID == 13)

        // The list beside Ready is held while Mobile's column answers 404;
        // the held list still holds Mobile when it lands.
        holdList.withLock { $0 = true }
        gone.withLock { $0 = true }
        let choosing = Task { await model.choose(.ready) }
        await gate.untilHeld()
        await waitUntil { model.boardGone && model.selectedBoardID == 12 && model.hasColumnAnswer }
        gate.open()
        await choosing.value

        // The first load, Mobile's 404, then Stride Development's column.
        #expect(columnsAsked.withLock { $0 } == 3)
        #expect(model.boardGone)
        #expect(model.selectedBoardID == 12)
        #expect(model.groups.flatMap(\.boards).map(\.id).contains(13) == false)
        #expect(try await cache.cached(.boards)?.value.map(\.id).contains(13) == false)
        withExtendedLifetime(container) {}
    }

    @Test("a board gone before any list shows leaves the saved list that fills in, which keeps the others")
    func goneBeforeSavedList() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let saved = await Self.loaded(try Self.api(), cache: cache)
        #expect(saved.hasAnswer)
        let savedIDs = try #require(try await cache.cached(.boards)?.value.map(\.id))
        #expect(savedIDs.contains(13))

        // A fresh start, offline for the list, which is held while Mobile's
        // column answers 404.
        let gate = RequestGate()
        let list = Operations.ListMyBoards.id
        let column = Operations.GetMyBoardColumn.id
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            unreachable: [list],
            answeringPath: { id, path in
                id == column && path.contains("/boards/13/") ? (404, Self.notFound) : nil
            },
            hold: { id in if id == list { await gate.wait() } }
        )
        let model = BoardsModel(api: api.client, cache: cache, now: { Self.fetched })
        let opening = Task { await model.open(boardID: 13) }
        await gate.untilHeld()
        await waitUntil { model.boardGone }
        gate.open()
        await opening.value

        #expect(model.boardGone)
        #expect(model.listLoadFailed)
        let shown = model.groups.flatMap(\.boards).map(\.id)
        #expect(shown.contains(13) == false)
        #expect(shown.contains(12))
        #expect(model.selectedBoardID == 12)
        #expect(model.columnState == .cards)
        #expect(try await cache.cached(.boards)?.value.map(\.id) == savedIDs.filter { $0 != 13 })
        withExtendedLifetime(container) {}
    }

    @Test("a later list that fails after a 404 shows the saved list without the board that went")
    func laterFailedListKeepsBoardGone() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        _ = await Self.loaded(try Self.api(), cache: cache)

        // A fresh start: the first list is held while Mobile's column answers
        // 404, and the next list, asked after the 404, fails.
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let failNext = OSAllocatedUnfairLock(initialState: false)
        let goneAsked = OSAllocatedUnfairLock(initialState: 0)
        let gate = RequestGate()
        let list = Operations.ListMyBoards.id
        let column = Operations.GetMyBoardColumn.id
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            status: { id in
                guard id == list else { return nil }
                return failNext.withLock { fail in
                    defer { fail = false }
                    return fail ? 500 : nil
                }
            },
            answeringPath: { id, path in
                guard id == column, path.contains("/boards/13/") else { return nil }
                goneAsked.withLock { $0 += 1 }
                return (404, Self.notFound)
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
        let model = BoardsModel(api: api.client, cache: cache, now: { Self.fetched })
        let opening = Task { await model.open(boardID: 13) }
        await gate.untilHeld()
        await waitUntil { model.boardGone }

        // The failed list set out after the 404, yet the saved list it shows
        // is older than the 404 and still holds Mobile.
        await model.load()
        #expect(model.listLoadFailed)
        #expect(model.groups.flatMap(\.boards).map(\.id).contains(13) == false)

        gate.open()
        await opening.value

        // The held list and the one that failed, and no other; and Mobile's
        // column once, never again from the saved list.
        #expect(sent.withLock { $0 } == 2)
        #expect(goneAsked.withLock { $0 } == 1)
        let shown = model.groups.flatMap(\.boards).map(\.id)
        #expect(shown.contains(13) == false)
        #expect(shown.contains(12))
        #expect(model.selectedBoardID == 12)
        #expect(model.columnState == .cards)
        #expect(try await cache.cached(.boards)?.value.map(\.id).contains(13) == false)
        withExtendedLifetime(container) {}
    }

    @Test("a 404 that finishes after a sign-out leaves the board the next person chose")
    func staleVanishLeavesNewSession() async throws {
        let container = try TemporaryContainer()
        let clock = HeldCacheClock(date: Self.fetched)
        let cache = Cache(container: container.url, now: clock.now)
        let listGate = RequestGate()
        let columnGate = RequestGate()
        let holding = OSAllocatedUnfairLock(initialState: false)
        let gone = OSAllocatedUnfairLock(initialState: false)
        let list = Operations.ListMyBoards.id
        let column = Operations.GetMyBoardColumn.id
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            answeringPath: { id, path in
                id == column && path.contains("/boards/13/") && gone.withLock({ $0 }) ? (404, Self.notFound) : nil
            },
            hold: { id in
                guard holding.withLock({ $0 }) else { return }
                if id == list { await listGate.wait() }
                if id == column { await columnGate.wait() }
            }
        )
        let model = await Self.loaded(api, cache: cache)
        #expect(model.selectedBoardID == 13)
        let saved = try #require(try await cache.cached(.boards))

        holding.withLock { $0 = true }
        gone.withLock { $0 = true }
        let choosing = Task { await model.choose(.ready) }
        await listGate.untilHeld()
        await columnGate.untilHeld()
        holding.withLock { $0 = false }

        // The cache's actor is held in a store, so the 404's forgets wait.
        clock.arm()
        let epoch = await cache.epoch
        let store = Task { _ = try? await cache.store(saved.value, for: .boards, since: epoch) }
        await waitUntil { clock.isHolding }
        columnGate.open()
        await waitUntil { model.boardGone }

        // A sign-out while they wait, then the next person chooses Mobile.
        model.forget()
        model.select(boardID: 13, column: .ready)
        clock.release()
        await store.value
        listGate.open()
        await choosing.value

        #expect(model.selectedBoardID == 13)
        #expect(model.column == .ready)
        #expect(model.boardGone == false)
        withExtendedLifetime(container) {}
    }

    @Test("a 404 that finishes after the person chose another board leaves their choice")
    func vanishLeavesLaterChoice() async throws {
        let container = try TemporaryContainer()
        let clock = HeldCacheClock(date: Self.fetched)
        let cache = Cache(container: container.url, now: clock.now)
        let listGate = RequestGate()
        let columnGate = RequestGate()
        let holding = OSAllocatedUnfairLock(initialState: false)
        let gone = OSAllocatedUnfairLock(initialState: false)
        let otherAsked = OSAllocatedUnfairLock(initialState: 0)
        let list = Operations.ListMyBoards.id
        let column = Operations.GetMyBoardColumn.id
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            answeringPath: { id, path in
                guard id == column else { return nil }
                if path.contains("/boards/12/") { otherAsked.withLock { $0 += 1 } }
                return path.contains("/boards/13/") && gone.withLock({ $0 }) ? (404, Self.notFound) : nil
            },
            hold: { id in
                guard holding.withLock({ $0 }) else { return }
                if id == list { await listGate.wait() }
                if id == column { await columnGate.wait() }
            }
        )
        let model = await Self.loaded(api, cache: cache)
        #expect(model.selectedBoardID == 13)
        let saved = try #require(try await cache.cached(.boards))

        holding.withLock { $0 = true }
        gone.withLock { $0 = true }
        let choosing = Task { await model.choose(.ready) }
        await listGate.untilHeld()
        await columnGate.untilHeld()
        holding.withLock { $0 = false }

        // The cache's actor is held in a store, so the 404's forgets wait.
        clock.arm()
        let epoch = await cache.epoch
        let store = Task { _ = try? await cache.store(saved.value, for: .boards, since: epoch) }
        await waitUntil { clock.isHolding }
        columnGate.open()
        await waitUntil { model.boardGone }

        // The person chooses another board's Review while they wait.
        #expect(model.select(boardID: 12, column: .review))
        clock.release()
        await store.value
        listGate.open()
        await choosing.value

        // The choice is the person's to load: the 404 asks for none of it.
        #expect(model.selectedBoardID == 12)
        #expect(model.column == .review)
        #expect(otherAsked.withLock { $0 } == 0)
        #expect(model.groups.flatMap(\.boards).map(\.id).contains(13) == false)
        withExtendedLifetime(container) {}
    }

    @Test("a 404 that lands after a wipe saves no list in the wiped cache")
    func vanishAfterWipeSavesNothing() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let listGate = RequestGate()
        let columnGate = RequestGate()
        let holding = OSAllocatedUnfairLock(initialState: false)
        let gone = OSAllocatedUnfairLock(initialState: false)
        let list = Operations.ListMyBoards.id
        let column = Operations.GetMyBoardColumn.id
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            answeringPath: { id, path in
                id == column && path.contains("/boards/13/") && gone.withLock({ $0 }) ? (404, Self.notFound) : nil
            },
            hold: { id in
                guard holding.withLock({ $0 }) else { return }
                if id == list { await listGate.wait() }
                if id == column { await columnGate.wait() }
            }
        )
        let model = await Self.loaded(api, cache: cache)
        #expect(model.selectedBoardID == 13)
        #expect(try await cache.cached(.boards) != nil)

        holding.withLock { $0 = true }
        gone.withLock { $0 = true }
        let choosing = Task { await model.choose(.ready) }
        await listGate.untilHeld()
        await columnGate.untilHeld()
        holding.withLock { $0 = false }

        // A sign-out wipes the cache while the 404 is on its way, so the
        // epoch read after the 404's forgets would be the wiped cache's.
        try await cache.wipe()
        columnGate.open()
        await waitUntil { model.boardGone }
        listGate.open()
        await choosing.value

        // The wipe came after the 404's request set out: the list stays out.
        #expect(try await cache.cached(.boards) == nil)
        withExtendedLifetime(container) {}
    }

    @Test("a list that lands while a 404 forgets the board's columns leaves one ask for the next board's column")
    func listLandsWhileVanishing() async throws {
        let container = try TemporaryContainer()
        let clock = HeldCacheClock(date: Self.fetched)
        let cache = Cache(container: container.url, now: clock.now)
        let listGate = RequestGate()
        let columnGate = RequestGate()
        let holding = OSAllocatedUnfairLock(initialState: false)
        let gone = OSAllocatedUnfairLock(initialState: false)
        let columnsAsked = OSAllocatedUnfairLock(initialState: 0)
        let list = Operations.ListMyBoards.id
        let column = Operations.GetMyBoardColumn.id
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            onSend: { id, _ in if id == column { columnsAsked.withLock { $0 += 1 } } },
            answeringPath: { id, path in
                id == column && path.contains("/boards/13/") && gone.withLock({ $0 }) ? (404, Self.notFound) : nil
            },
            hold: { id in
                guard holding.withLock({ $0 }) else { return }
                if id == list { await listGate.wait() }
                if id == column { await columnGate.wait() }
            }
        )
        let model = await Self.loaded(api, cache: cache)
        #expect(model.selectedBoardID == 13)
        let saved = try #require(try await cache.cached(.boards))

        // The list and Mobile's Ready column are both held on their way.
        holding.withLock { $0 = true }
        gone.withLock { $0 = true }
        let choosing = Task { await model.choose(.ready) }
        await listGate.untilHeld()
        await columnGate.untilHeld()
        holding.withLock { $0 = false }

        // The cache's actor is held in a store, so the 404's forgets wait.
        clock.arm()
        let epoch = await cache.epoch
        let store = Task { _ = try? await cache.store(saved.value, for: .boards, since: epoch) }
        await waitUntil { clock.isHolding }
        columnGate.open()
        await waitUntil { model.boardGone }

        // The list lands while they wait: it drops Mobile and shows the next.
        listGate.open()
        await waitUntil { model.groups.flatMap(\.boards).contains { $0.id == 13 } == false }
        clock.release()
        await store.value
        await choosing.value

        // The first load, Mobile's 404, then the next board's column once.
        #expect(columnsAsked.withLock { $0 } == 3)
        #expect(model.selectedBoardID == 12)
        #expect(model.columnState == .cards)
        withExtendedLifetime(container) {}
    }

    @Test("a board dropped from the list while shown says it went and shows the next")
    func droppedFromList() async throws {
        let dropped = OSAllocatedUnfairLock(initialState: false)
        let without = try BoardFixtures.listData { boards in boards.removeAll { $0["id"] as? Int == 13 } }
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

    @Test("two lists that drop the board shown ask for the next board's column once")
    func overlappingListsAskOnce() async throws {
        let dropped = OSAllocatedUnfairLock(initialState: false)
        let listsHeld = OSAllocatedUnfairLock(initialState: 0)
        let columnsAsked = OSAllocatedUnfairLock(initialState: 0)
        let first = RequestGate()
        let second = RequestGate()
        let list = Operations.ListMyBoards.id
        let column = Operations.GetMyBoardColumn.id
        let without = try BoardFixtures.listData { boards in boards.removeAll { $0["id"] as? Int == 13 } }
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            onSend: { id, _ in if id == column { columnsAsked.withLock { $0 += 1 } } },
            answering: { id in id == list && dropped.withLock { $0 } ? without : nil },
            hold: { id in
                guard id == list, dropped.withLock({ $0 }) else { return }
                let held = listsHeld.withLock { count in
                    count += 1
                    return count
                }
                if held == 1 { await first.wait() } else if held == 2 { await second.wait() }
            }
        )
        let model = await Self.loaded(api)
        #expect(model.selectedBoardID == 13)

        // Ready, then Review, each with a list that no longer holds Mobile.
        dropped.withLock { $0 = true }
        let ready = Task { await model.choose(.ready) }
        await first.untilHeld()
        let review = Task { await model.choose(.review) }
        await second.untilHeld()

        // The first list moves to the next board and asks for its column;
        // the second, which moved nothing, asks for none.
        first.open()
        await ready.value
        second.open()
        await review.value

        // The first load, Mobile's Ready and Review, then the next board once.
        #expect(columnsAsked.withLock { $0 } == 4)
        #expect(model.selectedBoardID == 12)
        #expect(model.column == .backlog)
        #expect(model.columnState == .cards)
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

    @Test("a sign-out forgets the column totals, so the saved list's counts show after it")
    func forgetDropsTotals() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let offline = OSAllocatedUnfairLock(initialState: false)
        let base = try Self.fixtures().merging(try Self.page(total: 9)) { _, page in page }
        let api = FixtureAPI(replacing: base, isOffline: { offline.withLock { $0 } })
        let model = await Self.loaded(api, cache: cache)
        #expect(model.header?.count(of: .backlog) == 9)

        model.forget()
        offline.withLock { $0 = true }
        await model.load()

        // The saved list counts the Backlog as 2; the old total was 9.
        #expect(model.listLoadFailed)
        let header = try #require(model.header)
        #expect(BoardColumn.allCases.map(header.count(of:)) == [2, 3, 0, 0, nil])
        withExtendedLifetime(container) {}
    }

    @Test("a sign-out forgets the boards that went, so the next saved list that holds one shows it")
    func forgetDropsGoneBoards() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let offline = OSAllocatedUnfairLock(initialState: false)
        let gone = OSAllocatedUnfairLock(initialState: false)
        let column = Operations.GetMyBoardColumn.id
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            isOffline: { offline.withLock { $0 } },
            answeringPath: { id, path in
                id == column && path.contains("/boards/13/") && gone.withLock({ $0 }) ? (404, Self.notFound) : nil
            }
        )
        let model = await Self.loaded(api, cache: cache)
        let saved = try #require(try await cache.cached(.boards))
        #expect(saved.value.map(\.id).contains(13))

        // The column alone, with no list beside it to forget Mobile first.
        gone.withLock { $0 = true }
        #expect(model.select(boardID: 13, column: .ready))
        await model.loadColumn()
        #expect(model.boardGone)

        // The next person's saved list holds Mobile, and their first list fails.
        model.forget()
        let epoch = await cache.epoch
        _ = try await cache.store(saved.value, for: .boards, fetchedAt: saved.fetchedAt, since: epoch)
        offline.withLock { $0 = true }
        await model.load()

        #expect(model.listLoadFailed)
        #expect(model.groups.flatMap(\.boards).map(\.id).contains(13))
        withExtendedLifetime(container) {}
    }

    @Test("a list that fails after a sign-out asks for no column for the next person")
    func failedListAfterSignOutAsksNoColumn() async throws {
        let holding = OSAllocatedUnfairLock(initialState: false)
        let columnsAsked = OSAllocatedUnfairLock(initialState: 0)
        let gate = RequestGate()
        let list = Operations.ListMyBoards.id
        let column = Operations.GetMyBoardColumn.id
        let api = FixtureAPI(
            replacing: try Self.fixtures(),
            status: { id in id == list && holding.withLock({ $0 }) ? 500 : nil },
            answeringPath: { id, _ in
                if id == column { columnsAsked.withLock { $0 += 1 } }
                return nil
            },
            hold: { id in
                if id == list, holding.withLock({ $0 }) { await gate.wait() }
            }
        )
        let model = await Self.loaded(api)
        let asked = columnsAsked.withLock { $0 }

        // A refresh's list is held, a sign-out comes, and the next person
        // chooses a board before the list fails.
        holding.withLock { $0 = true }
        let refreshing = Task { await model.load() }
        await gate.untilHeld()
        model.forget()
        #expect(model.select(boardID: 12, column: .review))
        gate.open()
        await refreshing.value

        #expect(columnsAsked.withLock { $0 } == asked)
        #expect(model.listLoadFailed == false)
    }
}
