import Foundation

@testable import Stride
@testable import StrideKit

/// Everything a reply to a review notification touches, over a fixture server:
/// what was sent, which notes are kept, which notices show and which cached
/// reviews were dropped.
@MainActor
final class ReplyBench {
    nonisolated static let changesID = Operations.RequestMyReviewChanges.id
    /// The sign-in the push was delivered under.
    nonisolated static let signIn = "sign-in-1"

    let heard: HeardRequests
    let notices = RecordingReplyNotices()
    let signIn: SignInIDBox
    let background = BackgroundTimeRecorder()
    let keptNotes: KeptReviewNotes
    /// The reviews whose cached copies were dropped, in order.
    private(set) var forgotten: [Int] = []
    /// What happens while iOS is still taking a notice.
    var beforeNotice: @MainActor @Sendable () async -> Void = {}
    private let api: any StrideAPI

    /// `fixtures` must be made from `heard`, whose requests the bench counts.
    init(
        _ fixtures: FixtureAPI,
        heard: HeardRequests,
        signIn: SignInIDBox = SignInIDBox(ReplyBench.signIn)
    ) {
        api = fixtures.client
        self.heard = heard
        self.signIn = signIn
        keptNotes = KeptReviewNotes(file: nil, signInID: signIn.read, notices: notices.notices)
    }

    /// A server that answers every request for changes with `status` and `body`.
    convenience init(status: Int? = nil, body: Data? = nil, signIn: SignInIDBox = SignInIDBox(ReplyBench.signIn)) {
        let heard = HeardRequests()
        self.init(
            heard.fixtures(
                replacing: body.map { [Self.changesID: $0] } ?? [:],
                statuses: status.map { [Self.changesID: $0] } ?? [:]
            ),
            heard: heard,
            signIn: signIn
        )
    }

    /// A server no request reaches.
    static func offline() -> ReplyBench {
        let heard = HeardRequests()
        return ReplyBench(heard.fixtures(isOffline: { true }), heard: heard)
    }

    var sender: NotificationReply {
        let shown = notices.notices
        var slow = shown
        slow.post = { [beforeNotice] notice in
            await beforeNotice()
            await shown.post(notice)
        }
        return NotificationReply(
            flow: RequestChangesFlow(api: api),
            keptNotes: keptNotes,
            notices: slow,
            signInID: signIn.read,
            forgetReview: { [weak self] in self?.forgotten.append($0) },
            background: background.time
        )
    }

    /// The idempotency key of each request for changes, in order.
    var keys: [String?] { heard.keys(of: Self.changesID) }

    /// The JSON body of each request for changes, in order. Compare a note in it
    /// as a `Bool`, so a failure never prints it.
    func bodies() throws -> [[String: Any]] {
        try heard.bodies(of: Self.changesID).compactMap { body in
            guard let body else { return nil }
            return try JSONSerialization.jsonObject(with: body) as? [String: Any]
        }
    }

    /// The note kept for `taskID`, which stays kept. It takes the task's notice
    /// away, as the sheet does, so read `notices.shown` first.
    func kept(_ taskID: Int = 4812) -> KeptReviewNote? {
        guard let note = keptNotes.take(taskID) else { return nil }

        keptNotes.keep(note)
        return note
    }

    /// Whether the note kept for `taskID` reads `text`.
    func keeps(_ text: String, for taskID: Int = 4812) -> Bool {
        kept(taskID)?.text == text
    }

    /// A reply to the push of review 4812 (W101), as iOS hands it over.
    nonisolated static func reply(
        _ text: String = "Fix it.",
        taskID: Int = 4812,
        taskTitle: String? = "Add a sign-in screen"
    ) -> ReviewReply {
        ReviewReply(
            review: PushedReview(
                taskID: taskID, boardID: 55, requestedAt: Date(timeIntervalSince1970: 1_795_000_000), signIn: signIn
            ),
            text: text,
            identifier: "W101",
            taskTitle: taskTitle
        )
    }

    nonisolated static func json(_ text: String) -> Data { Data(text.utf8) }

    /// A 409 for the review 4812.
    nonisolated static func conflict(_ error: String, status: String? = nil, by name: String? = nil) -> Data {
        json(
            """
            {"error": "\(error)", "message": "This review changed.", "review": {
              "task_id": 4812, "identifier": "W101",
              "review_status": \(status.map { "\"\($0)\"" } ?? "null"),
              "review_requested_at": "2026-11-18T09:30:00Z",
              "reviewed_at": \(name == nil ? "null" : "\"2026-11-18T09:40:00Z\""),
              "reviewed_by": \(name.map { "\"\($0)\"" } ?? "null")
            }}
            """
        )
    }
}
