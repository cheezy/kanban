import UserNotifications

/// One notification category for each event type, each with an action that
/// opens the app (design section 6.13 and the table in section 12), and a
/// second one for reviews, which also takes a reply: Request changes, with a
/// text field, for a review whose push says which submission it is about.
///
/// No notification can approve: approving needs the review screen and Face ID,
/// so no category has an Approve. Request changes only sends work back, and iOS
/// asks for the device to be unlocked before it hands the reply over.
public enum NotificationCategories {
    /// The identifier of the action every category has. Opening the app from
    /// it is the same as tapping the notification.
    public static let openAction = "open"

    /// The identifier of the action that takes the note, without opening the
    /// app.
    public static let replyAction = "request_changes"

    /// The category of a review the person can reply to. The notification
    /// service extension gives it to a push that `PushedReview` can read.
    public static let replyCategory = "review_requested.reply"

    /// The actions' titles, which the app passes in from its string catalog,
    /// since StrideKit has no strings.
    public struct ActionTitles: Sendable {
        /// "Open review", on a review that is waiting.
        public let openReview: String
        /// "Open", on every other event.
        public let open: String
        /// "Request changes", on a review that takes a reply.
        public let requestChanges: String
        /// "Send", beside the reply's field.
        public let send: String
        /// "What needs to change", inside the empty field.
        public let placeholder: String

        public init(openReview: String, open: String, requestChanges: String, send: String, placeholder: String) {
            self.openReview = openReview
            self.open = open
            self.requestChanges = requestChanges
            self.send = send
            self.placeholder = placeholder
        }
    }

    /// The categories the app registers at launch: one per event type, each
    /// named by its event's `kind`, and the one for a review that takes a
    /// reply. Each adds no text of its own: no hidden preview placeholder and
    /// no summary format.
    public static func all(titles: ActionTitles) -> Set<UNNotificationCategory> {
        Set(NotificationKind.allCases.map { category(for: $0, titles: titles) } + [replyCategory(titles: titles)])
    }

    private static func category(for kind: NotificationKind, titles: ActionTitles) -> UNNotificationCategory {
        category(kind.rawValue, actions: [open(kind == .reviewRequested ? titles.openReview : titles.open)])
    }

    /// The reply comes first, as the design draws it. It asks to unlock and
    /// does not bring the app to the front.
    private static func replyCategory(titles: ActionTitles) -> UNNotificationCategory {
        let reply = UNTextInputNotificationAction(
            identifier: replyAction,
            title: titles.requestChanges,
            options: [.authenticationRequired],
            textInputButtonTitle: titles.send,
            textInputPlaceholder: titles.placeholder
        )

        return category(replyCategory, actions: [reply, open(titles.openReview)])
    }

    private static func open(_ title: String) -> UNNotificationAction {
        UNNotificationAction(identifier: openAction, title: title, options: [.foreground])
    }

    private static func category(_ identifier: String, actions: [UNNotificationAction]) -> UNNotificationCategory {
        UNNotificationCategory(identifier: identifier, actions: actions, intentIdentifiers: [], options: [])
    }
}
