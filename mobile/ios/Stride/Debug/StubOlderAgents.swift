#if DEBUG
import Foundation
import StrideKit

/// A debug build that signs in through the stub and is started with
/// `-StrideStubOlderAgents` answers the agents list with a busy agent, an idle
/// one and three not seen for a day, and a completed goal among its goals
/// (`FixtureAPI.agentsWithOlder`), so the line that opens those three and the
/// heading that counts only the open goals can be seen and tested.
enum StubOlderAgents {
    nonisolated static let argument = "-StrideStubOlderAgents"

    /// The fixtures' replacements for `arguments`: that list, or none.
    static func replacements(arguments: [String]) -> [String: Data] {
        guard arguments.contains(argument) else { return [:] }

        return (try? FixtureAPI.agentsWithOlder()) ?? [:]
    }
}
#endif
