import Foundation

@testable import Stride
@testable import StrideKit

/// Reviews kept in a cache with one diff file each, for the tests of what
/// drops them once a review is decided.
enum CachedReviews {
    /// The key of the one diff file `store(_:in:)` keeps for the task.
    static func file(_ taskID: Int) -> CacheKey<Components.Schemas.ReviewFileDiff> {
        .reviewFile(taskID: taskID, index: 0, filesVersion: "v1")
    }

    /// Stores the fixture's review and its first file under each task id.
    static func store(_ taskIDs: [Int], in cache: Cache) async throws {
        let api = FixtureAPI().client
        let review = try await api.getMyReview(path: .init(taskId: 4812)).ok.body.json.data
        let diff = try await api.getMyReviewFile(path: .init(taskId: 4812, index: 0)).ok.body.json.data
        for taskID in taskIDs {
            try await cache.store(review, for: .review(taskID: taskID), since: cache.epoch)
            try await cache.store(diff, for: file(taskID), since: cache.epoch)
        }
    }

    /// A cache whose store can never be opened, so every read, store and
    /// forget fails.
    static func failing(at url: URL) -> Cache {
        Cache(container: url, protect: { _, _ in throw CocoaError(.fileWriteNoPermission) })
    }
}
