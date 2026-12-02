#if DEBUG
import Foundation
import StrideKit

/// The Targets list a debug build that signs in through the stub shows on
/// the Agents tab. `-StrideStubTargets closed` answers it with the fixture's
/// second target closed to the person (`can_open` false,
/// `FixtureAPI.targetsWithOneClosed`), so a UI test reaches a row that does
/// not open, which the fixture's list never has.
nonisolated enum StubTargets: String {
    case closed

    static let argument = "-StrideStubTargets"

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// The fixtures' replacement: the list with one target closed.
    var replacements: [String: Data] {
        switch self {
        case .closed:
            (try? FixtureAPI.targetsWithOneClosed) ?? [:]
        }
    }
}
#endif
