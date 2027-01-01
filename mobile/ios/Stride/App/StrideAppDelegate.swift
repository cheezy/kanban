import StrideKit
import UIKit
import UserNotifications

/// Registers the notification categories at launch, receives the device's
/// push token from iOS, handing it to the app's `PushRegistration`, which
/// sends it to the server when it has changed, and hands each notification
/// the person opens to the app's `RouteInbox`. Never log, print or show the
/// token.
final class StrideAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// One category per event type, each with one action that opens the app:
    /// Open review on a review, Open on every other event, in the app's
    /// language, or `locale`'s when one is given. None can approve (design section 6.13).
    static func notificationCategories(in locale: Locale? = nil) -> Set<UNNotificationCategory> {
        NotificationCategories.all(
            titles: .init(
                openReview: text(.notifyActionOpenReview, in: locale),
                open: text(.notifyActionOpen, in: locale)
            )
        )
    }

    private static func text(_ resource: LocalizedStringResource, in locale: Locale?) -> String {
        var resource = resource
        if let locale { resource.locale = locale }
        return String(localized: resource)
    }

    /// Where the categories go at launch. A test sets a recorder, since the
    /// system keeps the categories of an earlier launch.
    var registerCategories: (Set<UNNotificationCategory>) -> Void = {
        UNUserNotificationCenter.current().setNotificationCategories($0)
    }

    /// Where an opened notification's route goes. A test sets a recorder
    /// and calls `opened(action:userInfo:completion:)`.
    var receiveRoute: @MainActor (Route) -> Void = { StrideApp.routes.receive($0) }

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

    /// A tap on the banner and its Open action both open the push's screen;
    /// dismissing it opens nothing.
    ///
    /// Never the `async` form of this method: Swift then calls iOS's handler
    /// from a background thread, where UIKit raises an exception, and the tap
    /// closes the app instead of opening it (D606).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        opened(
            action: response.actionIdentifier,
            userInfo: response.notification.request.content.userInfo,
            completion: completionHandler
        )
    }

    /// Hands an opened notification's route to `receiveRoute`, or nothing for
    /// an action that opens nothing, and then calls `completion` once, both on
    /// the main thread whichever thread this is called on. It waits for
    /// neither the server nor a sign-in: the route does that in `RouteInbox`.
    /// Internal for tests, which pass it any action and push.
    nonisolated func opened(
        action: String,
        userInfo: [AnyHashable: Any],
        completion: @escaping @Sendable () -> Void
    ) {
        let route = Self.route(for: action, userInfo: userInfo)

        Task { @MainActor in
            if let route { receiveRoute(route) }
            completion()
        }
    }

    /// The route of an opened notification, or nil for an action that opens
    /// nothing. Internal for tests.
    nonisolated static func route(for action: String, userInfo: [AnyHashable: Any]) -> Route? {
        guard action == UNNotificationDefaultActionIdentifier || action == NotificationCategories.openAction else {
            return nil
        }

        return Route(push: userInfo)
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard let push = StrideApp.push else { return }

        Task { await push.register(token: deviceToken) }
    }

    /// Without a token nothing is sent; the next launch or return to the
    /// front asks again.
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {}
}
