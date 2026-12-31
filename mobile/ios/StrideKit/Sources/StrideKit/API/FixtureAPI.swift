#if DEBUG
import Foundation
import HTTPTypes
import OpenAPIRuntime

/// Answers the client from `mobile/shared/fixtures`, for previews and tests. An
/// operation whose success has no body gets its status alone, and the
/// attachment download, whose answer is a file and not JSON, a one-pixel PNG.
///
/// The generated client still builds each request and decodes each response, so
/// a preview shows exactly what the app would read. It reads the fixtures from
/// the source tree, which a preview or a simulator test can reach and a device
/// cannot, and it is left out of release builds.
public struct FixtureAPI: ClientTransport {
    /// Named by `operationId`, as the files in `mobile/shared/fixtures` are.
    private let replacements: [String: Data]
    private let statuses: [String: Int]
    private let unreachable: Set<String>
    private let isOffline: @Sendable () -> Bool
    private let onSend: @Sendable (_ operationID: String, _ body: Data?) -> Void
    private let onRequest: @Sendable (_ operationID: String, _ headers: HTTPFields, _ body: Data?) -> Void
    private let answer: @Sendable (_ operationID: String) -> Data?
    private let pickStatus: @Sendable (_ operationID: String) -> Int?
    private let pathAnswer: @Sendable (_ operationID: String, _ path: String) -> (status: Int, body: Data)?
    private let hold: @Sendable (_ operationID: String) async -> Void

    /// Replaces the bodies of some operations, keyed by `Operations.<Name>.id`,
    /// and fails the `unreachable` ones as if the device were offline. While
    /// `isOffline` returns true every operation fails that way, so a test can
    /// take the device offline after a first answer.
    ///
    /// `statuses` answers an operation with another HTTP status, such as 409,
    /// with its replaced body or none. `onSend` hears each operation the
    /// client sends, with its request body, before the answer. `answering`
    /// picks a body when the operation is sent, before `replacements`, so a
    /// test can change an answer between two calls; nil falls through.
    /// `status` picks a status the same way, before `statuses`, so a test can
    /// answer 409 once and then succeed. `answeringPath` comes before both
    /// with a whole answer, its status and body, picked from the operation and
    /// the request's path, so one board's requests can answer 404 while
    /// another's succeed. `onRequest` hears each request's
    /// header fields and body as it sets out, before an offline or
    /// unreachable operation fails, so a test can tell what a request lost on
    /// the way carried, such as its `Idempotency-Key`. `hold` runs next and
    /// keeps the request on its way until it returns, so a test can let
    /// another call finish first; the status and body are picked after it.
    public init(
        replacing replacements: [String: Data] = [:],
        statuses: [String: Int] = [:],
        unreachable: Set<String> = [],
        isOffline: @escaping @Sendable () -> Bool = { false },
        onSend: @escaping @Sendable (_ operationID: String, _ body: Data?) -> Void = { _, _ in },
        answering answer: @escaping @Sendable (_ operationID: String) -> Data? = { _ in nil },
        status: @escaping @Sendable (_ operationID: String) -> Int? = { _ in nil },
        answeringPath pathAnswer: @escaping @Sendable (_ operationID: String, _ path: String) -> (status: Int, body: Data)? = { _, _ in nil },
        onRequest: @escaping @Sendable (_ operationID: String, _ headers: HTTPFields, _ body: Data?) -> Void = { _, _, _ in },
        hold: @escaping @Sendable (_ operationID: String) async -> Void = { _ in }
    ) {
        self.replacements = replacements
        self.statuses = statuses
        self.unreachable = unreachable
        self.isOffline = isOffline
        self.onSend = onSend
        self.answer = answer
        self.pickStatus = status
        self.pathAnswer = pathAnswer
        self.onRequest = onRequest
        self.hold = hold
    }

    /// The `getMyNotificationSettings` fixture's settings, for a stand-in
    /// server that takes changes (the app's `SettingsFixtureServer`).
    public static func notificationSettings() throws -> Components.Schemas.NotificationSettings {
        let data = try fixture(named: Operations.GetMyNotificationSettings.id)
        return try JSONDecoder().decode(Components.Schemas.NotificationSettingsResponse.self, from: data).data
    }

    /// `getMe` for a person whose plan does not include the app.
    public static var lockedPlan: [String: Data] {
        get throws {
            try editing(Operations.GetMe.id) { data in data["app_unlocked"] = false }
        }
    }

