import Foundation

/// The tests that audit one screen: on a fresh launch in each appearance,
/// and in German at the largest text.
struct ScreenAudit: Sendable {
    let screen: AuditedScreen
    let bothAppearances: AuditedTest
    let largestGerman: AuditedTest
}
