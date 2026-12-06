#if DEBUG
import Foundation
import StrideKit

/// A debug build that signs in through the stub and is started with
/// `-StrideStubCapture` followed by `offline` or `refuse-title` shows the New
/// task sheet's states the fixtures never reach: the device offline, so Save
/// waits, or every save's title refused with the server's field error.
nonisolated enum StubCapture: String, CaseIterable {
    case offline
    case refuseTitle = "refuse-title"

    static let argument = "-StrideStubCapture"

    /// The field error the stub's refused title shows, the server's own for a
    /// title longer than 255 characters.
    static let titleError = "should be at most 255 character(s)"

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// The device's connection for `arguments`: always offline for `offline`.
    static func connectivity(arguments: [String]) -> Connectivity {
        StubCapture(arguments: arguments) == .offline ? .offline : .system
    }

    /// The answer a request gets in place of the fixtures', for `arguments`:
    /// a 422 with the title's field error to every save for `refuse-title`;
    /// otherwise none.
    static func pathAnswer(arguments: [String]) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        guard StubCapture(arguments: arguments) == .refuseTitle else { return { _, _ in nil } }

        let refusal = Data(#"{"errors": {"title": ["\#(titleError)"]}}"#.utf8)
        return { id, _ in id == Operations.CaptureMyTask.id ? (422, refusal) : nil }
    }
}
#endif
