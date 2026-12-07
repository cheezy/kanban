#if DEBUG
import Foundation
import StrideKit

/// A debug build that signs in through the stub and is started with
/// `-StrideStubReviewWorkspace large` answers every review as a large change
/// the server lets this device approve (`FixtureAPI.largeReviewOnTablet`), as
/// it answers a tablet, with `-StrideStubReviewWorkspace empty` has no
/// review waiting, and with `-StrideStubReviewWorkspace last` has one review
/// waiting until it is decided (`StubLastReviewQueue`), so the iPad
/// workspace's states can be seen and tested.
enum StubReviewWorkspace: String, CaseIterable {
    case large
    case empty
    case last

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
        case .last: [:]
        }
    }

    /// The stand-in queue `arguments` asks for, or nil.
    static func lastReviewQueue(arguments: [String]) -> StubLastReviewQueue? {
        Self(arguments: arguments) == .last ? StubLastReviewQueue() : nil
    }

    /// The fixtures' replacements for `arguments`, or none.
    static func replacements(arguments: [String]) -> [String: Data] {
        Self(arguments: arguments)?.replacements ?? [:]
    }
}
#endif
