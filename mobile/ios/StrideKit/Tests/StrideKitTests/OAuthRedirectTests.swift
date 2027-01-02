import Foundation
import Testing

@testable import StrideKit

struct OAuthRedirectTests {
    /// The address the server accepts, spelled out rather than built.
    private static let callback = "https://www.stridelikeaboss.com/oauth/callback"

    @Test("every supported version uses the https callback")
    func onlyRedirect() throws {
        let components = try #require(URLComponents(string: OAuthRedirect.uri))

        #expect(OAuthRedirect.uri == Self.callback)
        #expect(OAuthRedirect.contractValue.rawValue == Self.callback)
        // What the browser window waits on is the same address, in parts.
        #expect(components.scheme == "https")
        #expect(components.host == OAuthRedirect.host)
        #expect(components.path == OAuthRedirect.path)
        #expect(components.port == nil)
        #expect(components.query == nil)
    }

    @Test(
        "a local server has its defined callback",
        arguments: [
            ("http://localhost:4000", "http://localhost:4000/oauth/callback"),
            ("http://localhost:4000/", "http://localhost:4000/oauth/callback"),
            ("http://127.0.0.1:4000", "http://127.0.0.1:4000/oauth/callback"),
            ("https://stride.localhost:4443", "https://stride.localhost:4443/oauth/callback")
        ]
    )
    func localServer(server: String, expected: String) throws {
        let server = try #require(URL(string: server))

        #expect(OAuthRedirect.page(on: server).absoluteString == expected)
    }

    // No build setting changes the answer: the app has one server, and no
    // `#if DEBUG` adds another.
    @Test(
        "a release build refuses a local server's callback",
        arguments: [
            "http://localhost:4000/oauth/callback",
            "https://localhost:4000/oauth/callback",
            "https://localhost/oauth/callback",
            "http://127.0.0.1:4000/oauth/callback",
            "https://www.stridelikeaboss.com.localhost/oauth/callback"
        ]
    )
    func refusesLocalServer(address: String) throws {
        let callback = try #require(URL(string: "\(address)?code=EXAMPLE-code&state=EXAMPLE-state"))
        let attempt = OAuthAttempt(verifier: "EXAMPLE-verifier", state: "EXAMPLE-state")

        #expect(throws: SignInError.failed) { try attempt.code(from: callback) }
    }

    // A package's own lowest version reaches its built test bundle, and no
    // other test sees it: the app's comes from project.yml.
    @Test("the package's lowest version is 17.4")
    func packageVersion() {
        let bundle = Bundle(for: BundleMarker.self)

        #expect(bundle.object(forInfoDictionaryKey: "MinimumOSVersion") as? String == "17.4")
    }

    /// Names the test bundle this file is built into.
    private final class BundleMarker {}
}
