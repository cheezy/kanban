import Foundation
import Testing

@testable import StrideKit

struct OAuthRedirectTests {
    // The 17.4 boundary itself is `#available`, which no unit test can move;
    // the run on the iOS 17.5 iPhone 15 checks its HTTPS side, and
    // SignInModelTests signs in through the scheme with it injected.
    @Test("this system, iOS 17.4 or later on every simulator the tests run on, waits on the claimed HTTPS callback")
    func thisSystem() {
        #expect(OAuthRedirect.forSystem() == .claimedHTTPS)
    }

    @Test("the claimed HTTPS redirect is the Stride server's callback page")
    func claimedHTTPS() {
        let redirect = OAuthRedirect.claimedHTTPS

        #expect(redirect.uri == "https://www.stridelikeaboss.com/oauth/callback")
        #expect(redirect.scheme == "https")
        #expect(redirect.host == "www.stridelikeaboss.com")
        #expect(redirect.path == "/oauth/callback")
        #expect(redirect.contractValue.rawValue == redirect.uri)
    }

    @Test("the private-use redirect is the app's scheme with no host")
    func privateScheme() {
        let redirect = OAuthRedirect.privateScheme

        #expect(redirect.uri == "com.stridelikeaboss.app:/oauth/callback")
        #expect(redirect.scheme == "com.stridelikeaboss.app")
        #expect(redirect.host == nil)
        #expect(redirect.path == "/oauth/callback")
        #expect(redirect.contractValue.rawValue == redirect.uri)
    }

    @Test("each redirect's URI reads back as its own scheme, host and path", arguments: OAuthRedirect.allCases)
    func uriParts(redirect: OAuthRedirect) throws {
        let url = try #require(URL(string: redirect.uri))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))

        #expect(components.scheme == redirect.scheme)
        #expect(components.host == redirect.host)
        #expect(components.path == redirect.path)
    }
}
