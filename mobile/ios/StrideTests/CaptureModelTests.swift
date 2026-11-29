import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// The New task sheet (design 6.11): the boards it offers, when Save can be
/// tapped, what a save sends, and what each answer says.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct CaptureModelTests {
    private nonisolated static let captureID = Operations.CaptureMyTask.id
    private static let english = Locale(identifier: "en")

    /// The capture bodies the client sent, in order.
    private final class Sent: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: [Data?]())

        func hear(_ operation: String, _ body: Data?) {
            guard operation == CaptureModelTests.captureID else { return }

            state.withLock { $0.append(body) }
        }

        var count: Int { state.withLock { $0.count } }

        func bodies() throws -> [[String: Any]] {
            try state.withLock { $0 }.map { body in
                let data = try #require(body)
                return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            }
        }
    }

    // MARK: Fixtures

    /// The boards across two workspaces, Personal and a read-only shared one,
    /// with the capture answered by `status` and `body` when given.
    private static func api(
        sent: Sent = Sent(),
        status: Int? = nil,
        body: Data? = nil,
        unreachable: Set<String> = [],
        isOffline: @escaping @Sendable () -> Bool = { false },
        boards: Data? = nil,
        hold: @escaping @Sendable (String) async -> Void = { _ in }
    ) throws -> FixtureAPI {
        FixtureAPI(
            replacing: try FixtureAPI.boardsAcrossWorkspaces,
            statuses: status.map { [captureID: $0] } ?? [:],
            unreachable: unreachable,
            isOffline: isOffline,
            onSend: { sent.hear($0, $1) },
            answering: { id in
                switch id {
                case captureID: body
                case Operations.ListMyBoards.id: boards
                default: nil
                }
            },
            hold: hold
        )
    }

    /// The fixture's board list with only its read-only board, Partner launch.
    private static func readOnlyBoards() throws -> Data {
        let list = try #require(try FixtureAPI.boardsAcrossWorkspaces[Operations.ListMyBoards.id])
        let object = try #require(try JSONSerialization.jsonObject(with: list) as? [String: Any])
        let boards = try #require(object["data"] as? [[String: Any]])
        return try json(["data": boards.filter { $0["access"] as? String == "read_only" }])
    }

    private static func inEnglish(_ text: LocalizedStringResource?) -> String? {
        text?.resolved(in: english)
    }

    private static func loaded(
        _ api: FixtureAPI,
        cache: Cache? = nil,
        lastBoard: LastCaptureBoard = LastCaptureBoard()
    ) async -> CaptureModel {
        let model = CaptureModel(api: api.client, cache: cache, lastBoard: lastBoard)
        await model.load()
        return model
    }

    private static func json(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    private static func offered(_ model: CaptureModel) -> [Int] {
        model.groups.flatMap(\.boards).map(\.id)
    }

    // MARK: The boards

    @Test("offers only the boards the person can change, grouped as the picker groups them")
    func offersChangeableBoards() async throws {
        let model = await Self.loaded(try Self.api())

        // Engineering (Mobile, Stride Development), Go to market (Sales),
        // Personal; the read-only Partner launch is left out.
        #expect(Self.offered(model) == [13, 12, 14, 20])
        #expect(Self.offered(model).contains(31) == false)
        #expect(model.selectedBoardID == 13)
        #expect(model.selectedBoardName == "Mobile")
        #expect(model.boardValue == .board("Mobile"))
        #expect(model.canPickBoard)
        #expect(model.hasNoBoards == false)
        #expect(model.loadProblem == nil)
    }

    @Test("a read-only board cannot be chosen")
    func readOnlyNotChosen() async throws {
        let model = await Self.loaded(try Self.api())
        model.choose(boardID: 31)

        #expect(model.selectedBoardID == 13)
    }

    @Test("with only read-only boards, says there is none to add to and Save stays off")
    func noBoards() async throws {
        let model = await Self.loaded(try Self.api(boards: try Self.readOnlyBoards()))
        model.title = "Fix the sync button"

        #expect(model.hasNoBoards)
        #expect(model.loadProblem == nil)
        #expect(model.boardValue == .none)
        #expect(model.canPickBoard == false)
        #expect(model.canSave == false)
    }

    @Test("a first load with no answer and no cache says the server could not be reached")
    func loadFailedNoCache() async throws {
        let reachable = OSAllocatedUnfairLock(initialState: false)
        let api = try Self.api(isOffline: { reachable.withLock { $0 } == false })
        let model = CaptureModel(api: api.client)
        #expect(model.boardValue == .loading)

        await model.load()

        #expect(model.hasNoBoards == false)
        #expect(model.loadProblem == .unreachable)
        #expect(Self.inEnglish(model.loadProblem?.text) == "Couldn't reach Stride. Check your connection and try again.")
        #expect(model.canReload)
        #expect(model.boardValue == .none)
        #expect(model.canPickBoard == false)

        // Reload asks again, and the boards replace the problem.
        reachable.withLock { $0 = true }
        await model.load()
        #expect(model.loadProblem == nil)
        #expect(model.canReload == false)
        #expect(model.boardValue == .board("Mobile"))
        #expect(model.canPickBoard)
    }

    @Test("offline with nothing saved, says so rather than that there is no board")
    func offlineNothingSaved() async throws {
        let connection = ConnectivitySwitch(online: false)
        let model = CaptureModel(api: try Self.api(isOffline: { true }).client, connectivity: connection.connectivity)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { !model.isOnline }
        await model.load()

        #expect(model.hasNoBoards == false)
        #expect(model.loadProblem == .nothingSaved)
        #expect(Self.inEnglish(model.loadProblem?.text) == "Offline · nothing is saved on this device yet")
        #expect(model.canReload == false)
        #expect(Self.inEnglish(model.saveHint) == "Saving needs a connection.")
    }

    @Test("offline, the cached boards show")
    func offlineCachedBoards() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url)
        let boards = BoardsModel(api: try Self.api().client, cache: cache)
        await boards.load()

        let offline = await Self.loaded(try Self.api(unreachable: [Operations.ListMyBoards.id]), cache: cache)

        #expect(Self.offered(offline) == [13, 12, 14, 20])
        withExtendedLifetime(container) {}
    }

    // MARK: Save

    @Test("saves to the board's Backlog")
    func savesToBacklog() async throws {
        let sent = Sent()
        let model = await Self.loaded(try Self.api(sent: sent))
        model.choose(boardID: 14)
        model.kind = .defect
        model.title = "Invite email shows the wrong organization name"
        model.about = "The invite for Northwind says Acme in the subject line."

        #expect(model.canSave)
        #expect(Self.inEnglish(model.dismissLabel) == "Cancel")
        #expect(await model.save())

        let body = try #require(try sent.bodies().first)
        #expect(body["board_id"] as? Int == 14)
        #expect(body["type"] as? String == "defect")
        #expect(body["title"] as? String == "Invite email shows the wrong organization name")
        #expect(body["description"] as? String == "The invite for Northwind says Acme in the subject line.")
        // The server sets created_via and the Backlog; nothing else is sent.
        #expect(Set(body.keys) == ["board_id", "type", "title", "description"])

        #expect(model.notice == .saved(board: "Sales"))
        #expect(model.title.isEmpty)
        #expect(model.about.isEmpty)
        #expect(model.hasSaved)
        #expect(Self.inEnglish(model.dismissLabel) == "Close")
        #expect(model.canSave == false)
    }

    @Test("the confirmation reads as design section 6.11 says")
    func confirmationCopy() {
        let text = CaptureNotice.saved(board: "Sales").text.resolved(in: Self.english)

        #expect(text == "Saved in Sales Backlog. Add acceptance criteria and key files on the web before you move it to Ready.")
        #expect(CaptureNotice.saved(board: "Sales").isProblem == false)
    }

    @Test("sends the text as typed, and no description when the sentence is blank")
    func sendsAsTyped() async throws {
        let sent = Sent()
        let model = await Self.loaded(try Self.api(sent: sent))
        model.title = "  Sync  button does nothing offline "
        model.about = " \n "

        #expect(await model.save())

        let body = try #require(try sent.bodies().first)
        #expect(body["title"] as? String == "  Sync  button does nothing offline ")
        #expect(body["type"] as? String == "work")
        #expect(body["description"] == nil)
    }

    @Test("Save is disabled without a title", arguments: ["", "   ", "\n\t"])
    func saveDisabledWithoutTitle(title: String) async throws {
        let sent = Sent()
        let model = await Self.loaded(try Self.api(sent: sent))
        model.title = title
        model.about = "Something about it"

        #expect(model.canSave == false)
        #expect(await model.save() == false)
        #expect(sent.count == 0)
    }

    @Test("a 422 shows the field error")
    func fieldError() async throws {
        let refusal = try Self.json(["errors": ["title": ["should be at most 255 character(s)"]]])
        let model = await Self.loaded(try Self.api(status: 422, body: refusal))
        let long = String(repeating: "a", count: 256)
        model.title = long

        #expect(await model.save() == false)

        #expect(model.titleError == "should be at most 255 character(s)")
        #expect(model.notice == nil)
        #expect(model.title == long)
        #expect(model.hasSaved == false)

        // Editing the title clears the error.
        model.title = String(repeating: "a", count: 255)
        #expect(model.titleError == nil)
    }

    @Test("a 255-character title is sent whole")
    func longestTitle() async throws {
        let sent = Sent()
        let model = await Self.loaded(try Self.api(sent: sent))
        let title = String(repeating: "é", count: 255)
        model.title = title

        #expect(await model.save())
        #expect(try sent.bodies().first?["title"] as? String == title)
    }

    @Test(
        "a refusal says why the task was not saved",
        arguments: [
            (403, #"{"error": "Forbidden", "message": "This needs write access to the board."}"#, CaptureNotice.forbidden),
            (403, #"{"error": "plan_required", "feature": "mobile_app", "message": "Upgrade."}"#, .planRequired),
            (404, #"{"error": "Not Found"}"#, .boardGone),
            (422, #"{"error": "no_backlog_column", "message": "No Backlog."}"#, .noBacklog),
            (422, #"{"error": "wip_limit_reached", "message": "Full."}"#, .backlogFull),
            (422, #"{"errors": {"board_id": ["can't be blank"]}}"#, .failed),
            (500, #"{"error": "boom"}"#, .failed),
        ]
    )
    func refusals(status: Int, body: String, notice: CaptureNotice) async throws {
        let model = await Self.loaded(try Self.api(status: status, body: Data(body.utf8)))
        model.title = "Fix the sync button"

        #expect(await model.save() == false)
        #expect(model.notice == notice)
        #expect(model.notice?.isProblem == true)
        #expect(model.title == "Fix the sync button")
        #expect(Self.inEnglish(model.dismissLabel) == "Cancel")
    }

    @Test("a board the person can no longer change leaves the picker", arguments: [403, 404])
    func refusedBoardLeaves(status: Int) async throws {
        let body = try Self.json(["error": status == 404 ? "Not Found" : "Forbidden", "message": "No."])
        let model = await Self.loaded(try Self.api(status: status, body: body))
        model.title = "Fix the sync button"

        #expect(await model.save() == false)
        #expect(Self.offered(model) == [12, 14, 20])
        #expect(model.selectedBoardID == 12)
    }

    @Test("a save that cannot reach the server fails")
    func unreachable() async throws {
        let model = await Self.loaded(try Self.api(unreachable: [Self.captureID]))
        model.title = "Fix the sync button"

        #expect(await model.save() == false)
        #expect(model.notice == .failed)
    }

    @Test("one save at a time")
    func oneSaveAtATime() async throws {
        let sent = Sent()
        let gate = RequestGate()
        let api = try Self.api(sent: sent, hold: { id in
            if id == Self.captureID { await gate.wait() }
        })
        let model = await Self.loaded(api)
        model.title = "Fix the sync button"

        let first = Task { await model.save() }
        await gate.untilHeld()
        #expect(model.isSaving)
        #expect(model.canSave == false)
        #expect(model.canPickBoard == false)
        #expect(await model.save() == false)

        gate.open()
        #expect(await first.value)
        #expect(sent.count == 1)
        #expect(model.isSaving == false)
        #expect(model.canPickBoard)
    }

    // MARK: Offline

    @Test("offline, Save is off until the connection comes back")
    func offlineDisablesSave() async throws {
        let connection = ConnectivitySwitch(online: false)
        let model = CaptureModel(api: try Self.api().client, connectivity: connection.connectivity)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { !model.isOnline }
        await model.load()
        model.title = "Fix the sync button"

        #expect(model.canSave == false)
        #expect(Self.inEnglish(model.saveHint) == "Saving needs a connection.")

        connection.set(online: true)
        await waitUntil { model.isOnline }
        #expect(model.canSave)
        #expect(model.saveHint == nil)
    }

    // MARK: The last board

    @Test("remembers the last board")
    func remembersLastBoard() async throws {
        let lastBoard = LastCaptureBoard()
        let first = await Self.loaded(try Self.api(), lastBoard: lastBoard)
        first.choose(boardID: 20)
        first.title = "Fix the sync button"
        #expect(await first.save())
        #expect(lastBoard.boardID == 20)

        let next = await Self.loaded(try Self.api(), lastBoard: lastBoard)
        #expect(next.selectedBoardID == 20)

        // A board chosen but not saved to is not remembered.
        next.choose(boardID: 14)
        let after = await Self.loaded(try Self.api(), lastBoard: lastBoard)
        #expect(after.selectedBoardID == 20)
    }

    @Test("a remembered board that can no longer be changed is passed over")
    func rememberedBoardGone() async throws {
        let lastBoard = LastCaptureBoard()
        lastBoard.remember(31, since: lastBoard.epoch)

        let model = await Self.loaded(try Self.api(), lastBoard: lastBoard)
        #expect(model.selectedBoardID == 13)
    }

    @Test("keeps the last board in the defaults given")
    func lastBoardInDefaults() throws {
        let suite = "CaptureModelTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let lastBoard = LastCaptureBoard(defaults: defaults)
        lastBoard.remember(14, since: lastBoard.epoch)
        #expect(LastCaptureBoard(defaults: defaults).boardID == 14)

        lastBoard.forget()
        #expect(LastCaptureBoard(defaults: defaults).boardID == nil)
    }

    @Test("a sign-out forgets the last board, and a save on its way is not remembered")
    func signOutForgets() async throws {
        let gate = RequestGate()
        let api = try Self.api(hold: { id in
            if id == Self.captureID { await gate.wait() }
        })
        let router = AppRouter(api: api.client)
        let model = router.captureModel()
        await model.load()
        model.choose(boardID: 14)
        model.title = "Fix the sync button"

        let saving = Task { await model.save() }
        await gate.untilHeld()
        router.follow(.signIn)
        gate.open()
        #expect(await saving.value)

        let next = router.captureModel()
        await next.load()
        #expect(next.selectedBoardID == 13)
    }
}
