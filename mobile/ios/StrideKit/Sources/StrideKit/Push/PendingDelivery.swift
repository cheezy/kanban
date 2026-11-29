import os
import UserNotifications

/// One push on its way through the notification service extension: the
/// handler iOS gave it and the content the server sent. It calls the handler
/// exactly once, with the extension's content or, when iOS's time limit comes
/// first, with the server's content unchanged, so a push is never lost and
/// never delivered twice.
public final class PendingDelivery: Sendable {
    private struct State {
        let handler: (UNNotificationContent) -> Void
        let original: UNNotificationContent
    }

    /// Neither the handler nor the content is `Sendable`, and iOS may call
    /// `finish` and `expire` on different threads, so the lock holds them and
    /// hands them out once.
    private let state: OSAllocatedUnfairLock<State?>

    public init(original: UNNotificationContent, handler: @escaping (UNNotificationContent) -> Void) {
        state = OSAllocatedUnfairLock(uncheckedState: State(handler: handler, original: original))
    }

    /// Delivers `content`, unless the push was already delivered.
    public func finish(with content: UNNotificationContent) {
        take()?.handler(content)
    }

    /// Delivers the server's content as it came, unless the push was already
    /// delivered: iOS's time limit is near.
    public func expire() {
        guard let pending = take() else { return }

        pending.handler(pending.original)
    }

    private func take() -> State? {
        state.withLockUnchecked { state in
            defer { state = nil }
            return state
        }
    }
}
