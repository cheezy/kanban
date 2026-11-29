import os

@testable import StrideKit

/// A push token memory in memory that counts how often it was cleared, so a
/// test can wait for a sign-out to forget the token.
final class RecordingPushTokenMemory: PushTokenMemory {
    private let state = OSAllocatedUnfairLock(initialState: (digest: String?.none, cleared: 0))

    var cleared: Int { state.withLock { $0.cleared } }

    func digest() -> String? {
        state.withLock { $0.digest }
    }

    func record(_ digest: String?) {
        state.withLock { state in
            state.digest = digest
            if digest == nil { state.cleared += 1 }
        }
    }
}
