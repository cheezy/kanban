/// Reads the decisions list the app last cached, for the widget.
public protocol DecisionsReading: Sendable {
    /// The cached list with its fetch time, or nil when none is cached.
    func decisions() async throws(CacheError) -> Cached<Components.Schemas.DecisionList>?
}

/// Reads the decisions list from the app group's cache. It opens a fresh
/// `Cache` for every read, because a wipe deletes the store files and a
/// long-lived one would keep reading the deleted ones, and it never stores,
/// forgets or wipes: only the app writes the cache.
public struct GroupDecisionsReader: DecisionsReading {
    private let open: @Sendable () -> Cache?

    public init(group: AppGroup) {
        self.init { Cache(group: group) }
    }

    init(open: @escaping @Sendable () -> Cache?) {
        self.open = open
    }

    /// Throws `unavailable` when the running target is not entitled to the
    /// app group, or the store cannot be read yet.
    public func decisions() async throws(CacheError) -> Cached<Components.Schemas.DecisionList>? {
        guard let cache = open() else { throw .unavailable }

        return try await cache.cached(.decisions)
    }
}
