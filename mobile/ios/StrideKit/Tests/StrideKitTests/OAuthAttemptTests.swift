import Foundation
import Testing

@testable import StrideKit

struct OAuthAttemptTests {
    /// The verifier the server's PKCE test uses, with the challenge it expects.
    private static let verifier = "dBjftJeZ4CVP-mA92Q-NtmWN3zLz1wf-kGk2XBxwMLk"
    private static let challenge = "HUoRTFnB9N6pVJ_xr0vr25hif8B2Vm4l6NLwgAqpcgw"

    private let attempt = Self.attempt(.privateScheme)
    private let phone = DeviceDetails(name: "Pat's iPhone", deviceClass: .phone)

    private static func attempt(_ redirect: OAuthRedirect) -> OAuthAttempt {
        OAuthAttempt(verifier: verifier, state: "EXAMPLE-state", redirect: redirect)
    }

    /// A callback at `redirect` with `query` after it.
    private static func callback(
        _ redirect: OAuthRedirect,
        _ query: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> URL {
        try #require(URL(string: "\(redirect.uri)?\(query)"), sourceLocation: sourceLocation)
    }

    // MARK: The verifier and the state

    @Test("the challenge is the verifier's SHA-256 in base64url without padding")
    func challenge() {
        #expect(attempt.challenge == Self.challenge)
    }

    @Test("each attempt has its own 43-character verifier and state")
    func randomValues() {
        let attempts = (0..<20).map { _ in OAuthAttempt() }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")

        #expect(Set(attempts.map(\.verifier)).count == 20)
        #expect(Set(attempts.map(\.state)).count == 20)
        for attempt in attempts {
            #expect(attempt.verifier.count == 43)
            #expect(attempt.state.count == 43)
            #expect(attempt.verifier != attempt.state)
            #expect(attempt.verifier.unicodeScalars.allSatisfy(allowed.contains))
            #expect(attempt.state.unicodeScalars.allSatisfy(allowed.contains))
        }
    }

    @Test("a new attempt keeps the redirect it is given")
    func redirect() {
        #expect(OAuthAttempt(redirect: .privateScheme).redirect == .privateScheme)
        #expect(OAuthAttempt(redirect: .claimedHTTPS).redirect == .claimedHTTPS)
    }

    // MARK: The authorize page

    @Test(
        "the authorize page is on the Stride server and asks for a code with S256 at the attempt's redirect",
        arguments: [
            (OAuthRedirect.claimedHTTPS, "https://www.stridelikeaboss.com/oauth/callback"),
            (OAuthRedirect.privateScheme, "com.stridelikeaboss.app:/oauth/callback")
        ]
    )
    func authorizeURL(redirect: OAuthRedirect, redirectURI: String) throws {
        let url = Self.attempt(redirect).authorizeURL(for: phone)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })

