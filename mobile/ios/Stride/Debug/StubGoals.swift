#if DEBUG
import Foundation
import StrideKit

/// The Goals list a debug build that signs in through the stub shows on the
/// Agents tab: each filter's own goals (`FixtureAPI.goalList`), three open
/// across two boards, one with a failed hook and one outside every target,
/// and one done. `-StrideStubGoals empty` makes every filter match nothing,
/// for the empty state.
nonisolated enum StubGoals: String, CaseIterable {
    case empty

    static let argument = "-StrideStubGoals"

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// The answer a request for the Goals list gets in place of the fixture's
    /// one goal: the list of the filter its query names, Open when it names
    /// none, as the API does.
    static func pathAnswer(arguments: [String]) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        let empty = StubGoals(arguments: arguments) == .empty
        let bodies = Operations.ListMyGoals.Input.Query.FilterPayload.allCases.reduce(into: [String: Data]()) { bodies, filter in
            bodies[filter.rawValue] = try? FixtureAPI.goalList(filter, empty: empty)
        }
        return { id, path in
            guard id == Operations.ListMyGoals.id else { return nil }

            let filter = URLComponents(string: path)?.queryItems?.first { $0.name == "filter" }?.value ?? "open"
            return bodies[filter].map { (200, $0) }
        }
    }
}
#endif
