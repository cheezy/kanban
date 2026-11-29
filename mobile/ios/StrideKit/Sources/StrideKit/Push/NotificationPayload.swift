import Foundation
import UserNotifications

/// The structured fields of a push that the notification service extension
/// acts on: its event type and the decisions count iOS shows on the icon.
/// It reads nothing else, and never the title or body, so the extension adds
/// no text the server did not send (design section 9.4).
public struct NotificationPayload: Equatable, Sendable {
    /// The event type, or nil when the push names none or one this build
    /// does not know.
    public let kind: NotificationKind?
    /// The decisions count from `aps.badge`, or nil when the push carries
    /// none. Zero clears the icon's badge.
    public let badge: Int?

    /// Reads a push's `userInfo`: `kind` beside `aps`, and the count in
    /// `aps.badge`. A count that is not a whole number of zero or more is
    /// read as missing.
    public init(userInfo: [AnyHashable: Any]) {
        kind = (userInfo["kind"] as? String).flatMap(NotificationKind.init(rawValue:))
        badge = Self.count(in: (userInfo["aps"] as? [String: Any])?["badge"])
    }

    /// Gives the notification its event's category and the payload's count,
    /// and leaves everything else as the server sent it. An unknown event
    /// keeps the system's default category, and a missing count leaves the
    /// badge as it is.
    public func apply(to content: UNMutableNotificationContent) {
        if let kind { content.categoryIdentifier = kind.rawValue }
        if let badge { content.badge = NSNumber(value: badge) }
    }

    /// What the notification service extension delivers for a push: a copy
    /// of the server's content with its category and badge. It first asks
    /// for the widget's timelines to be reloaded, since every push can
    /// change what is waiting (design section 7.8). The work is synchronous,
    /// so it finishes long before the extension's time limit.
    public static func deliver(_ content: UNNotificationContent, reloadWidgets: () -> Void) -> UNNotificationContent {
        reloadWidgets()
        guard let copy = content.mutableCopy() as? UNMutableNotificationContent else { return content }

        NotificationPayload(userInfo: content.userInfo).apply(to: copy)
        return copy
    }

    /// A JSON number bridges to `NSNumber`, and a JSON `true` would read as
    /// one, so a Boolean is refused before the number is taken.
    private static func count(in value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }

        let count = number.intValue
        return count >= 0 && number.doubleValue == Double(count) ? count : nil
    }
}
