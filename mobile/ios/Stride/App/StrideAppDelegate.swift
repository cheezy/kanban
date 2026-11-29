import StrideKit
import UIKit

/// Receives the device's push token from iOS and hands it to the app's
/// `PushRegistration`, which sends it to the server when it has changed.
/// Never log, print or show the token.
final class StrideAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard let push = StrideApp.push else { return }

        Task { await push.register(token: deviceToken) }
    }

    /// Without a token nothing is sent; the next launch asks again.
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {}
}
