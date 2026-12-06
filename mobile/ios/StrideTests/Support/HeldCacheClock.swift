import Foundation
import os

/// A clock for `Cache` that, once armed, holds its next read until the test
/// releases it. The cache reads its clock inside `store`, so a test can hold
/// the cache's actor in the middle of a store and order a race around it
/// without a sleep.
final class HeldCacheClock: Sendable {
    let date: Date
    private let armed = OSAllocatedUnfairLock(initialState: false)
    private let holding = OSAllocatedUnfairLock(initialState: false)
    private let gate = DispatchSemaphore(value: 0)

    init(date: Date) {
        self.date = date
    }

    /// The next read holds.
    func arm() {
        armed.withLock { $0 = true }
    }

    /// A read has been held, and stays true after `release()`: the clock
    /// holds one read in a test.
    var isHolding: Bool {
        holding.withLock { $0 }
    }

    /// Lets the held read go.
    func release() {
        gate.signal()
    }

    /// The cache's clock: the date, after the held read is released.
    @Sendable func now() -> Date {
        let holds = armed.withLock { isArmed in
            defer { isArmed = false }
            return isArmed
        }
        if holds {
            holding.withLock { $0 = true }
            gate.wait()
        }
        return date
    }
}
