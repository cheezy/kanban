import Foundation
import os

/// Where `PushRegistration` keeps the digest of the last token the server
/// took. It holds a digest, never a token, so it may sit in the app's
/// defaults. Its calls are synchronous, so the actor reads and records with
/// no suspension a sign-out could slip into.
public protocol PushTokenMemory: Sendable {
    func digest() -> String?
    func record(_ digest: String?)
}

/// The app's memory: the standard defaults, so a launch with the same token
/// sends nothing.
public struct DefaultsPushTokenMemory: PushTokenMemory {
    static let key = "push.registeredDigest"

    public init() {}

    public func digest() -> String? {
        UserDefaults.standard.string(forKey: Self.key)
    }

    public func record(_ digest: String?) {
        UserDefaults.standard.set(digest, forKey: Self.key)
    }
}

/// A memory that lasts as long as the process, for tests, previews and the
/// stub sign-in.
public final class InMemoryPushTokenMemory: PushTokenMemory {
    private let stored = OSAllocatedUnfairLock<String?>(initialState: nil)

    public init() {}

    public func digest() -> String? {
        stored.withLock { $0 }
    }

    public func record(_ digest: String?) {
        stored.withLock { $0 = digest }
    }
}
