import Foundation

/// Where the server sends the browser back after the person allows this device.
///
/// One attempt keeps one redirect from the authorize page to the token exchange:
/// the server binds the code to the redirect it was issued for, and refuses an
/// exchange that names the other one.
public enum OAuthRedirect: Sendable, Equatable, CaseIterable {
    /// `https://www.stridelikeaboss.com/oauth/callback`, which only this app can
    /// claim, through its associated domain. `ASWebAuthenticationSession` waits on
    /// it from iOS 17.4.
    case claimedHTTPS

    /// `com.stridelikeaboss.app:/oauth/callback`, which any app could register.
    /// Kept for iOS 17.0 to 17.3, where the session waits only on a scheme.
    case privateScheme

    private static let callbackPath = "/oauth/callback"
    private static let appScheme = "com.stridelikeaboss.app"

    /// The redirect this system can wait on: the claimed HTTPS one from iOS 17.4.
    ///
    /// It asks `#available`, the same check that gates the HTTPS callback, never
    /// `ProcessInfo`: an iPad app on a Mac reads the Mac's version there, and
    /// would fall back to the scheme where the HTTPS callback works.
    public static func forSystem() -> Self {
        if #available(iOS 17.4, *) { .claimedHTTPS } else { .privateScheme }
    }

    /// The callback's scheme.
    public var scheme: String {
        switch self {
        case .claimedHTTPS: "https"
        case .privateScheme: Self.appScheme
        }
    }

    /// The callback's host: the server's for HTTPS, none for the app's scheme.
    public var host: String? {
        switch self {
        case .claimedHTTPS: StrideClient.serverURL.host()
        case .privateScheme: nil
        }
    }

    /// The callback's path, the same for both.
    public var path: String { Self.callbackPath }

    /// The redirect URI the authorize page is sent.
    public var uri: String {
        switch self {
        case .claimedHTTPS: "\(scheme)://\(host ?? "")\(path)"
        case .privateScheme: "\(scheme):\(path)"
        }
    }

    /// The same redirect URI as the token request's generated value.
    var contractValue: Components.Schemas.OAuthTokenRequest.RedirectUriPayload {
        switch self {
        case .claimedHTTPS: .https_colon_Www_stridelikeaboss_comOauthCallback
        case .privateScheme: .com_stridelikeaboss_app_colon_OauthCallback
        }
    }
}
