import StrideKit
import UIKit
import UserNotifications

/// Registers the notification categories at launch, receives the device's
/// push token from iOS, handing it to the app's `PushRegistration`, which
/// sends it to the server when it has changed, hands each notification the
/// person opens to the app's `RouteInbox`, and each note they type on a review
/// to `NotificationReply`. Never log, print or show the token, a push or a
/// note.
final class StrideAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// One category per event type, each with an action that opens the app:
    /// Open review on a review, Open on every other event; and one for a review
    /// that also takes a note, with Request changes. They are in the app's
    /// language, or `locale`'s when one is given. None can approve (design
    /// section 6.13).
    static func notificationCategories(in locale: Locale? = nil) -> Set<UNNotificationCategory> {
        NotificationCategories.all(
            titles: .init(
                openReview: LocalizedStringResource.notifyActionOpenReview.resolved(in: locale),
                open: LocalizedStringResource.notifyActionOpen.resolved(in: locale),
                requestChanges: LocalizedStringResource.reviewRequestChanges.resolved(in: locale),
                send: LocalizedStringResource.nowReplySend.resolved(in: locale),
                placeholder: LocalizedStringResource.reviewChangesField.resolved(in: locale)
            )
        )
    }

    /// Where the categories go at launch. A test sets a recorder, since the
    /// system keeps the categories of an earlier launch.
    var registerCategories: (Set<UNNotificationCategory>) -> Void = {
        UNUserNotificationCenter.current().setNotificationCategories($0)
    }

    /// Where an opened notification's route goes. A test sets a recorder
    /// and calls `opened(action:userInfo:reply:completion:)`.
    var receiveRoute: @MainActor (Route) -> Void = { StrideApp.routes.receive($0) }

    /// Where a note typed on a review goes. It returns once the note was sent,
    /// or the person was told why not.
    var sendReply: @MainActor (ReviewReply) async -> Void = { await StrideApp.replies?.send($0) }

    /// Registered before sign-in, since a category needs no permission, so a
    /// push that arrives later finds its action. The delegate is set here,
    /// before launch ends, so a tap that launched the app reaches it.
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        registerCategories(Self.notificationCategories())
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// While the app is on screen iOS shows only the app's own notices, about a
    /// note that was not sent: the screen already shows what a push is about.
    ///
    /// Never the `async` form of this method either (D606).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(Self.presentation(of: notification.request.identifier))
    }

    /// How a notification shows over the app. Internal for tests.
    nonisolated static func presentation(of identifier: String) -> UNNotificationPresentationOptions {
        ReplyNotice.isNotice(identifier) ? [.banner, .list, .sound] : []
    }

    /// A tap on the banner and its Open action both open the push's screen;
    /// dismissing it opens nothing. A note typed on a review is sent without
    /// opening the app, which iOS starts in the background when it is closed.
    ///
    /// Never the `async` form of this method: Swift then calls iOS's handler
    /// from a background thread, where UIKit raises an exception, and the tap
    /// closes the app instead of opening it (D606).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let content = response.notification.request.content
        opened(
            action: response.actionIdentifier,
            userInfo: content.userInfo,
            reply: ReviewReply(
                action: response.actionIdentifier,
                text: (response as? UNTextInputNotificationResponse)?.userText,
                userInfo: content.userInfo,
                title: content.title,
                body: content.body
            ),
            completion: completionHandler
        )
    }

    /// Hands a typed note to `sendReply` and waits for it, or an opened
    /// notification's route to `receiveRoute`, or nothing for an action that
    /// opens nothing, and then calls `completion` once, all on the main thread
    /// whichever thread this is called on. A route waits for neither the server
    /// nor a sign-in here: it does that in `RouteInbox`. iOS can suspend the app
    /// once `completion` is called, so a note is sent before it.
    /// Internal for tests, which pass it any action and push.
    nonisolated func opened(
        action: String,
        userInfo: [AnyHashable: Any],
        reply: ReviewReply? = nil,
        completion: @escaping @Sendable () -> Void
    ) {
        let route = Self.route(for: action, userInfo: userInfo)

        Task { @MainActor in
            if let reply {
                await sendReply(reply)
            } else if let route {
                receiveRoute(route)
            }
            completion()
        }
    }

    /// The route of an opened notification, or nil for an action that opens
    /// nothing. Request changes is offered only on a push that can be answered;
    /// should one arrive that cannot, its text is dropped and the review opens
    /// when the person next opens the app. Internal for tests.
    nonisolated static func route(for action: String, userInfo: [AnyHashable: Any]) -> Route? {
        switch action {
        case UNNotificationDefaultActionIdentifier, NotificationCategories.openAction, NotificationCategories.replyAction:
            ReplyNotice.route(userInfo)
        default:
            nil
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard let push = StrideApp.push else { return }

        Task { await push.register(token: deviceToken) }
    }

    /// Without a token nothing is sent; the next launch or return to the
    /// front asks again.
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {}
}
