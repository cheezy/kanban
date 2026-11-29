import Foundation
import Observation
import StrideKit

/// The New task sheet (design 6.11): a board the person can change, Work or
/// Defect, a title and one sentence about it. Save creates the task at the
/// end of the board's Backlog, through `POST /api/me/tasks`, which stores it
/// with `created_via: "mobile"`. Only boards with `owner` or `modify` access
/// are offered; the server checks the access too. The text goes as typed,
/// with nothing added. Offline, the cached boards show and Save waits. One
/// save runs at a time, and the sheet opens on the board last saved to.
@MainActor
@Observable
final class CaptureModel {
    typealias Boards = [Components.Schemas.MeBoard]

    /// The boards offered, grouped as the Boards picker groups them.
    private(set) var groups: [BoardGroup] = []
    private(set) var selectedBoardID: Int?
    var kind: CaptureKind = .work
    var title = "" {
        didSet { titleError = nil }
    }
    /// One sentence about it, sent as the description.
    var about = ""
    /// The server's reason the title was refused, in the device's language.
    private(set) var titleError: String?
    private(set) var isSaving = false
    /// The confirmation after a save, or why the last save failed.
    private(set) var notice: CaptureNotice?
    /// A task was saved since the sheet opened, so Cancel reads Close.
    private(set) var hasSaved = false
    /// The boards are known, from the server or the cache.
    private(set) var hasAnswer = false
    /// The last load had no answer from the server or the cache.
    private(set) var loadFailed = false
    private(set) var isOnline = true

    @ObservationIgnored private var boards: Boards = []
    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let cache: Cache?
    @ObservationIgnored private let connectivity: Connectivity
    @ObservationIgnored private let lastBoard: LastCaptureBoard
    /// Number each list request, so an older answer never replaces a newer one.
    @ObservationIgnored private var requests = 0

    init(
        api: (any StrideAPI)?,
        cache: Cache? = nil,
        connectivity: Connectivity = .system,
        lastBoard: LastCaptureBoard = LastCaptureBoard()
    ) {
        self.api = api
        self.cache = cache
        self.connectivity = connectivity
        self.lastBoard = lastBoard
    }

    // MARK: What the sheet shows

    var selectedBoardName: String? {
        boards.first { $0.id == selectedBoardID }?.name
    }

    /// Save can be tapped: a board is chosen, the title has more than blank
    /// space, the device is online and no save is on its way.
    var canSave: Bool {
        selectedBoardID != nil
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && isOnline
            && !isSaving
    }

    /// The boards are known and none can take a task.
    var hasNoBoards: Bool { hasAnswer && groups.isEmpty }

    /// The board picker opens: there are boards and no save is on its way.
    var canPickBoard: Bool { !groups.isEmpty && !isSaving }

    /// What the Board row shows beside its label.
    var boardValue: CaptureBoardValue {
        if let selectedBoardName { return .board(selectedBoardName) }
        return hasAnswer || loadFailed ? .none : .loading
    }

    /// Why no board is shown, when the boards could not be had: offline with
    /// none saved on the device, or the server could not be reached.
    var loadProblem: CaptureLoadProblem? {
        guard loadFailed, !hasAnswer else { return nil }

        return isOnline ? .unreachable : .nothingSaved
    }

    /// The boards can be asked for again: the server could not be reached.
    var canReload: Bool { loadProblem == .unreachable }

    /// Cancel, or Close once a task was saved.
    var dismissLabel: LocalizedStringResource {
        hasSaved ? .shellClose : .captureCancel
    }

    /// Why Save is off while the device is offline; nil otherwise.
    var saveHint: LocalizedStringResource? {
        isOnline ? nil : .captureNeedsConnection
    }

    // MARK: Loading

    /// Asks for the person's boards and keeps those they may change. When the
    /// request fails, the cached list shows, if there is one; with neither,
    /// the boards stay unknown and `loadProblem` says why.
    func load() async {
        requests += 1
        let request = requests
        var answer: Boards?
        if let api { answer = await Self.fetchBoards(using: api) }
        if answer == nil { answer = try? await cache?.cached(.boards)?.value }
        guard request == requests else { return }

        guard let answer else {
            loadFailed = true
            return
        }

        show(answer)
        hasAnswer = true
        loadFailed = false
    }

    /// Follows the connection until the caller stops, asking for the boards
    /// again when it comes back.
    func observe() async {
        for await state in connectivity.states() {
            let cameBack = !isOnline && state == .online
            isOnline = state == .online
            if cameBack { await load() }
        }
    }

