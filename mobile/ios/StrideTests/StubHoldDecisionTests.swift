import os
import StrideKit
import Testing
import UIKit

@testable import Stride

/// Which requests the hold-decision stub keeps on their way: none without
/// its argument, and with it only a request for changes, until the device
/// turns on its side and back upright (W2974).
@MainActor
struct StubHoldDecisionTests {
    @Test("holds nothing without the argument", .timeLimit(.minutes(1)), arguments: [
        Operations.RequestMyReviewChanges.id,
        Operations.ApproveMyReview.id,
    ])
    func noArgument(operationID: String) async {
        let hold = StubHoldDecision.hold(arguments: ["-StrideStubSignIn", "allow"])

        // Awaited directly: a hold that wrongly waits fails the time limit.
        await hold(operationID)
    }

    @Test("with the argument, lets every other request go at once", .timeLimit(.minutes(1)))
    func otherOperation() async {
        let hold = StubHoldDecision.hold(arguments: ["-StrideStubSignIn", "allow", StubHoldDecision.argument])

        // Awaited directly: a hold that wrongly waits fails the time limit.
        await hold(Operations.ApproveMyReview.id)
    }

    @Test("with the argument, keeps a request for changes until the device turns", .timeLimit(.minutes(1)))
    func holdsChanges() async {
        let hold = StubHoldDecision.hold(arguments: [StubHoldDecision.argument])

        #expect(await landsWithinAHundredYields(hold, Operations.RequestMyReviewChanges.id) == false)
    }

    @Test("releases only once the device has lain on its side and come back upright", arguments: [
        ([UIDeviceOrientation.landscapeLeft, .portrait], true),
        ([.portrait, .landscapeRight, .faceUp, .portrait], true),
        ([.portrait, .landscapeRight], false),
        ([.portrait, .landscapeRight, .faceUp], false),
        ([.portrait, .faceUp, .portrait], false),
        ([.landscapeLeft, .portraitUpsideDown], false),
    ])
    func turnedAndBack(orientations: [UIDeviceOrientation], expected: Bool) {
        #expect(StubHoldDecision.turnedAndBack(orientations) == expected)
    }

    /// Whether the hold lets the request go within a hundred turns of the
    /// main actor; a held request is then cancelled, which ends its wait,
    /// so the test does not wait for its time limit. A slow thread pool
    /// can only make a request look held, so only the held case uses it.
    private func landsWithinAHundredYields(_ hold: @escaping @Sendable (String) async -> Void, _ operationID: String) async -> Bool {
        let landed = OSAllocatedUnfairLock(initialState: false)
        let request = Task {
            await hold(operationID)
            landed.withLock { $0 = true }
        }
        for _ in 0..<100 {
            await Task.yield()
        }
        let answer = landed.withLock { $0 }
        request.cancel()
        await request.value

        return answer
    }
}
