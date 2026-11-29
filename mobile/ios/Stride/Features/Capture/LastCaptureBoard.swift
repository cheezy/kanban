import Foundation

/// The board the last task was saved to, so the next New task sheet opens on
/// it (design 6.11). The app keeps it in its defaults; tests, previews and
/// the stub sign-in keep it in memory. A sign-out forgets it, and a save that
/// set out before the sign-out is not remembered.
@MainActor
final class LastCaptureBoard {
    private static let key = "capture.lastBoardID"

    private let defaults: UserDefaults?
    private var memory: Int?
    /// Bumped by `forget()`.
    private(set) var epoch = 0

    /// Keeps the board in `defaults`, or only in memory when it is nil.
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
    }

    var boardID: Int? {
        if let defaults { return defaults.object(forKey: Self.key) as? Int }
        return memory
    }

    /// Remembers `boardID`, unless a sign-out came after `epoch`.
    func remember(_ boardID: Int, since epoch: Int) {
        guard epoch == self.epoch else { return }

        store(boardID)
    }

    func forget() {
        epoch += 1
        store(nil)
    }

    private func store(_ boardID: Int?) {
        if let defaults {
            defaults.set(boardID, forKey: Self.key)
        } else {
            memory = boardID
        }
    }
}
