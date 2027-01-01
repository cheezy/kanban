import Foundation
import StrideKit

/// The notification the app itself shows when a reply was not sent: for which
/// task, why, and what a tap on it opens.
///
/// It never holds the note, and it has the task's title only where the push had
/// it.
struct ReplyNotice: Equatable, Sendable {
    /// A later notice for the same task takes the place of an earlier one.
    let id: String
    let title: String
    /// The task's title.
    let subtitle: String?
    let body: String
    /// What a tap needs: the keys a push has, and one that asks for the sheet.
    let userInfo: [String: String]

    private static let idPrefix = "review-reply-"
    private static let opensSheetKey = "stride_request_changes"

    /// The notice that the sign-in changed has an id of its own, since it stays
    /// when a sign-out takes the others away.
    static let signInChangedID = idPrefix + "signed-out"

    static func id(taskID: Int) -> String { idPrefix + String(taskID) }

    /// Whether the app itself made the notification `id` names.
    static func isNotice(_ id: String) -> Bool { id.hasPrefix(idPrefix) }

    /// The notice for a reply that ended in `outcome`, in the app's language, or
    /// `locale`'s when one is given.
    init(_ outcome: ReplyOutcome, for reply: ReviewReply, in locale: Locale? = nil) {
        let review = reply.review
        id = outcome == .signInChanged ? Self.signInChangedID : Self.id(taskID: review.taskID)
        title = LocalizedStringResource.notifyReplyTitle(identifier: reply.identifier).resolved(in: locale)
        subtitle = outcome.hidesTaskTitle ? nil : reply.taskTitle
        body = outcome.text.resolved(in: locale)

        var userInfo: [String: String] = [:]
        if outcome != .signInChanged {
            userInfo["kind"] = outcome.opensAs.rawValue
            userInfo["task_id"] = String(review.taskID)
            userInfo["board_id"] = String(review.boardID)
        }
        if outcome.opensSheet { userInfo[Self.opensSheetKey] = "1" }
        self.userInfo = userInfo
    }

    /// Where a tap on a notification opens: for a push, its own screen, and for
    /// a notice whose note can still be sent, the review with Request changes.
    /// Only the app delegate asks, so no widget's or link's address can open
    /// the sheet.
    static func route(_ userInfo: [AnyHashable: Any]) -> Route {
        let route = Route(push: userInfo)
        guard case .review(let target, from: .push) = route, userInfo[opensSheetKey] != nil else { return route }

        return .review(target, from: .notice)
    }
}

extension ReplyOutcome {
    fileprivate var text: LocalizedStringResource {
        switch self {
        case .offline: .notifyReplyOffline
        case .failed, .problem(.failed): .notifyReplyFailed
        case .locked: .notifyReplyLocked
        case .empty: .notifyReplyEmpty
        case .tooLong: .notifyReplyTooLong
        case .signInChanged: .notifyReplySignedOut
        case .conflict(.resubmitted): .notifyReplyResubmitted
        case .conflict(let decided): ReviewConflictCopy.message(for: decided)
        case .gone: .taskGone
        case .problem(let problem): problem.text
        }
    }

    /// The push a tap opens as: a review's, or a task's for a review nobody
    /// decided, since a review's push says "Already decided" once the review
    /// no longer waits.
    fileprivate var opensAs: NotificationKind {
        self == .conflict(.noLongerWaiting) ? .taskReviewed : .reviewRequested
    }

    /// Whether a tap opens Request changes: not once the submission the note was
    /// about is over, nor where the plan keeps the review closed.
    fileprivate var opensSheet: Bool {
        switch self {
        case .offline, .failed, .locked, .empty, .tooLong: true
        case .problem(let problem): problem != .planRequired
        case .signInChanged, .conflict, .gone: false
        }
    }

    /// The person may no longer see the task.
    fileprivate var hidesTaskTitle: Bool { self == .signInChanged || self == .gone }
}
