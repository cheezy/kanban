import UserNotifications

/// Shows the app's own notices about replies that were not sent, and takes them
/// away.
struct ReplyNotices: Sendable {
    /// Returns once iOS has the notice, so the app can be suspended after it.
    var post: @Sendable (ReplyNotice) async -> Void
    /// Takes away the notice about one task, once it says nothing true any more.
    var withdraw: @Sendable (_ taskID: Int) -> Void
    /// Takes away every notice about a task, when the person signs out. The
    /// notice that the sign-in changed names no task's title and stays.
    var withdrawAll: @Sendable () async -> Void

    static let system = ReplyNotices(
        post: { notice in
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.subtitle = notice.subtitle ?? ""
            content.body = notice.body
            content.userInfo = notice.userInfo
            content.sound = .default
            // Without the permission iOS shows nothing, as it would no push.
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: notice.id, content: content, trigger: nil)
            )
        },
        withdraw: { taskID in
            let center = UNUserNotificationCenter.current()
            let ids = [ReplyNotice.id(taskID: taskID)]
            // Also one that iOS has and has not shown yet.
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        },
        withdrawAll: {
            let center = UNUserNotificationCenter.current()
            // The waiting ones first: one shown meanwhile is then among the
            // delivered.
            let waiting = await center.pendingNotificationRequests().map(\.identifier)
            center.removePendingNotificationRequests(withIdentifiers: withdrawnAtSignOut(waiting))
            let shown = await center.deliveredNotifications().map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: withdrawnAtSignOut(shown))
        }
    )

    /// The notices among `ids` that a sign-out takes away.
    static func withdrawnAtSignOut(_ ids: [String]) -> [String] {
        ids.filter { ReplyNotice.isNotice($0) && $0 != ReplyNotice.signInChangedID }
    }
}
