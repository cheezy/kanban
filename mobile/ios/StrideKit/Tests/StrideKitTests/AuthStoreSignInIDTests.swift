import Foundation
import Security
import Testing

@testable import StrideKit

/// What names a sign-in, so a note typed under one is never sent under another
/// (W3455).
@Suite(.timeLimit(.minutes(1)))
struct AuthStoreSignInIDTests {
    private let container: TemporaryDirectory
    private let keychain = FakeKeychain()
    private let marker: InstallMarker
    private let store: AuthStore

    init() throws {
        container = try TemporaryDirectory()
        marker = InstallMarker(container: container.url)
        try marker.create()
        store = AuthStore(accessGroup: "TEAM.example.shared", marker: marker, keychain: keychain)
    }

    @Test("the sign-in keeps its name when the pair is refreshed")
    func sameAfterARefresh() async throws {
        try await store.save(.example(), approvalKey: .example())
        let before = try #require(try store.signInID())

        try await store.rotate(from: .example(), to: .example(2))

        #expect(try store.signInID() == before)
    }

    @Test("the same person's next sign-in has another name")
    func newAtEachSignIn() async throws {
        try await store.save(.example(), approvalKey: .example())
        let first = try #require(try store.signInID())
        try await store.clear()
        #expect(try store.signInID() == nil)

        try await store.save(.example(), approvalKey: .example())

        let second = try #require(try store.signInID())
        #expect(second != first)
    }

    @Test("the name holds neither the key nor a token")
    func holdsNoSecret() async throws {
        let key = ApprovalKey.example()
        try await store.save(.example(), approvalKey: key)

        let name = try #require(try store.signInID())
        let holdsTheKey = name.contains(key.publicKey) || key.publicKey.contains(name)
        #expect(holdsTheKey == false)
        #expect(name.count == 64)
        #expect(name.allSatisfy { $0.isHexDigit })
    }

    @Test("nobody is signed in with nothing stored, with a pair alone, or with a key alone")
    func nilWithoutBoth() async throws {
        #expect(try store.signInID() == nil)

        try await store.save(.example())
        #expect(try store.signInID() == nil)

        try await store.save(.example(), approvalKey: .example())
        let pair: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AuthStore.service,
            kSecAttrAccount as String: AuthStore.account,
        ]
        #expect(keychain.delete(pair) == errSecSuccess)
        #expect(try store.signInID() == nil)
    }

    @Test("an install the app has not marked has no sign-in")
    func nilWithoutTheMarker() async throws {
        try await store.save(.example(), approvalKey: .example())
        try FileManager.default.removeItem(at: marker.url)

        #expect(try store.signInID() == nil)
    }

    @Test(
        "before the first unlock it throws rather than reading as signed out",
        arguments: [FakeKeychain.Call.exists, .copyData]
    )
    func throwsWhileLocked(call: FakeKeychain.Call) async throws {
        try await store.save(.example(), approvalKey: .example())
        let name = try #require(try store.signInID())
        keychain.fail(call, with: errSecInteractionNotAllowed)

        #expect(throws: AuthStoreError.keychain(errSecInteractionNotAllowed)) { try store.signInID() }

        keychain.recover()
        #expect(try store.signInID() == name)
    }
}
