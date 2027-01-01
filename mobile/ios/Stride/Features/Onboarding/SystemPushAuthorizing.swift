import UIKit
import UserNotifications

/// The device's own permission prompt and push token.
struct SystemPushAuthorizing: PushAuthorizing {
    func requestAuthorization() async -> PushPermission {
        // What iOS holds afterwards is the answer, whatever the call says: a
        // failure leaves it never asked, and the person can try again.
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        return await permission()
    }

    func permission() async -> PushPermission {
        PushPermission(await UNUserNotificationCenter.current().notificationSettings().authorizationStatus)
    }

    func registerForRemoteNotifications() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    func unregisterForRemoteNotifications() {
        UIApplication.shared.unregisterForRemoteNotifications()
    }
}
