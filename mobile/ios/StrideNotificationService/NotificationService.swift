import os
import StrideKit
import UserNotifications
import WidgetKit

/// Gives each push its event's category, whose actions open the app or, on a
/// review, also take a note, sets the icon's badge to the decisions count and
/// reloads the widget (design sections 6.13 and 7.8). It notes on a review who
/// was signed in, and never calls the server: the app sends the note. It shows
/// the server's title and body as they came and adds no text of its own
/// (section 9.4). Never log a push.
final class NotificationService: UNNotificationServiceExtension {
    /// The push being delivered, kept so `serviceExtensionTimeWillExpire`
    /// can still deliver it.
    private let pending = OSAllocatedUnfairLock<PendingDelivery?>(initialState: nil)

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        let delivery = PendingDelivery(original: request.content, handler: contentHandler)
        pending.withLock { $0 = delivery }

        delivery.finish(with: NotificationPayload.deliver(request.content, signIn: Self.signInID()) {
            WidgetCenter.shared.reloadAllTimelines()
        })
    }

    /// Who is signed in, read from the shared Keychain. Nil when nobody is, and
    /// before the device is first unlocked; the review then takes no reply.
    private static func signInID() -> String? {
        AppGroup(bundle: .main).flatMap { AuthStore(group: $0) }.flatMap { try? $0.signInID() }
    }

    /// The work above is synchronous, so iOS should never reach its time
    /// limit; if it does, the push is delivered as the server sent it.
    override func serviceExtensionTimeWillExpire() {
        pending.withLock { $0 }?.expire()
    }
}