        #expect(components.scheme == "https")
        #expect(components.host == "www.stridelikeaboss.com")
        #expect(components.path == "/oauth/authorize")
        #expect(query == [
            "response_type": "code",
            "client_id": "stride-ios",
            "redirect_uri": redirectURI,
            "code_challenge_method": "S256",
            "code_challenge": Self.challenge,
            "state": "EXAMPLE-state",
            "device_name": "Pat's iPhone",
            "device_class": "phone"
        ])
    }

    @Test("the verifier never reaches the authorize page")
    func noVerifierInURL() {
        #expect(attempt.authorizeURL(for: phone).absoluteString.contains(Self.verifier) == false)
    }

    @Test("a plus, an ampersand or a space in the device name reaches the server as itself")
    func encodedName() throws {
        let device = DeviceDetails(name: "A+B & C=D é", deviceClass: .tablet)
        let url = attempt.authorizeURL(for: device)
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery)

        #expect(query.contains("device_name=A%2BB%20%26%20C%3DD%20%C3%A9"))
        #expect(query.contains("device_class=tablet"))
    }

    // MARK: The callback

    @Test("reads the code from the callback this attempt asked for", arguments: OAuthRedirect.allCases)
    func code(redirect: OAuthRedirect) throws {
        let callback = try Self.callback(redirect, "code=EXAMPLE-code&state=EXAMPLE-state")

        #expect(try Self.attempt(redirect).code(from: callback) == "EXAMPLE-code")
    }

    @Test(
        "the state parameter must match",
        arguments: OAuthRedirect.allCases, [
            "code=EXAMPLE-code&state=another",
            "code=EXAMPLE-code",
            "code=EXAMPLE-code&state=",
            "code=EXAMPLE-code&state=EXAMPLE-state&state=another",
            "code=EXAMPLE-code&state=EXAMPLE-STATE",
            "error=access_denied&state=another",
            "error=access_denied"
        ]
    )
    func wrongState(redirect: OAuthRedirect, query: String) throws {
        let callback = try Self.callback(redirect, query)

        #expect(throws: SignInError.failed) { try Self.attempt(redirect).code(from: callback) }
    }

    @Test(
        "an attempt at the app's scheme refuses a callback to another place",
        arguments: [
            "https://www.stridelikeaboss.com/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "com.stridelikeaboss.other:/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "com.stridelikeaboss.app://oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "com.stridelikeaboss.app:/oauth/other?code=EXAMPLE-code&state=EXAMPLE-state",
            "com.stridelikeaboss.app:/oauth/callback/?code=EXAMPLE-code&state=EXAMPLE-state"
        ]
    )
    func wrongPlace(callback: String) throws {
        let url = try #require(URL(string: callback))

        #expect(throws: SignInError.failed) { try attempt.code(from: url) }
    }

    @Test(
        "an attempt at the claimed HTTPS redirect refuses a callback to another place",
        arguments: [
            "com.stridelikeaboss.app:/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "http://www.stridelikeaboss.com/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "https://stridelikeaboss.com/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "https://www.stridelikeaboss.com.evil.example/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "https://evil.example/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "https://www.stridelikeaboss.com/oauth/other?code=EXAMPLE-code&state=EXAMPLE-state",
            "https://www.stridelikeaboss.com/oauth/callback/?code=EXAMPLE-code&state=EXAMPLE-state",
            "https://www.stridelikeaboss.com:8443/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "https://www.stridelikeaboss.com:443/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "https://pat@www.stridelikeaboss.com/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "https://pat:secret@www.stridelikeaboss.com/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "https://:secret@www.stridelikeaboss.com/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state",
            "https://@www.stridelikeaboss.com/oauth/callback?code=EXAMPLE-code&state=EXAMPLE-state"
        ]
    )
    func wrongPlaceForHTTPS(callback: String) throws {
        let url = try #require(URL(string: callback))

        #expect(throws: SignInError.failed) { try Self.attempt(.claimedHTTPS).code(from: url) }
    }

    @Test(
        "refuses a callback without one code",
        arguments: OAuthRedirect.allCases, [
            "state=EXAMPLE-state",
            "code=&state=EXAMPLE-state",
            "code&state=EXAMPLE-state",
            "code=one&code=two&state=EXAMPLE-state"
        ]
    )
    func noCode(redirect: OAuthRedirect, query: String) throws {
        let callback = try Self.callback(redirect, query)

        #expect(throws: SignInError.failed) { try Self.attempt(redirect).code(from: callback) }
    }

    @Test("a person who presses Cancel on the web cancels the sign-in", arguments: OAuthRedirect.allCases)
    func deniedOnWeb(redirect: OAuthRedirect) throws {
        let callback = try Self.callback(redirect, "error=access_denied&state=EXAMPLE-state")

        #expect(throws: SignInError.cancelled) { try Self.attempt(redirect).code(from: callback) }
    }

    @Test("any other error from the web fails the sign-in, even with a code", arguments: OAuthRedirect.allCases)
    func otherError(redirect: OAuthRedirect) throws {
        let callback = try Self.callback(redirect, "error=server_error&code=EXAMPLE-code&state=EXAMPLE-state")

        #expect(throws: SignInError.failed) { try Self.attempt(redirect).code(from: callback) }
    }
}
