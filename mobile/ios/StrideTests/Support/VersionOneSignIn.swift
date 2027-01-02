import Foundation
import Security
import Testing

@testable import Stride
@testable import StrideKit

/// What version 1.0 of the app left after a sign-in: the token pair and the
/// approval key, two items in the simulator's own Keychain under a service of
/// their own, and the `install-marker` file beside the app's data. They are
/// spelled out rather than saved through `AuthStore`, so a change to the saved
/// form shows. Call `remove()` when done.
@MainActor
struct VersionOneSignIn {
    private let service = "VersionOneSignIn-\(UUID().uuidString)"
    private let accessGroup: String
    /// Stands for the app group container.
    private let container: URL
    let store: AuthStore

    init(sourceLocation: SourceLocation = #_sourceLocation) throws {
        accessGroup = try #require(StrideApp.appGroup, sourceLocation: sourceLocation).keychainAccessGroup
        container = URL.temporaryDirectory.appending(path: service, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        try Data().write(to: container.appending(path: "install-marker", directoryHint: .notDirectory))
        store = AuthStore(
            accessGroup: accessGroup,
            service: service,
            marker: InstallMarker(container: container),
            keychain: SystemKeychainClient()
        )

        let items = [
            "token-pair":
                #"{"accessToken":"EXAMPLE-access-1","accessTokenExpiresAt":821692800,"refreshToken":"EXAMPLE-refresh-1"}"#,
            "approval-key":
                #"{"public_key":"EXAMPLE-public-key","handle":"RVhBTVBMRQ==","biometry":{"enrolled":{"_0":"RVhBTVBMRQ=="}}}"#
        ]
        for (account, item) in items {
            let attributes: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecAttrAccessGroup as String: accessGroup,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                kSecValueData as String: Data(item.utf8)
            ]
            let status = SecItemAdd(attributes as CFDictionary, nil)
            // The caller never gets to remove what a failed start left.
            if status != errSecSuccess { remove() }
            try #require(status == errSecSuccess, sourceLocation: sourceLocation)
        }
    }

    /// What the token pair's item holds.
    var pair: TokenPair {
        TokenPair(
            accessToken: "EXAMPLE-access-1",
            accessTokenExpiresAt: Date(timeIntervalSince1970: 1_800_000_000),
            refreshToken: "EXAMPLE-refresh-1"
        )
    }

    func remove() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        SecItemDelete(query as CFDictionary)
        try? FileManager.default.removeItem(at: container)
    }
}
