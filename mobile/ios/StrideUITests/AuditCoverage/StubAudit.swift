import Foundation

/// A stub state, as its launch arguments name it (`-StrideStubGoal rug`, or
/// a flag alone), and the test that launches with it and audits it. A state
/// that is its stub's default is reached by the flag alone, with its value,
/// or, for one the stub sign-in falls back to such as
/// `-StrideStubApproval match`, with no flag at all; any of those counts.
struct StubAudit: Sendable {
    let state: String
    let test: AuditedTest
}
