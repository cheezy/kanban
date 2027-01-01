import Foundation
import StrideKit

/// Sign out of this device (design 6.12): clears the push token on the
/// server, revokes the device, then has iOS drop the push token and wipes
/// the cache, the kept review notes and the Keychain. The local steps run
/// even when the server calls fail or the device is offline, so nothing of
/// the person stays on the device and no push the server still sends is
/// shown; a device the server still holds can be signed out from the web's
/// device list.
struct DeviceSignOut: Sendable {
    let api: (any StrideAPI)?
    let push: PushRegistration?
    /// iOS's side of the push token.
    let authorizer: (any PushAuthorizing)?
    let cache: Cache?
    let store: (any SignInStoring)?
    /// The notes typed on review notifications that were not sent, which go
    /// with their notices.
    var keptNotes: KeptReviewNotes? = nil

    /// Runs every step and returns whether the Keychain was cleared, which
    /// signs the app out. `online` false skips the server calls, which would
    /// only wait for a timeout.
    func run(online: Bool) async -> Bool {
        if online {
            // Before the revoke, while the device's token still works.
            _ = await push?.unregister()
            if let api { _ = try? await api.signOutCurrentDevice() }
        } else {
            await push?.forget()
        }
        // Whatever the server answered, or with no answer at all.
        await authorizer?.unregisterForRemoteNotifications()
        try? await cache?.wipe()
        await keptNotes?.forget()
        guard let store else { return false }

        do {
            try await store.clear()
            return true
        } catch {
            return false
        }
    }
}
