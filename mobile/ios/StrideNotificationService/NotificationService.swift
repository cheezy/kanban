import os
import StrideKit
import UserNotifications
import WidgetKit

/// Gives each push its event's category, so its one action opens the app,
/// sets the icon's badge to the decisions count and reloads the widget
/// (design sections 6.13 and 7.8). It shows the server's title and body as
/// they came and adds no text of its own (section 9.4). Never log a push.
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

        delivery.finish(with: NotificationPayload.deliver(request.content) {
            WidgetCenter.shared.reloadAllTimelines()
        })
    }

    /// The work above is synchronous, so iOS should never reach its time
    /// limit; if it does, the push is delivered as the server sent it.
    override func serviceExtensionTimeWillExpire() {
        pending.withLock { $0 }?.expire()
    }
}
