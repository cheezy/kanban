import Foundation

@testable import Stride
@testable import StrideKit

/// The fixture servers the screen drawings load from. Each answers the same
/// however often it is asked: a drawn screen's own task asks again once the
/// test next suspends, after that screen's drawings.
@MainActor
enum ScreenFixtures {
    /// A connection that is up, whatever the simulator's network says, so no
    /// offline banner can come between two drawings of a screen.
    static var online: Connectivity {
        ConnectivitySwitch(online: true).connectivity
    }

    /// The fixtures as they are.
    static var api: any StrideAPI {
        FixtureAPI().client
    }

    /// A server that holds every request until the task that asked is
    /// cancelled, and answers from the fixtures then. A screen built on it
    /// without loading is still loading when it is drawn, and whatever its
    /// own task asks after the drawings waits here.
    static func held() -> any StrideAPI {
        holding { _ in true }
    }

    /// The fixtures, with the operations `isHeld` picks held as `held()`
    /// holds them all, such as a board's column while its boards answer.
    static func holding(_ isHeld: @escaping @Sendable (_ operationID: String) -> Bool) -> any StrideAPI {
        let gate = RequestGate()

        return FixtureAPI(hold: { operation in
            if isHeld(operation) { await gate.wait() }
        }).client
    }

    /// The fixtures with `replacements` in place of those operations' answers.
    static func replacing(_ replacements: [String: Data]) -> any StrideAPI {
        FixtureAPI(replacing: replacements).client
    }

    /// The fixtures with `body` as one operation's answer, such as an empty list.
    static func answering(_ operation: String, _ body: String) -> any StrideAPI {
        replacing([operation: Data(body.utf8)])
    }

    /// A server that answers `operation` with a 404, as for a thing that went.
    static func gone(_ operation: String, error: String = "Not Found") -> any StrideAPI {
        FixtureAPI(
            replacing: [operation: Data(#"{"error": "\#(error)"}"#.utf8)],
            statuses: [operation: 404]
        ).client
    }

    /// A server those operations never reach, as on a device that is offline
    /// with nothing saved.
    static func unreachable(_ operations: String...) -> any StrideAPI {
        FixtureAPI(unreachable: Set(operations)).client
    }
}
