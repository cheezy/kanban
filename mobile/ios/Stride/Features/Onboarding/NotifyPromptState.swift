import Foundation

/// Whether the person has answered the Turn on notifications prompt, which
/// shows once on this device (design 6.2). Turn on and Not now both answer
/// it, so the prompt never opens by itself again, and after Not now Settings
/// offers Turn on notifications (`NotificationAccess`). A sign-out keeps the
/// answer, since iOS keeps its own. The app keeps it in its defaults; tests,
/// previews and the stub sign-in keep it in memory.
@MainActor
final class NotifyPromptState {
    private static let key = "notify.promptAnswered"

    private let defaults: UserDefaults?
    private var memory: Bool

    /// Keeps the answer in `defaults`, or only in memory, starting at
    /// `answered`, when it is nil.
    init(defaults: UserDefaults? = nil, answered: Bool = false) {
        self.defaults = defaults
        memory = answered
    }

    var isAnswered: Bool {
        defaults?.bool(forKey: Self.key) ?? memory
    }

    func markAnswered() {
        if let defaults {
            defaults.set(true, forKey: Self.key)
        } else {
            memory = true
        }
    }
}
