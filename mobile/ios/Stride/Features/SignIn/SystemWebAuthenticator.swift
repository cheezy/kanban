import AuthenticationServices
import StrideKit
import SwiftUI

/// The system's secure browser window. It shares cookies with Safari, so a
/// company sign-in or a two-step check the person passed on the web carries over.
@MainActor
struct SystemWebAuthenticator: WebAuthenticating {
    /// The one callback the window waits on and closes for. iOS gives it to the
    /// app because the app's associated domain names the host.
    static let callback = ASWebAuthenticationSession.Callback.https(
        host: OAuthRedirect.host,
        path: OAuthRedirect.path
    )

    let session: WebAuthenticationSession

    func authenticate(_ url: URL) async throws(SignInError) -> URL {
        do {
            return try await session.authenticate(
                using: url,
                callback: Self.callback,
                preferredBrowserSession: .shared,
                additionalHeaderFields: [:]
            )
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            throw .cancelled
        } catch {
            throw .failed
        }
    }
}
