import Foundation
import StrideKit

/// The steps of one web sign-in, which the Sign in screen and a new approval
/// key share: make the key, open the web's authorize page, trade the code once
/// and keep the pair with the key.
enum OAuthSignIn {
    @MainActor
    static func run(_ services: SignInServices, web: any WebAuthenticating) async throws(SignInError) {
        // Before the browser opens: the code lives 60 seconds, and a device
        // that cannot hold a key should not go through the web first.
        let key = try await services.keyMaker.makeKey()
        let attempt = OAuthAttempt(redirect: services.redirect)
        let callback = try await web.authenticate(
            attempt.authorizeURL(for: services.device),
            redirect: attempt.redirect
        )
        let code = try attempt.code(from: callback)
        let pair = try await OAuthFlow.exchange(
            code,
            of: attempt,
            device: services.device,
            approvalPublicKey: key.publicKey,
            using: services.api
        )
        do {
            try await services.store.save(pair, approvalKey: key)
        } catch {
            throw .failed
        }
        guard let zone = services.zone else { return }

        // Only once the tokens are kept: until then the device has its last
        // sign-in's, whose zone the memory holds. A new approval key signs in
        // under the shell, which can send a zone with those meanwhile, so
        // the zone is looked at again. The sign-in never waits for that.
        await zone.signedIn(sent: services.device.timeZone)
        Task { await zone.tell() }
    }
}