    func choose(boardID: Int) {
        guard boards.contains(where: { $0.id == boardID }) else { return }

        selectedBoardID = boardID
    }

    func dismissNotice() {
        notice = nil
    }

    // MARK: Saving

    /// Saves the task to the chosen board's Backlog, and says whether it was
    /// saved. A saved task clears the title and the sentence, so another can
    /// follow, and its board is remembered for the next sheet.
    @discardableResult
    func save() async -> Bool {
        guard canSave, let api, let boardID = selectedBoardID, let board = selectedBoardName else { return false }

        let epoch = lastBoard.epoch
        let request = Components.Schemas.MeCaptureRequest(
            boardId: boardID,
            _type: kind.payload,
            title: title,
            description: about.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : about
        )
        isSaving = true
        notice = nil
        let answer = await Self.send(request, using: api)
        isSaving = false
        return settle(answer, boardID: boardID, board: board, epoch: epoch)
    }

    private func settle(_ answer: SaveAnswer, boardID: Int, board: String, epoch: Int) -> Bool {
        switch answer {
        case .created:
            notice = .saved(board: board)
            hasSaved = true
            title = ""
            about = ""
            lastBoard.remember(boardID, since: epoch)
            return true
        case .invalidTitle(let message):
            titleError = message
        case .refused(let refusal):
            notice = refusal
            if refusal == .forbidden || refusal == .boardGone { drop(boardID) }
        }
        return false
    }

    // MARK: The boards

    private func show(_ answer: Boards) {
        boards = answer.filter(Self.canChange)
        groups = BoardGroup.grouping(boards)
        settleSelection()
    }

    /// Keeps the chosen board while it is offered; otherwise the board last
    /// saved to, or the first in the picker's order.
    private func settleSelection() {
        let ids = Set(boards.map(\.id))
        if let selectedBoardID, ids.contains(selectedBoardID) { return }

        if let remembered = lastBoard.boardID, ids.contains(remembered) {
            selectedBoardID = remembered
        } else {
            selectedBoardID = groups.first?.boards.first?.id
        }
    }

    /// The board can no longer take the person's tasks.
    private func drop(_ boardID: Int) {
        boards.removeAll { $0.id == boardID }
        groups = BoardGroup.grouping(boards)
        if selectedBoardID == boardID { selectedBoardID = nil }
        settleSelection()
    }

    private static func canChange(_ board: Components.Schemas.MeBoard) -> Bool {
        switch board.access.value1 {
        case .owner, .modify: true
        case .readOnly, nil: false
        }
    }

    // MARK: The API

    private enum SaveAnswer: Sendable {
        case created
        case invalidTitle(String?)
        case refused(CaptureNotice)
    }

    private nonisolated static func fetchBoards(using api: any StrideAPI) async -> Boards? {
        guard
            case .ok(let response) = try? await api.listMyBoards(),
            let boards = try? response.body.json.data
        else { return nil }

        return boards
    }

    private nonisolated static func send(
        _ request: Components.Schemas.MeCaptureRequest,
        using api: any StrideAPI
    ) async -> SaveAnswer {
        switch try? await api.captureMyTask(body: .json(request)) {
        case .created:
            return .created
        case .unprocessableContent(let response):
            return unprocessable(try? response.body.json)
        case .forbidden(let response):
            if case .PlanRequired? = try? response.body.json { return .refused(.planRequired) }
            return .refused(.forbidden)
        case .notFound:
            return .refused(.boardGone)
        default:
            return .refused(.failed)
        }
    }

    /// A refused title shows under the field; a full or missing Backlog says
    /// so; anything else failed.
    private nonisolated static func unprocessable(
        _ body: Operations.CaptureMyTask.Output.UnprocessableContent.Body.JsonPayload?
    ) -> SaveAnswer {
        switch body {
        case .ValidationError(let invalid):
            guard let title = invalid.errors.additionalProperties["title"] else { return .refused(.failed) }
            return .invalidTitle(title.lazy.compactMap(\.value1).first)
        case .MeTaskRefusal(let refusal):
            switch refusal.error.value1 {
            case .noBacklogColumn: return .refused(.noBacklog)
            case .wipLimitReached: return .refused(.backlogFull)
            default: return .refused(.failed)
            }
        case nil:
            return .refused(.failed)
        }
    }
}
