#if DEBUG
import Foundation

/// A link a debug build that signs in through the stub opens as if iOS had
/// handed it over, chosen with `-StrideStubOpenURL` followed by the address,
/// because a simulator cannot fetch the site file a universal link needs. It
/// goes through the same inbox, check and router as a real one.
enum StubOpenURL {
    nonisolated static let argument = "-StrideStubOpenURL"

    /// The address after the argument, or nil without one.
    static func url(arguments: [String]) -> URL? {
        guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1) else { return nil }

        return URL(string: arguments[index + 1])
    }
}
#endif
