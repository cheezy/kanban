import Foundation

/// A note the person typed on a review notification that has not reached the
/// server, kept so the Request changes sheet opens with it.
///
/// It prints as `KeptReviewNote(redacted)`: never log or show its text outside
/// the sheet.
struct KeptReviewNote: Codable, Equatable, Sendable {
    /// The sign-in it was typed under (`AuthStore.signInID`). It is never shown
    /// or sent under another.
    let signIn: String
    let taskID: Int
    /// The submission it was written about.
    let requestedAt: Date
    let text: String
    /// The idempotency key it was, or would have been, sent with.
    let key: String

    /// The key to send `notes` with, for the submission of `requestedAt`: the
    /// one this note went out with when nothing changed, so a note whose answer
    /// was lost is one decision however often it is sent. Nil when the text or
    /// the submission is another, which is a new request.
    func key(for notes: String, at requestedAt: Date?) -> String? {
        notes == text && requestedAt == self.requestedAt ? key : nil
    }

    /// The note as the person left it in the sheet. Another text needs another
    /// key, since the server takes one text for each.
    func edited(to text: String, newKey: () -> String = { UUID().uuidString }) -> KeptReviewNote {
        guard text != self.text else { return self }

        return KeptReviewNote(signIn: signIn, taskID: taskID, requestedAt: requestedAt, text: text, key: newKey())
    }
}

extension KeptReviewNote: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "KeptReviewNote(redacted)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: []) }
}
