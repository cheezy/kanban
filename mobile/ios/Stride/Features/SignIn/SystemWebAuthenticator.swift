import AuthenticationServices
import StrideKit
import SwiftUI

/// The system's secure browser window. It shares cookies with Safari, so a
/// company sign-in or a two-step check the person passed on the web carries over.
@MainActor
struct SystemWebAuthenticator: WebAuthenticating {
    let session: WebAuthenticationSession

    /// Waits on the claimed HTTPS callback from iOS 17.4, and on the app's
    /// scheme before it. A redirect this system cannot wait on fails at once
    /// rather than leave the person in a browser that never comes back.
    func authenticate(_ url: URL, redirect: OAuthRedirect) async throws(SignInError) -> URL {
        do {
            switch redirect {
            case .claimedHTTPS:
                guard #available(iOS 17.4, *), let host = redirect.host else { throw SignInError.failed }
                return try await session.authenticate(
                    using: url,
                    callback: .https(host: host, path: redirect.path),
                    preferredBrowserSession: .shared,
                    additionalHeaderFields: [:]
                )
            case .privateScheme:
                return try await session.authenticate(
                    using: url,
                    callbackURLScheme: redirect.scheme,
                    preferredBrowserSession: .shared
                )
            }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            throw .cancelled
        } catch {
            throw .failed
        }
    }
}
