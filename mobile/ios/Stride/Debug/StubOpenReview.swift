#if DEBUG
import Foundation

/// The review a debug build that signs in through the stub opens on the
/// Review tab once signed in, chosen with `-StrideStubOpenReview` followed by
/// `review`, `changes` or `kept`, so a UI test starts on the review instead of
/// tapping the tab and the queue's first row (W3013). Each opens the queue's
/// first review, 4812, which a phone pushes over the queue and an iPad shows
/// in the workspace beside it; `changes` also opens its Request changes sheet
/// once the review has loaded, and `kept` opens that sheet with a note that was
/// typed on the review's notification and not sent, as its notice does.
enum StubOpenReview: String, CaseIterable {
    case review
    case changes
    case kept

    nonisolated static let argument = "-StrideStubOpenReview"

    /// The first review in the `listMyReviews` fixture.
    nonisolated static let taskID = 4812

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// Whether the review opens with its Request changes sheet.
    var opensRequestChanges: Bool { self != .review }

    /// The notes the stub keeps, in memory only, with the made-up one `kept`
    /// starts with.
    @MainActor
    func keptNotes() -> KeptReviewNotes {
        let notes = KeptReviewNotes(file: nil, signInID: { Self.signIn })
        if self == .kept {
            notes.keep(
                KeptReviewNote(
                    signIn: Self.signIn,
                    taskID: Self.taskID,
                    requestedAt: Date(timeIntervalSince1970: 0),
                    text: "Please add a test for the empty cart.",
                    key: "stub-reply"
                )
            )
        }
        return notes
    }

    private nonisolated static let signIn = "stub"
}
#endif
