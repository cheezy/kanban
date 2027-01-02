#if DEBUG
import StrideKit
import UIKit
import os

/// The agents of a debug build that signs in through the stub and is started
/// with `-StrideStubAgents`: one in each state its pill can say
/// (`FixtureAPI.agentsInEveryLight`). The stub sign-in has no live channel,
/// so this stands in for `me:agents`: once the device lies on its side it
/// sends one update, in which the Active agent waits for the person in its
/// next step and the idle one runs a hook between tasks, and answers the list
/// with it from then on. The turn sends it rather than a time, so a UI test
/// waits on what it does.
nonisolated final class StubAgents: LiveUpdating {
    static let argument = "-StrideStubAgents"

    private let hasTurned = OSAllocatedUnfairLock(initialState: false)

    /// Nil without the argument.
    init?(arguments: [String]) {
        guard arguments.contains(Self.argument) else { return nil }
    }

    /// The body of `listMyAgents` now, and nil for every other operation.
    func answer(_ operationID: String) -> Data? {
        guard operationID == Operations.ListMyAgents.id else { return nil }

        return try? FixtureAPI.agentsInEveryLight(activeWaits: hasTurned.withLock { $0 })[operationID]
    }

    func updates(of topic: LiveTopic) async -> AsyncStream<LiveUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: LiveUpdate.self)
        guard topic == .agents else {
            continuation.finish()
            return stream
        }

        let turning = Task {
            await Self.waitForTurn()
            guard !Task.isCancelled else { return }

            hasTurned.withLock { $0 = true }
            let client = FixtureAPI(answering: answer).client
            guard let roster = try? await client.listMyAgents().ok.body.json.data else { return }

            continuation.yield(.agents(roster))
        }
        continuation.onTermination = { _ in turning.cancel() }
        return stream
    }

    /// Returns once the device lies on a side.
    @MainActor
    private static func waitForTurn() async {
        let device = UIDevice.current
        device.beginGeneratingDeviceOrientationNotifications()
        defer { device.endGeneratingDeviceOrientationNotifications() }

        if device.orientation.isLandscape { return }
        for await _ in NotificationCenter.default.notifications(named: UIDevice.orientationDidChangeNotification)
        where device.orientation.isLandscape {
            return
        }
    }
}
#endif
