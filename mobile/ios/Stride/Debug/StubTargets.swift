#if DEBUG
import Foundation
import StrideKit

/// The Targets list a debug build that signs in through the stub shows on
/// the Agents tab. `-StrideStubTargets closed` answers it with the fixture's
/// second target closed to the person (`can_open` false,
/// `FixtureAPI.targetsWithOneClosed`), so a UI test reaches a row that does
/// not open, which the fixture's list never has; `archived` answers it with
/// that target archived (`FixtureAPI.targetsWithOneArchived`), so its row
/// shows the Archived pill.
nonisolated enum StubTargets: String, CaseIterable {
    case closed
    case archived

    static let argument = "-StrideStubTargets"

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// The fixtures' replacement: the list with one target closed or
    /// archived.
    var replacements: [String: Data] {
        switch self {
        case .closed:
            (try? FixtureAPI.targetsWithOneClosed) ?? [:]
        case .archived:
            (try? FixtureAPI.targetsWithOneArchived) ?? [:]
        }
    }
}
#endif
