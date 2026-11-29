import StrideKit
import UIKit
import UserNotifications

/// Registers the notification categories at launch and receives the device's
/// push token from iOS, handing it to the app's `PushRegistration`, which
/// sends it to the server when it has changed. Never log, print or show the
/// token.
final class StrideAppDelegate: NSObject, UIApplicationDelegate {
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

    /// Registered before sign-in, since a category needs no permission, so a
    /// push that arrives later finds its action.
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        registerCategories(Self.notificationCategories())
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard let push = StrideApp.push else { return }

        Task { await push.register(token: deviceToken) }
    }

    /// Without a token nothing is sent; the next launch asks again.
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {}
}
