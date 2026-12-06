import Foundation

public enum CacheError: Error, Equatable, Sendable {
    /// The store cannot be read now, as while the phone is locked, or could not
    /// be opened even after a reset.
    case unavailable
    /// Something came after the response set out that it must not undo, so it
    /// is not kept: a wipe, or for a review and its files, a decision on the
    /// review or a newer review queue that no longer lists it.
    case superseded
    /// The entry it belongs to, such as a file's review, is not cached.
    case parentNotCached
    /// The value could not be encoded.
    case invalidValue
}
