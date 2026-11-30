import Foundation

@testable import StrideKit

/// Answers the widget's read of the cached decisions with a fixed result.
struct FixedDecisionsReader: DecisionsReading {
    let result: Result<Cached<Components.Schemas.DecisionList>?, CacheError>

    /// The list, as the app cached it at `fetchedAt`.
    init(_ list: Components.Schemas.DecisionList, fetchedAt: Date) {
        result = .success(Cached(value: list, fetchedAt: fetchedAt))
    }

    init(result: Result<Cached<Components.Schemas.DecisionList>?, CacheError>) {
        self.result = result
    }

    func decisions() async throws(CacheError) -> Cached<Components.Schemas.DecisionList>? {
        try result.get()
    }
}
