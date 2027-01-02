import Foundation

/// The one address the server sends the browser back to after the person
/// allows this device: `https://www.stridelikeaboss.com/oauth/callback`.
///
/// Only this app can claim it, through its associated domain, so no other app
/// on the phone can take the code. The browser session waits on it, and the
/// authorize page and the token exchange both name it: the server binds the
/// code to the redirect it was issued for.
public enum OAuthRedirect {
    /// The host the browser session waits on, the Stride server's.
    public static let host = StrideClient.serverURL.host()! // The server's address has one.

    /// The path the browser session waits on.
    public static let path = "/oauth/callback"

    /// The redirect URI the authorize page is sent.
    static let uri = page(on: StrideClient.serverURL).absoluteString

    /// The same redirect URI as the token request's generated value.
    static var contractValue: Components.Schemas.OAuthTokenRequest.RedirectUriPayload {
        .https_colon_Www_stridelikeaboss_comOauthCallback
    }

    /// The callback page on `server`, as the server builds it from its own
    /// address. The app signs in to one server alone, so only `uri` uses it.
    static func page(on server: URL) -> URL {
        // Not `appending(path:)`, which on iOS 17 doubles the slash after a
        // server address that ends in one. A fixed path always resolves.
        URL(string: path, relativeTo: server)!.absoluteURL
    }
}
