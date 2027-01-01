import Foundation

@testable import Stride

extension KeptReviewNotes {
    /// Notes kept in memory for the sign-in "me", with one for review 4812 that
    /// went out with the key "kept-key".
    static func holding(
        requestedAt: Date = .distantPast,
        signInID: @escaping @MainActor () throws -> String? = { "me" },
        notices: RecordingReplyNotices? = nil
    ) -> KeptReviewNotes {
        let notes = KeptReviewNotes(file: nil, signInID: signInID, notices: notices?.notices)
        notes.keep(KeptReviewNote(signIn: "me", taskID: 4812, requestedAt: requestedAt, text: "Fix it.", key: "kept-key"))
        return notes
    }
}
