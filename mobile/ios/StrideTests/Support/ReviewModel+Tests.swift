import Foundation

@testable import Stride
@testable import StrideKit

extension ReviewModel {
    /// A review model with a Request changes presenter of its own, which
    /// nothing presents: a test reads the sheet through `changesSheet`. The
    /// app's own init asks for the presenter, so no screen builds a model
    /// whose sheet never shows (D492 review, W2974).
    convenience init(
        taskID: Int,
        api: (any StrideAPI)?,
        cache: Cache? = nil,
        connectivity: Connectivity = .system,
        now: @escaping @Sendable () -> Date = { .now },
        approvals: ApproveFlow? = nil,
        changes: RequestChangesFlow? = nil,
        keptNotes: KeptReviewNotes? = nil,
        pauseBeforeRetry: @escaping @Sendable () async -> Void = ReviewModel.tenSeconds
    ) {
        self.init(
            taskID: taskID,
            api: api,
            cache: cache,
            connectivity: connectivity,
            now: now,
            approvals: approvals,
            changes: changes,
            presenter: RequestChangesPresenter(),
            keptNotes: keptNotes,
            pauseBeforeRetry: pauseBeforeRetry
        )
    }
}
