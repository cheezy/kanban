import Foundation
import StrideKit

/// Opens the web sign-in and returns the URL the server sent the browser back
/// to, so that tests can replace the browser. It waits on `redirect`, the one
/// the attempt sent the authorize page.
@MainActor
protocol WebAuthenticating {
    func authenticate(_ url: URL, redirect: OAuthRedirect) async throws(SignInError) -> URL
}
