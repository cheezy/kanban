import os

/// Takes one decision for each review, as the server does: a request with the
/// key that decided it gets the same answer again, and another is told the
/// review is decided. The first answer is lost on its way back.
final class DecidingServer: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (decisions: [String](), answersLost: 0))

    /// The keys that decided a review, in order.
    var decisions: [String] { state.withLock { $0.decisions } }

    func losesTheAnswer(to key: String?) -> Bool {
        state.withLock { state in
            guard let key, state.answersLost == 0 else { return false }

            state.decisions.append(key)
            state.answersLost += 1
            return true
        }
    }

    /// Nil for the fixture's own answer.
    func status(of key: String?) -> Int? {
        state.withLock { $0.decisions.contains(key ?? "") ? nil : 409 }
    }
}
