import Foundation
import StrideKit

/// A note the person typed on a review notification, with what its push says
/// about the review.
///
/// It prints as `ReviewReply(redacted)`: never log its text or the push.
struct ReviewReply: Equatable, Sendable {
    let review: PushedReview
    /// The text as it was typed.
    let text: String
    /// The task as the push names it, such as W2701.
    let identifier: String
    /// The task's title, where the push has one. An Organization can hide its
    /// titles, and then no notice shows one either.
    let taskTitle: String?

    init(review: PushedReview, text: String, identifier: String, taskTitle: String?) {
        self.review = review
        self.text = text
        self.identifier = identifier
        self.taskTitle = taskTitle
    }

    /// Nil for any other action, and for a push that does not say which
    /// submission it is about or whose it is, which offers no reply.
    init?(action: String, text: String?, userInfo: [AnyHashable: Any], title: String, body: String) {
        guard
            action == NotificationCategories.replyAction,
            let text,
            let review = PushedReview(userInfo: userInfo)
        else { return nil }

        self.init(
            review: review,
            text: text,
            identifier: Self.identifier(in: title) ?? "#\(review.taskID)",
            taskTitle: Self.taskTitle(in: body)
        )
    }

    /// The push's title names the task in every language: "W2701 is ready for
    /// review".
    private static func identifier(in title: String) -> String? {
        title.firstMatch(of: /[A-Z]+[0-9]+|#[0-9]+/).map { String($0.output) }
    }

    /// The first line of the push's text, which is the task's title unless the
    /// Organization hides it. The lines after it count criteria and findings,
    /// so a first line with a number in it may be one of those and is left out.
    private static func taskTitle(in body: String) -> String? {
        guard let line = body.split(separator: "\n").first, line.contains(where: \.isNumber) == false else { return nil }

        return String(line)
    }
}

extension ReviewReply: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "ReviewReply(redacted)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: []) }
}