    /// `getMyReview` for a change the server lets no phone approve: 14 files
    /// and 652 changed lines, over the phone's limits. The fixture's three
    /// files gain eleven more, so the file list agrees with the size.
    public static var largeReview: [String: Data] {
        get throws { try largeReview(approvableHere: false, reason: "too_large_for_phone") }
    }

    /// `largeReview` as the server answers a tablet: the same fourteen files
    /// and 652 changed lines, which a tablet may approve (W2817).
    public static var largeReviewOnTablet: [String: Data] {
        get throws { try largeReview(approvableHere: true, reason: nil) }
    }

    /// The large review, which this device may approve or not, for `reason`.
    private static func largeReview(approvableHere: Bool, reason: String?) throws -> [String: Data] {
        try editing(Operations.GetMyReview.id) { data in
            data["approvable_here"] = approvableHere
            if let reason {
                data["approvable_here_reason"] = reason
            } else {
                data["approvable_here_reason"] = NSNull()
            }
            let files = data["files"] as? [[String: Any]] ?? []
            data["files"] = files + largeReviewFiles(from: files.count)
            data["size"] = largeReviewSize
        }
    }

    /// `listMyReviews` with nothing waiting for review, for the empty queue
    /// and the iPad workspace's empty detail (W2817).
    public static var emptyReviewQueue: [String: Data] {
        [Operations.ListMyReviews.id: Data(#"{"data": []}"#.utf8)]
    }

    /// `listMyReviews` with only its first review, the review 4812, for a
    /// queue whose last review is about to be decided (W3035).
    public static var reviewQueueOfOne: [String: Data] {
        get throws {
            let fixture = try fixture(named: Operations.ListMyReviews.id)
            guard
                var body = try JSONSerialization.jsonObject(with: fixture) as? [String: Any],
                let first = (body["data"] as? [[String: Any]])?.first
            else { throw CocoaError(.coderReadCorrupt) }

            body["data"] = [first]
            return [Operations.ListMyReviews.id: try JSONSerialization.data(withJSONObject: body)]
        }
    }

    /// The size of `largeReview` and `largeReviewOnTablet`, its file rows
    /// summing to its changed lines.
    private static var largeReviewSize: [String: Any] {
        [
            "files": 14,
            "files_unknown": false,
            "changed_lines": 652,
            "truncated": false,
            "large_change": true,
        ]
    }

    /// `getMyTask` for a task archived since it was opened, with older
    /// comments than the ones the server sent, which are on the web.
    public static var archivedTask: [String: Data] {
        get throws {
            try editing(Operations.GetMyTask.id) { data in
                data["archived_at"] = "2026-11-22T08:00:00Z"
                data["has_more_comments"] = true
            }
        }
    }

    /// `getMyTask` for a task with little but a long description, as one
    /// captured on a phone is before anyone fills it in: three paragraphs, no
    /// criteria, one key file with no note, no security notes and no comments.
    public static var bareTask: [String: Data] {
        get throws {
            try editing(Operations.GetMyTask.id) { data in
                data["created_via"] = "mobile"
                data["description"] = bareDescription
                data["acceptance_criteria"] = NSNull()
                data["key_files"] = [
                    ["file_path": "lib/kanban_web/live/org_live/members.ex", "note": NSNull(), "position": 0]
                        as [String: Any],
                ]
                data["security_considerations"] = [String]()
                data["comments"] = [[String: Any]]()
                data["has_more_comments"] = false
            }
        }
    }

    /// `listMyBoards` and `getMyBoardColumn` for a person who sees boards in
    /// two workspaces of their Organization, their personal workspace and one
    /// board shared from elsewhere, with a Backlog of five cards: one of each
    /// priority, one captured on a phone with no label and nothing filled in,
    /// and a label of each colour family the design shows. Every column's
    /// page holds those five, the second and third under the page's one goal,
    /// G88 (W3033), while the list counts Mobile's Backlog as 2 and
    /// its Ready as 3, so a chip that shows its page's total (5) can be told
    /// from one that shows the list's count (D496).
    public static var boardsAcrossWorkspaces: [String: Data] {
        get throws {
            let boards: [[String: Any]] = [
                board(12, "Stride Development", "owner", workspace: (3, "Engineering"), [5, 0, 1, 1, 40], idle: 1),
                board(13, "Mobile", "modify", workspace: (3, "Engineering"), [2, 3, 0, 0, 7], idle: 0),
                board(14, "Sales", "owner", workspace: (4, "Go to market"), [0, 1, 2, 0, 12], idle: 2),
                board(20, "My board", "owner", group: "personal", workspace: (9, "Personal"), [1, 0, 0, 0, 3], idle: 0),
                board(31, "Partner launch", "read_only", group: "shared", workspace: nil, [4, 0, 0, 0, 0], idle: 0),
            ]
            let list = try JSONSerialization.data(withJSONObject: ["data": boards])
            let column = try editing(Operations.GetMyBoardColumn.id) { data in
                data["tasks"] = boardCards
                data["total"] = boardCards.count
            }
            return column.merging([Operations.ListMyBoards.id: list]) { _, list in list }
        }
    }

    /// `getMyBoardColumn` for a column with no tasks.
    public static var emptyBoardColumn: [String: Data] {
        get throws {
            try editing(Operations.GetMyBoardColumn.id) { data in
                data["tasks"] = [[String: Any]]()
                data["goals"] = [[String: Any]]()
                data["total"] = 0
                data["next_page"] = NSNull()
            }
        }
    }

    /// The id of `boardsAcrossWorkspaces`' one goal, G88.
    public static let boardGoalID = 4790

    /// `promoteMyBoardTasks` for a promote of `boardsAcrossWorkspaces`' goal
    /// G88: its two Backlog tasks, W2714 and W2715, moved to Ready and none
    /// was already there (W3034).
    public static var goalPromoted: [String: Data] {
        get throws {
            try editing(Operations.PromoteMyBoardTasks.id) { data in
                data["promoted"] = boardCards.filter { $0["parent_id"] as? Int == boardGoalID }
                data["already_ready"] = [Int]()
            }
        }
    }

    /// `getMyBoardColumn` for `boardsAcrossWorkspaces`' Backlog once G88's
    /// tasks moved to Ready: its three cards with no goal, and no goal
    /// (W3034).
    public static var boardColumnWithoutGoal: [String: Data] {
        get throws {
            let left = boardCards.filter { $0["parent_id"] as? Int != boardGoalID }
            return try editing(Operations.GetMyBoardColumn.id) { data in
                data["tasks"] = left
                data["goals"] = [[String: Any]]()
                data["total"] = left.count
                data["next_page"] = NSNull()
            }
        }
    }

    private static func board(
        _ id: Int,
        _ name: String,
        _ access: String,
        group: String = "workspace",
        workspace: (id: Int, name: String)?,
        _ counts: [Int],
        idle: Int
    ) -> [String: Any] {
        let names = ["backlog", "ready", "doing", "review", "done"]
        return [
            "id": id,
            "name": name,
            "access": access,
            "group": group,
            "workspace": workspace.map { ["id": $0.id, "name": $0.name, "slug": $0.name.lowercased()] as [String: Any] }
                ?? NSNull(),
            "counts": Dictionary(uniqueKeysWithValues: zip(names, counts)),
            "idle_agents": idle,
        ]
    }

    private static var boardCards: [[String: Any]] {
        [
            card(4901, "D431", "Invite link still works after the seat is removed", "defect", "critical", ("security", "red"), [3, 2, 2]),
            card(4902, "W2714", "Show annual price on the plan picker", "work", "high", ("billing", "orange"), [4, 3, 0], goal: 4790),
            card(4903, "W2715", "Email the owner when a seat invite expires", "work", "medium", ("orgs", "purple"), [5, 4, 1], goal: 4790),
            card(4904, "W2716", "Document seat limits in the org admin guide", "work", "low", ("docs", "blue"), [2, 1, 0]),
            card(4905, "W2720", "Let members leave an organization themselves", "work", "medium", nil, [0, 0, 0]),
        ]
    }

    private static func card(
        _ id: Int,
        _ identifier: String,
        _ title: String,
        _ type: String,
        _ priority: String,
        _ label: (name: String, color: String)?,
        _ counts: [Int],
        goal: Int? = nil
    ) -> [String: Any] {
        [
            "id": id,
            "identifier": identifier,
            "parent_id": goal ?? NSNull(),
            "title": title,
            "type": type,
            "priority": priority,
            "status": "open",
            "needs_review": false,
            "position": id - 4901,
            "label": label.map { ["id": id, "name": $0.name, "color": $0.color] as [String: Any] } ?? NSNull(),
            "criteria_count": counts[0],
            "key_files_count": counts[1],
            "security_considerations_count": counts[2],
        ]
    }

    /// `bareTask`'s description: three paragraphs, long enough to run past a
    /// phone's screen.
    public static let bareDescription = [
        "Admins asked for one place to see who is in the organization. List every member with their role, "
            + "the date they joined and whether they have signed in this month, so an admin can spot an "
            + "account nobody uses any more.",
        "Sort the table by name, and let an admin sort by role or by the date they joined. Keep the table "
            + "readable on a phone: the role and the date go under the name when the screen is narrow, and "
            + "nothing scrolls sideways.",
        "Leave invitations out for now; they get their own list in a later task. A member who has left "
            + "keeps their row until an admin removes them, marked as gone, so their tasks still show who "
            + "did the work.",
    ].joined(separator: "\n\n")

    /// The eleven files `largeReview` adds to the fixture's three, from index
    /// `start`: 464 changed lines, so with the fixture's 188 the change has
    /// 652.
    private static func largeReviewFiles(from start: Int) -> [[String: Any]] {
        (0..<11).map { offset in
            [
                "index": start + offset,
                "path": "lib/kanban/export/part_\(offset + 1).ex",
                "additions": offset == 10 ? 20 : 42,
                "deletions": offset == 10 ? 4 : 2,
                "truncated": false,
                "flagged": false,
                "flag_reason": NSNull(),
            ] as [String: Any]
        }
    }

    /// `getMyTarget` for a target with no goals yet, on track, so it has no
    /// risk either.
    public static var targetWithNoGoals: [String: Data] {
        get throws {
            try editing(Operations.GetMyTarget.id) { data in
                guard var target = data["target"] as? [String: Any] else { return }

                target["status"] = "on_track"
                target["goal_count"] = 0
                target["completed"] = 0
                target["total"] = 0
                target["estimated_completion_date"] = NSNull()
                data["target"] = target
                data["goals"] = [[String: Any]]()
                data["risk"] = NSNull()
            }
        }
    }

    /// `getMyTarget` as a read-only viewer gets it: someone else owns the
    /// target (`owner` false), and the person may open it (`can_open` true)
    /// because they can reach the board of every member goal.
    public static var targetForViewer: [String: Data] {
        get throws {
            try editing(Operations.GetMyTarget.id) { data in
                guard var target = data["target"] as? [String: Any] else { return }

                target["owner"] = false
                target["can_open"] = true
                data["target"] = target
            }
        }
    }

    /// `getMyTarget` for the target as the fixture has it, archived: its
    /// `archived_at` set, its goals and risk unchanged.
    public static var targetArchived: [String: Data] {
        get throws {
            try editing(Operations.GetMyTarget.id) { data in
                guard var target = data["target"] as? [String: Any] else { return }

                target["archived_at"] = "2026-11-22T08:00:00Z"
                data["target"] = target
            }
        }
    }

    /// `listMyTargets` with its second target closed to the person: someone
    /// else owns it (`owner` false) and the person cannot reach the board
    /// of every member goal (`can_open` false), so its row does not open.
    public static var targetsWithOneClosed: [String: Data] {
        get throws {
            try editing(Operations.ListMyTargets.id) { data in
                guard var targets = data["targets"] as? [[String: Any]], targets.count > 1 else { return }

                targets[1]["owner"] = false
                targets[1]["can_open"] = false
                data["targets"] = targets
            }
        }
    }

    /// `listMyTargets` with its second target, "SOC 2 evidence", archived
    /// (`archived_at` set), so its row shows the Archived pill beside the
    /// first target's live row.
    public static var targetsWithOneArchived: [String: Data] {
        get throws {
            try editing(Operations.ListMyTargets.id) { data in
                guard var targets = data["targets"] as? [[String: Any]], targets.count > 1 else { return }

                targets[1]["archived_at"] = "2026-11-22T08:00:00Z"
                data["targets"] = targets
            }
        }
    }

    /// `getMyTarget` for an at-risk target whose estimate alone has slipped
    /// past its date: no goal has stalled.
    public static var targetSlippedOnly: [String: Data] {
        get throws {
            try editing(Operations.GetMyTarget.id) { data in
                guard var risk = data["risk"] as? [String: Any] else { return }

                risk["stalled"] = [[String: Any]]()
                data["risk"] = risk
            }
        }
    }

    /// `getMyGoal` with a task in every column: one in Backlog without an
    /// agent, one in Ready, the fixture's one in Doing, two in Review (one
    /// the person may review, one whose review is not theirs to decide)
    /// and one in Done, with the fixture's two archived done tasks.
    public static var goalWithEveryColumn: [String: Data] {
        get throws {
            try editing(Operations.GetMyGoal.id) { data in
                guard
                    let groups = data["groups"] as? [[String: Any]],
                    let doing = groups.first(where: { $0["status"] as? String == "doing" })?["tasks"]
                else { return }

                data["agents"] = ["Claude", "Codex"]
                data["groups"] = [
                    ["status": "backlog", "tasks": [goalTask(4802, "W2763", "Add the goal widget", "open", agent: nil, since: "2026-11-12T09:00:00Z")]],
                    ["status": "ready", "tasks": [goalTask(4803, "W2764", "Show the archived line", "open", agent: "Codex", since: "2026-11-21T10:00:00Z")]],
                    ["status": "doing", "tasks": doing],
                    ["status": "review", "tasks": [
                        goalTask(4804, "W2765", "Route a review from the goal", "completed", agent: "Claude", since: "2026-11-21T11:30:00Z", reviewable: true),
                        goalTask(4805, "D640", "Fix the goal header counts", "completed", agent: "Codex", since: "2026-11-21T11:40:00Z", needsReview: false),
                    ]],
                    ["status": "done", "tasks": [goalTask(4806, "W2761", "Add the goal contract", "completed", agent: "Claude", since: "2026-11-19T16:00:00Z")]],
                ] as [[String: Any]]
            }
        }
    }

    /// `getMyGoal` for a goal with no tasks yet: every column is empty and
    /// nothing is archived.
    public static var goalWithNoTasks: [String: Data] {
        get throws {
            try editing(Operations.GetMyGoal.id) { data in
                guard var goal = data["goal"] as? [String: Any] else { return }

                goal["counts"] = ["total": 0, "completed": 0, "doing": 0, "review": 0, "blocked": 0]
                goal["waiting_on_you"] = 0
                data["goal"] = goal
                data["agents"] = [String]()
                data["archived_done"] = 0
                data["groups"] = ["backlog", "ready", "doing", "review", "done"].map { ["status": $0, "tasks": [[String: Any]]()] }
            }
        }
    }

    /// The body of `listMyGoals` for one filter of the Goals list, as stub
    /// mode shows it: three open goals across two boards, one with a failed
    /// hook and one outside every target, newest first, and one done goal.
    /// With `empty` the filter matches nothing, though the other filters'
    /// counts stay.
    public static func goalList(
        _ filter: Operations.ListMyGoals.Input.Query.FilterPayload,
        empty: Bool = false
    ) throws -> Data {
        let tidy = listedGoal(4810, "G93", "Tidy the onboarding copy", "open", board: (12, "Mobile"), target: nil, counts: (4, 0, 0, 0, 0))
        let runners = listedGoal(4800, "G91", "Move CI to the new runners", "in_progress", board: (14, "Platform"), target: (3, "1.0 launch"), counts: (6, 2, 1, 0, 1), hookFailed: true)
        let ship = listedGoal(4790, "G88", "Ship the Stride app", "in_progress", board: (12, "Mobile"), target: (3, "1.0 launch"), counts: (9, 4, 2, 1, 0), waitingOnYou: 1)
        let queue = listedGoal(4700, "G80", "Add the review queue", "completed", board: (12, "Mobile"), target: (3, "1.0 launch"), counts: (7, 7, 0, 0, 0))
        let goals: [[String: Any]] = switch filter {
        case .open: [tidy, runners, ship]
        case .done: [queue]
        case .noTarget: [tidy]
        }
        let counts = empty
            ? ["open": filter == .open ? 0 : 3, "done": filter == .done ? 0 : 1, "no_target": filter == .noTarget ? 0 : 1]
            : ["open": 3, "done": 1, "no_target": 1]
        let shown = empty ? [] : goals
        let data: [String: Any] = [
            "goals": shown,
            "filter": filter.rawValue,
            "filters": counts,
            "page": 1,
            "per_page": 100,
            "total": shown.count,
            "next_page": NSNull(),
        ]
        return try JSONSerialization.data(withJSONObject: ["data": data])
    }

    /// One goal of `listMyGoals`.
    private static func listedGoal(
        _ id: Int,
        _ identifier: String,
        _ title: String,
        _ status: String,
        board: (id: Int, name: String),
        target: (id: Int, name: String)?,
        counts: (total: Int, completed: Int, doing: Int, review: Int, blocked: Int),
        waitingOnYou: Int = 0,
        hookFailed: Bool = false
    ) -> [String: Any] {
        [
            "id": id,
            "identifier": identifier,
            "title": title,
            "status": status,
            "board": ["id": board.id, "name": board.name],
            "target": target.map { ["id": $0.id, "name": $0.name] as [String: Any] } ?? NSNull(),
            "counts": ["total": counts.total, "completed": counts.completed, "doing": counts.doing, "review": counts.review, "blocked": counts.blocked],
            "waiting_on_you": waitingOnYou,
            "hook_failed": hookFailed,
        ]
    }

    /// One task of `getMyGoal`'s groups.
    private static func goalTask(
        _ id: Int,
        _ identifier: String,
        _ title: String,
        _ status: String,
        agent: String?,
        since: String,
        needsReview: Bool = true,
        reviewable: Bool = false
    ) -> [String: Any] {
        [
            "id": id,
            "identifier": identifier,
            "title": title,
            "type": identifier.hasPrefix("D") ? "defect" : "work",
            "status": status,
            "needs_review": needsReview,
            "reviewable": reviewable,
            "agent": agent ?? NSNull(),
            "in_column_since": since,
        ]
    }

    /// The fixture of `operationID` with its `data` object changed by `edit`.
    private static func editing(
        _ operationID: String,
        _ edit: (inout [String: Any]) -> Void
    ) throws -> [String: Data] {
        let fixture = try fixture(named: operationID)
        guard
            var body = try JSONSerialization.jsonObject(with: fixture) as? [String: Any],
            var data = body["data"] as? [String: Any]
        else { throw CocoaError(.coderReadCorrupt) }

        edit(&data)
        body["data"] = data
        return [operationID: try JSONSerialization.data(withJSONObject: body)]
    }

    public var client: some StrideAPI {
        StrideClient.make(transport: self)
    }

    public func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var sent: Data?
        if let body { sent = try await Data(collecting: body, upTo: 1 << 20) }
        onRequest(operationID, request.headerFields, sent)
        await hold(operationID)
        if isOffline() || unreachable.contains(operationID) { throw URLError(.notConnectedToInternet) }

        onSend(operationID, sent)

        if let answer = pathAnswer(operationID, request.path ?? "") {
            let headers: HTTPFields = [.contentType: "application/json"]
            return (HTTPResponse(status: .init(code: answer.status), headerFields: headers), HTTPBody(answer.body))
        }
        if let code = pickStatus(operationID) ?? statuses[operationID] {
            let status = HTTPResponse.Status(code: code)
            guard let data = answer(operationID) ?? replacements[operationID] else {
                return (HTTPResponse(status: status), nil)
            }
            return (HTTPResponse(status: status, headerFields: [.contentType: "application/json"]), HTTPBody(data))
        }

        let status = Self.status(of: operationID)
        guard status != .noContent else { return (HTTPResponse(status: status), nil) }
        if operationID == Operations.GetMyTaskAttachment.id {
            let file = answer(operationID) ?? replacements[operationID] ?? Self.tinyPNG
            return (HTTPResponse(status: status, headerFields: [.contentType: "image/png"]), HTTPBody(file))
        }

        let data = try answer(operationID) ?? replacements[operationID] ?? Self.fixture(named: operationID)
        let headers: HTTPFields = [.contentType: "application/json"]
        return (HTTPResponse(status: status, headerFields: headers), HTTPBody(data))
    }

    static let directory = URL(filePath: #filePath)
        .appending(path: "../../../../../../shared/fixtures")
        .standardizedFileURL

    static func fixture(named operationID: String) throws -> Data {
        try Data(contentsOf: directory.appending(path: "\(operationID).json"))
    }

    /// One transparent pixel, for the download, which has no shared fixture.
    static let tinyPNG = Data(
        base64Encoded: """
            iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=
            """
    ) ?? Data()

    /// The contract's success status, which the client needs to pick the type it
    /// decodes. `FixtureDecodingTests` calls every operation with a fixture, and
    /// `FixtureAPITests` the others, so a wrong one fails.
    private static func status(of operationID: String) -> HTTPResponse.Status {
        switch operationID {
        case Operations.CreateMySocketToken.id,
            Operations.CreateMyDeviceAttestationChallenge.id,
            Operations.CreateMyReviewApprovalChallenge.id,
            Operations.CaptureMyTask.id,
            Operations.AttachPhotoToMyTask.id,
            Operations.CommentOnMyTask.id:
            .created
        case Operations.SignOutCurrentDevice.id,
            Operations.RevokeMyDevice.id,
            Operations.ReplaceMyGoalFollowToken.id,
            Operations.StopFollowingMyGoal.id:
            .noContent
        default:
            .ok
        }
    }
}
#endif
