import Foundation
import Testing
import UserNotifications

@testable import StrideKit

@Suite(.timeLimit(.minutes(1)))
struct NotificationPayloadTests {
    private static let titles = NotificationCategories.ActionTitles(openReview: "Open review", open: "Open")

    /// The server's content for a push of `kind` with `aps.badge` set to
    /// `badge`, a title and a body, as `Kanban.Push.APNs` builds it.
    private static func content(kind: String?, badge: Any?, title: String = "W2701 is ready for review",
                                body: String = "Add seat count") -> UNMutableNotificationContent {
        var aps: [String: Any] = ["alert": ["title": title, "body": body], "mutable-content": 1]
        aps["badge"] = badge

        var userInfo: [String: Any] = ["aps": aps, "route": "now", "task_id": "42"]
        userInfo["kind"] = kind

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = userInfo
        return content
    }

    /// Delivers `content` as the extension does, counting the widget reloads.
    private static func deliver(_ content: UNNotificationContent) -> (UNNotificationContent, Int) {
        var reloads = 0
        let delivered = NotificationPayload.deliver(content) { reloads += 1 }
        return (delivered, reloads)
    }

    @Test("every event type has a category with Open only", arguments: NotificationKind.allCases)
    func categoryWithOpenOnly(kind: NotificationKind) throws {
        let categories = NotificationCategories.all(titles: Self.titles)
        let category = try #require(categories.first { $0.identifier == kind.rawValue })
        let action = try #require(category.actions.first)

        #expect(category.actions.count == 1)
        #expect(action.identifier == NotificationCategories.openAction)
        #expect(action.options == [.foreground])
        #expect((action is UNTextInputNotificationAction) == false)
        #expect(action.title == (kind == .reviewRequested ? "Open review" : "Open"))
        #expect(category.intentIdentifiers.isEmpty)
        #expect(category.options.isEmpty)
    }

    @Test("each event type has its own category and none can approve")
    func oneCategoryPerEvent() {
        let categories = NotificationCategories.all(titles: Self.titles)
        let actions = Set(categories.flatMap { $0.actions.map(\.identifier) })

        #expect(Set(categories.map(\.identifier)) == Set(NotificationKind.allCases.map(\.rawValue)))
        #expect(categories.count == 12)
        #expect(actions == [NotificationCategories.openAction])
    }

    @Test("the kinds are the server's event types", arguments: [
        (NotificationKind.reviewRequested, "review_requested"), (.taskUnclaimed, "task_unclaimed"),
        (.claimExpired, "claim_expired"), (.afterGoalFailed, "after_goal_failed"),
        (.taskReviewed, "task_reviewed"), (.goalCompleted, "goal_completed"),
        (.targetStatusChanged, "target_status_changed"), (.mentioned, "mentioned"),
        (.agentWaiting, "agent_waiting"), (.agentHookFailed, "agent_hook_failed"),
        (.agentSilent, "agent_silent"), (.quietHoursSummary, "quiet_hours_summary"),
    ])
    func kindsMatchTheServer(kind: NotificationKind, raw: String) {
        #expect(kind.rawValue == raw)
    }

    @Test("both kinds are read", arguments: ["agent_hook_failed", "agent_silent"])
    func bothKindsAreRead(kind: String) {
        let content = Self.content(kind: kind, badge: 3)
        let (delivered, reloads) = Self.deliver(content)

        #expect(NotificationPayload(userInfo: content.userInfo).kind?.rawValue == kind)
        #expect(delivered.categoryIdentifier == kind)
        #expect(delivered.badge == NSNumber(value: 3))
        #expect(reloads == 1)
    }

    @Test("the badge comes from the payload count", arguments: [0, 3, 12])
    func badgeFromCount(count: Int) {
        let (delivered, reloads) = Self.deliver(Self.content(kind: "review_requested", badge: count))

        #expect(delivered.badge == NSNumber(value: count))
        #expect(delivered.categoryIdentifier == "review_requested")
        #expect(reloads == 1)
    }

    @Test("an unknown event type keeps the system default", arguments: ["approve", "", "Review_Requested"])
    func unknownKind(kind: String) {
        let (delivered, reloads) = Self.deliver(Self.content(kind: kind, badge: 2))

        #expect(delivered.categoryIdentifier == "")
        #expect(delivered.badge == NSNumber(value: 2))
        #expect(reloads == 1)
    }

    @Test("a push without a kind keeps the system default")
    func missingKind() {
        let (delivered, reloads) = Self.deliver(Self.content(kind: nil, badge: 2))

        #expect(delivered.categoryIdentifier == "")
        #expect(delivered.badge == NSNumber(value: 2))
        #expect(reloads == 1)
    }

    /// Counts the server never sends, which the extension reads as missing.
    enum NoCount: CaseIterable, Sendable {
        case missing, text, negative, fraction, boolean

        var badge: Any? {
            switch self {
            case .missing: nil
            case .text: "3"
            case .negative: -1
            case .fraction: 2.5
            case .boolean: true
            }
        }
    }

    @Test("a missing count leaves the badge alone", arguments: NoCount.allCases)
    func missingCount(count: NoCount) {
        let content = Self.content(kind: "task_reviewed", badge: count.badge)
        content.badge = 5

        let (delivered, reloads) = Self.deliver(content)

        #expect(delivered.badge == NSNumber(value: 5))
        #expect(NotificationPayload(userInfo: content.userInfo).badge == nil)
        #expect(delivered.categoryIdentifier == "task_reviewed")
        #expect(reloads == 1)
    }

    @Test("the title and body stay as the server sent them, titles hidden or not", arguments: [
        ("W2701 is ready for review", "Add seat count"), ("W2701 is ready for review", ""), ("", ""),
    ])
    func textUnchanged(title: String, body: String) {
        let (delivered, _) = Self.deliver(Self.content(kind: "review_requested", badge: 1, title: title, body: body))

        #expect(delivered.title == title)
        #expect(delivered.body == body)
        #expect(delivered.subtitle == "")
        #expect(delivered.attachments.isEmpty)
    }

    @Test("the quiet-hours summary gets its category and its count")
    func quietHoursSummary() {
        let content = Self.content(kind: "quiet_hours_summary", badge: 4, title: "4 decisions are waiting", body: "")

        let (delivered, reloads) = Self.deliver(content)

        #expect(delivered.categoryIdentifier == "quiet_hours_summary")
        #expect(delivered.badge == NSNumber(value: 4))
        #expect(delivered.title == "4 decisions are waiting")
        #expect(reloads == 1)
    }

    @Test("the payload reads the kind and the count")
    func readsThePayload() {
        let payload = NotificationPayload(userInfo: ["kind": "claim_expired", "aps": ["badge": 7]])

        #expect(payload.kind == .claimExpired)
        #expect(payload.badge == 7)
    }
}
