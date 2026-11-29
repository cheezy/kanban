import UserNotifications

/// One notification category for each event type, each with a single action
/// that opens the app (design section 6.13 and the table in section 12). No notification can
/// approve: approving needs the review screen and Face ID, so no category
/// has an Approve, a text reply or any action that works in the background.
public enum NotificationCategories {
    /// The identifier of every category's one action. Opening the app from
    /// it is the same as tapping the notification.
    public static let openAction = "open"

    /// The action's two titles, which the app passes in from its string
    /// catalog, since StrideKit has no strings.
    public struct ActionTitles: Sendable {
        /// "Open review", on a review that is waiting.
        public let openReview: String
        /// "Open", on every other event.
        public let open: String

        public init(openReview: String, open: String) {
            self.openReview = openReview
            self.open = open
        }
    }

    /// The categories the app registers at launch, one per event type, each
    /// named by its event's `kind`. Each adds no text of its own: no hidden
    /// preview placeholder and no summary format.
    public static func all(titles: ActionTitles) -> Set<UNNotificationCategory> {
        Set(NotificationKind.allCases.map { category(for: $0, titles: titles) })
    }

    private static func category(for kind: NotificationKind, titles: ActionTitles) -> UNNotificationCategory {
        let title = kind == .reviewRequested ? titles.openReview : titles.open
        let open = UNNotificationAction(identifier: openAction, title: title, options: [.foreground])

        return UNNotificationCategory(identifier: kind.rawValue, actions: [open], intentIdentifiers: [], options: [])
    }
}
