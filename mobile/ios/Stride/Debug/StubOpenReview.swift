#if DEBUG
/// The review a debug build that signs in through the stub opens on the
/// Review tab once signed in, chosen with `-StrideStubOpenReview` followed by
/// `review` or `changes`, so a UI test starts on the review instead of
/// tapping the tab and the queue's first row (W3013). Both open the queue's
/// first review, 4812, which a phone pushes over the queue and an iPad shows
/// in the workspace beside it; `changes` also opens its Request changes sheet
/// once the review has loaded.
enum StubOpenReview: String, CaseIterable {
    case review
    case changes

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
    var opensRequestChanges: Bool { self == .changes }
}
#endif
