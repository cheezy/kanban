import Foundation

/// The submission a review notification is about, and the sign-in it was
/// delivered under: what a reply to it needs, and nothing else.
///
/// It is made only when the push carries all of it, so a review notification
/// without the submission's time offers no reply (design section 6.13). The
/// app never looks the time up instead: a note must land on the submission the
/// notification showed, or not at all.
public struct PushedReview: Equatable, Sendable {
    public let taskID: Int
    public let boardID: Int
    /// When the task was handed in, to the whole second the server keeps.
    public let requestedAt: Date
    /// The sign-in the push was delivered under (`AuthStore.signInID`).
    public let signIn: String

    /// The key the notification service extension keeps the sign-in under,
    /// beside the server's own keys.
    static let signInKey = "stride_sign_in"

    public init(taskID: Int, boardID: Int, requestedAt: Date, signIn: String) {
        self.taskID = taskID
        self.boardID = boardID
        self.requestedAt = requestedAt
        self.signIn = signIn
    }

    /// Nil for any other event, and for a review whose ids, time or sign-in
    /// are missing or cannot be read.
    public init?(userInfo: [AnyHashable: Any]) {
        guard
            userInfo["kind"] as? String == NotificationKind.reviewRequested.rawValue,
            let taskID = (userInfo["task_id"] as? String).flatMap({ PushedID.read($0) }),
            let boardID = (userInfo["board_id"] as? String).flatMap({ PushedID.read($0) }),
            let requestedAt = (userInfo["review_requested_at"] as? String).flatMap(Self.time),
            let signIn = userInfo[Self.signInKey] as? String, signIn.isEmpty == false
        else { return nil }

        self.init(taskID: taskID, boardID: boardID, requestedAt: requestedAt, signIn: signIn)
    }

    /// The server compares whole seconds, and the request writes whole seconds.
    private static func time(_ text: String) -> Date? {
        guard let date = try? StrideDateTranscoder().decode(text) else { return nil }

        return Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }
}
