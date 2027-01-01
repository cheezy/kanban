import UIKit

/// Time iOS gives the app to finish one piece of work while it is in the
/// background, as it is when the person replies to a notification.
@MainActor
struct BackgroundTime {
    /// Asks for the time and hears when it is about to run out. A test gives
    /// its own, since a simulator hardly ever runs out.
    var begin: @MainActor (_ expires: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    var end: @MainActor (UIBackgroundTaskIdentifier) -> Void

    static var system: BackgroundTime {
        BackgroundTime(
            begin: { UIApplication.shared.beginBackgroundTask(expirationHandler: $0) },
            end: { UIApplication.shared.endBackgroundTask($0) }
        )
    }

    /// Runs `work` and hands its answer to `then`, or nil as soon as the time
    /// runs out, when the work is cancelled and whatever it still answers is
    /// ignored. The time is given back once `then` is done. Work runs even when
    /// iOS grants no extra time, for as long as the app is awake.
    func run<Answer: Sendable>(
        _ work: @escaping @MainActor () async -> Answer,
        then: @MainActor (Answer?) async -> Void
    ) async {
        // The first of the two to arrive is the answer.
        let (answers, continuation) = AsyncStream.makeStream(of: Answer?.self, bufferingPolicy: .bufferingOldest(1))
        let working = Task {
            continuation.yield(await work())
            continuation.finish()
        }
        let identifier = begin {
            continuation.yield(nil)
            continuation.finish()
            working.cancel()
        }

        var first: Answer?
        for await answer in answers {
            first = answer
            break
        }
        await then(first)
        if identifier != .invalid { end(identifier) }
    }
}
