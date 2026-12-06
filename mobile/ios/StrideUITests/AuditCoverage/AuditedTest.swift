import Foundation

/// A UI test, by its suite and its method.
struct AuditedTest: Hashable, Sendable, CustomStringConvertible {
    let suite: String
    let method: String

    init(_ suite: String, _ method: String) {
        self.suite = suite
        self.method = method
    }

    var description: String { "\(suite)/\(method)" }
}
