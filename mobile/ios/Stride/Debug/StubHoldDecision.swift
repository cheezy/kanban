#if DEBUG
import StrideKit
import UIKit

/// A debug build that signs in through the stub and is started with
/// `-StrideStubHoldDecision` holds each request for changes on its way until
/// the device has turned on its side and back upright, so a UI test can
/// change the shell's layout while a decision is sending, as folding an
/// iPhone Duo does, and see it land as the shell changes back
/// (`FoldUITests`, W2974). The turns release it rather than a time, so the
/// test waits on what it does. The changes land while the upright turn
/// builds the shell again: a sheet the review screen presented then stayed
/// open over the decided review, which the shell's presenter fixed (D492).
/// A real fold turns nothing, so the stub never releases one; it is for the
/// turned phone and iPad of the UI tests only.
nonisolated enum StubHoldDecision {
    static let argument = "-StrideStubHoldDecision"

    /// The `hold` the stub's fixtures run before each answer: none without
    /// the argument; with it, a request for changes waits for the turns.
    static func hold(arguments: [String]) -> @Sendable (_ operationID: String) async -> Void {
        guard arguments.contains(argument) else { return { _ in } }

        return { operationID in
            guard operationID == Operations.RequestMyReviewChanges.id else { return }

            await waitForTurns()
        }
    }

    /// Returns once the device has lain on its side and come back upright.
    @MainActor
    private static func waitForTurns() async {
        let device = UIDevice.current
        device.beginGeneratingDeviceOrientationNotifications()
        defer { device.endGeneratingDeviceOrientationNotifications() }

        // The turn can come before the request reaches the hold, and its
        // notification would then be missed: start from where it lies.
        var seen = [device.orientation]
        for await _ in NotificationCenter.default.notifications(named: UIDevice.orientationDidChangeNotification) {
            seen.append(device.orientation)
            if turnedAndBack(seen) {
                return
            }
        }
    }

    /// Whether the orientations, oldest first, lie on a side and then come
    /// back upright; upside down neither turns nor returns.
    static func turnedAndBack(_ orientations: [UIDeviceOrientation]) -> Bool {
        guard let side = orientations.firstIndex(where: { $0 == .landscapeLeft || $0 == .landscapeRight }) else {
            return false
        }

        return orientations[side...].contains(.portrait)
    }
}
#endif
