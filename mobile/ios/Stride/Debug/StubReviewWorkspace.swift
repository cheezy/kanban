#if DEBUG
import Foundation
import StrideKit

/// A debug build that signs in through the stub and is started with
/// `-StrideStubReviewWorkspace large` answers every review as a large change
/// the server lets this device approve (`FixtureAPI.largeReviewOnTablet`), as
/// it answers a tablet, and with `-StrideStubReviewWorkspace empty` has no
/// review waiting, so the iPad workspace's states can be seen and tested.
enum StubReviewWorkspace: String, CaseIterable {
    case large
    case empty

    nonisolated static let argument = "-StrideStubReviewWorkspace"

    /// The state named after `argument`, or nil.
    init?(arguments: [String]) {
        guard let flag = arguments.firstIndex(of: Self.argument), arguments.indices.contains(flag + 1) else { return nil }

        self.init(rawValue: arguments[flag + 1])
    }

    /// The fixtures' replacements for this state.
    var replacements: [String: Data] {
        switch self {
        case .large: (try? FixtureAPI.largeReviewOnTablet) ?? [:]
        case .empty: FixtureAPI.emptyReviewQueue
        }
    }

    /// The fixtures' replacements for `arguments`, or none.
    static func replacements(arguments: [String]) -> [String: Data] {
        Self(arguments: arguments)?.replacements ?? [:]
    }
}
#endif
