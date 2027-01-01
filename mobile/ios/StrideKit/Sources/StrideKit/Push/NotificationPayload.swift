import Foundation
import UserNotifications

/// The structured fields of a push that the notification service extension
/// acts on: its event type and the decisions count iOS shows on the icon and,
/// for a review, the submission it names (`PushedReview`), which decides
/// whether it can be answered. It never reads the title or body, so the
/// extension adds no text the server did not send (design section 9.4).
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
    /// notes on a review which sign-in it was delivered under, and leaves
    /// everything else as the server sent it. An unknown event keeps the
    /// system's default category, and a missing count leaves the badge as it
    /// is.
    ///
    /// A review takes the category with a reply exactly when `PushedReview` can
    /// read it, sign-in included, so no reply is ever offered that the app
    /// could not send to the right submission for the right person.
    public func apply(to content: UNMutableNotificationContent, signIn: String?) {
        // Only this device names the sign-in: what a push says of it goes.
        content.userInfo[PushedReview.signInKey] = kind == .reviewRequested ? signIn : nil

        if let kind { content.categoryIdentifier = kind.rawValue }
        if PushedReview(userInfo: content.userInfo) != nil {
            content.categoryIdentifier = NotificationCategories.replyCategory
        }
        if let badge { content.badge = NSNumber(value: badge) }
    }

    /// What the notification service extension delivers for a push: a copy
    /// of the server's content with its category and badge, and on a review
    /// the sign-in it was delivered under (`AuthStore.signInID`, nil when there
    /// is none or it cannot be read). It first asks for the widget's timelines
    /// to be reloaded, since every push can change what is waiting (design
    /// section 7.8). The work is synchronous, so it finishes long before the
    /// extension's time limit.
    public static func deliver(
        _ content: UNNotificationContent,
        signIn: String?,
        reloadWidgets: () -> Void
    ) -> UNNotificationContent {
        reloadWidgets()
        guard let copy = content.mutableCopy() as? UNMutableNotificationContent else { return content }

        NotificationPayload(userInfo: content.userInfo).apply(to: copy, signIn: signIn)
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
