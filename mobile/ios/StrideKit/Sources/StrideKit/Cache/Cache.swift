import Foundation
import SwiftData

/// Keeps the API's responses in the app group container, each with the time it
/// was fetched, so the app can show what it last had while offline and the
/// widget can read the decisions count.
///
/// Every response is kept as JSON encoded from its StrideKit type, keyed by the
/// API's ids, so a build whose type no longer decodes it drops it. The
/// kinds and how many of each are kept are in `CacheKind`. Only the app stores
/// and wipes, through its one `Cache`; an extension only reads, and opens a
/// fresh `Cache` for each read, because a wipe deletes the store files and a
/// long-lived one would keep reading the deleted ones.
///
/// Each method opens its own `ModelContext` and finishes with it before
/// returning, so no context or model leaves the actor and no call waits while
/// it holds one.
public actor Cache {
    /// How many opened reviews, read-only tasks, targets and goals are kept,
    /// from the design's section 11.
    public static let openedLimit = 20

    /// A new one at each read, whose count of wipes changes only with a wipe.
    /// Read it before asking the API and pass it to `store(_:for:since:)`, so
    /// an answer that set out before a sign-out is not kept after it, nor a
    /// review that set out before it was decided.
    ///
    /// The wipes count says whether a wipe came after it; the moment says only
    /// which of two reads came first, so a decision or a queue answer can
    /// overtake a request read before it.
    public struct Epoch: Sendable {
        let wipes: Int
        /// When it was read, counted in the cache's own reads and decisions
        /// rather than in clock time, so that ordering two of them never
        /// depends on a clock.
        let moment: Int
    }

    /// The newest review queue the cache was told of, through
    /// `forgetReviews(notIn:since:)` or `noteOvertakenQueue(listing:since:)`:
    /// when it set out and the reviews it listed.
    private struct QueueAnswer {
        let moment: Int
        let listed: Set<String>
    }

    typealias Protect = @Sendable (FileProtectionType, URL) throws -> Void

    private let folder: URL
    private let now: @Sendable () -> Date
    private let protect: Protect
    private let scrub: @Sendable (URL) -> Bool
    private var containers: [CacheStore: ModelContainer] = [:]
    private var wipes = 0

    // The records that refuse a review store set out before its review left
    // the person's hands. They live in memory, not in the store: a late store
    // can only come from a request on its way in this process, and a new
    // process starts with none on their way.
    private var moments = 0
    /// When each review was forgotten, by its key.
    private var decided: [String: Int] = [:]
    private var queue: QueueAnswer?
    /// When the newest of the queues that left each review out set out, by
    /// its key, for the reviews the newest queue lists, whichever order the
    /// answers came in: the newest queue alone would forget that an older one
    /// had left the review out.
    private var leftOut: [String: Int] = [:]
    /// The newest epoch moment each cached review was stored with, by its key:
    /// a later store with an older epoch never lowers it.
    private var stored: [String: Int] = [:]
    /// Whether the last scrub of the reviews' store was stopped short, or a
    /// wipe could not delete the stores, so the next store or forget of a
    /// review scrubs it again; nil until read from the marker beside the
    /// stores (`isScrubOwed()`).
    private var scrubOwed: Bool?

    public var epoch: Epoch {
        Epoch(wipes: wipes, moment: nextMoment())
    }

    /// Returns nil when the running target is not entitled to the app group.
    public init?(
        group: AppGroup,
        resolve: @Sendable (String) -> URL? = AppGroup.systemContainerURL,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        guard let container = group.containerURL(resolve: resolve) else { return nil }

        self.init(container: container, now: now)
    }

    init(
        container: URL,
        now: @escaping @Sendable () -> Date = { .now },
        protect: @escaping Protect = Cache.makeDirectory,
        scrub: @escaping @Sendable (URL) -> Bool = { StoreScrub.run($0) }
    ) {
        folder = container.appending(path: "Cache", directoryHint: .isDirectory)
        self.now = now
        self.protect = protect
        self.scrub = scrub
    }

    // MARK: Reading

    /// The cached response with its fetch time, or nil when none is cached or
    /// the one cached is one this build cannot read.
    public func cached<Value>(_ key: CacheKey<Value>) throws(CacheError) -> Cached<Value>? {
        let context = try context(for: key.kind.store)
        guard let entry = try entry(key.key, in: context) else { return nil }

        guard let value = try? JSONDecoder().decode(Value.self, from: entry.payload) else {
            // Written by another version of the app; it is fetched again.
            try remove([entry], from: context)
            scrubDiffs(of: key)
            return nil
        }

        return Cached(value: value, fetchedAt: entry.fetchedAt)
    }

    // MARK: Storing

    /// Keeps the response with the time now, or with `fetchedAt` for a value
    /// fetched earlier and changed here, replacing any older one, and drops
    /// the least recently fetched entries past the kind's limit.
    ///
    /// A review, or one of its files, whose epoch was read before the review
    /// was forgotten, or before any queue that did not list it set out, is
    /// refused as `superseded`: its answer could bring back a review that no
    /// longer waits on the person, even one stored again since, as after a
    /// resubmission.
    ///
    /// When storing drops a review past the limit, or a review's files of
    /// another files version, the store file is scrubbed, as after a forget,
    /// and so it is at any store of a review while a scrub is owed.
    @discardableResult
    public func store<Value>(
        _ value: Value,
        for key: CacheKey<Value>,
        fetchedAt: Date? = nil,
        since epoch: Epoch
    ) throws(CacheError) -> Date {
        guard epoch.wipes == wipes, !isOvertaken(key, since: epoch) else { throw .superseded }
        guard let payload = try? JSONEncoder().encode(value) else { throw .invalidValue }

        let context = try context(for: key.kind.store)
        if let parentKey = key.parentKey, try entry(parentKey, in: context) == nil {
            throw .parentNotCached
        }
        var droppedDiffs = false
        if let parentKey = key.parentKey, let generation = key.generation {
            droppedDiffs = try dropOtherGenerations(under: parentKey, keeping: generation, in: context)
        }

        let fetchedAt = fetchedAt ?? now()
        if let entry = try entry(key.key, in: context) {
            entry.payload = payload
            entry.fetchedAt = fetchedAt
        } else {
            context.insert(
                CacheEntry(
                    key: key.key,
                    kind: key.kind.rawValue,
                    parentKey: key.parentKey,
                    generation: key.generation,
                    fetchedAt: fetchedAt,
                    payload: payload
                )
            )
        }
        if let limit = key.kind.limit {
            let evicted = try evict(key.kind, keeping: limit, after: key.key, in: context)
            droppedDiffs = droppedDiffs || evicted
        }
        try save(context)
        if key.kind == .review {
            stored[key.key] = max(stored[key.key] ?? .min, epoch.moment)
        }
        if droppedDiffs {
            scrubDiffs(of: key)
        } else {
            scrubDiffsIfOwed(of: key)
        }

        return fetchedAt
    }

    /// Whether a decision or a queue answer came after the request set out
    /// and left its review behind.
    private func isOvertaken<Value>(_ key: CacheKey<Value>, since epoch: Epoch) -> Bool {
        guard let review = Self.review(of: key) else { return false }
        if let forgotten = decided[review], epoch.moment < forgotten { return true }
        if let left = leftOut[review], epoch.moment < left { return true }
        guard let queue, !queue.listed.contains(review) else { return false }

        return epoch.moment < queue.moment
    }

    /// The key of the review the entry is or belongs to.
    private static func review<Value>(of key: CacheKey<Value>) -> String? {
        switch key.kind {
        case .review: key.key
        case .reviewFile: key.parentKey
        default: nil
        }
    }

    private func nextMoment() -> Int {
        moments += 1
        return moments
    }

    // MARK: Forgetting

    /// Removes one cached response and the entries that belong to it, such as
    /// a review's files, so a review decided here never reopens offline as
    /// still waiting. Nothing cached under the key is not an error.
    ///
    /// A forgotten review is also refused to every store whose epoch was read
    /// before the forget, even with nothing cached yet. When a review or its
    /// file was removed, or a scrub is owed, the store file is scrubbed so its
    /// diffs leave no bytes behind.
    public func forget<Value>(_ key: CacheKey<Value>) throws(CacheError) {
        if key.kind == .review {
            decided[key.key] = nextMoment()
        }
        let context = try context(for: key.kind.store)
        guard let entry = try entry(key.key, in: context) else {
            scrubDiffsIfOwed(of: key)
            return
        }

        try remove([entry], from: context)
        scrubDiffs(of: key)
    }

    /// Scrubs the store file of a review or its file, so the diffs just
    /// removed leave no bytes behind; another kind's removal scrubs nothing.
    private func scrubDiffs<Value>(of key: CacheKey<Value>) {
        guard Self.review(of: key) != nil else { return }

        scrubReviews()
    }

    /// Scrubs the store file of a review or its file when an earlier scrub,
    /// in this process or one before it, was stopped short.
    private func scrubDiffsIfOwed<Value>(of key: CacheKey<Value>) {
        guard Self.review(of: key) != nil, isScrubOwed() else { return }

        scrubReviews()
    }

    /// Scrubs the reviews' store, and owes another scrub when this one was
    /// stopped short.
    private func scrubReviews() {
        oweScrub(!scrub(file(of: CacheKind.review.store)))
    }

    /// Whether a scrub is owed. The marker outlives the process, so a scrub
    /// stopped short before the app was quit still runs after a relaunch.
    private func isScrubOwed() -> Bool {
        if let scrubOwed { return scrubOwed }

        let owed = FileManager.default.fileExists(atPath: scrubMarker.path(percentEncoded: false))
        scrubOwed = owed
        return owed
    }

    /// Records whether a scrub is owed, in memory and in the marker. The
    /// marker is empty and sits in `Cache/`, so a wipe deletes it with the
    /// stores; one that cannot be written leaves the debt to this process.
    private func oweScrub(_ owed: Bool) {
        guard scrubOwed != owed else { return }

        scrubOwed = owed
        if owed {
            FileManager.default.createFile(atPath: scrubMarker.path(percentEncoded: false), contents: Data())
        } else {
            try? FileManager.default.removeItem(at: scrubMarker)
        }
    }

    private var scrubMarker: URL {
        folder.appending(path: "scrub-owed", directoryHint: .notDirectory)
    }

    /// Removes every cached review, with its files, whose task is not in
    /// `taskIDs`, for a review queue whose request read `epoch` before it set
    /// out: a review it no longer lists was decided elsewhere, so its diffs
    /// leave the phone, and the store file is scrubbed. A review stored with
    /// an epoch read after the queue's stays, since that queue could not list
    /// it yet, and a store of an unlisted review read before it is refused,
    /// even after a newer queue lists it again. A queue older than one already
    /// given removes nothing, though it still refuses a store of a review it
    /// left out that set out before it, and one from before a wipe changes
    /// nothing; neither runs a scrub owed, which waits for the next store or
    /// forget of a review. Nothing to remove is not an error, and the newest
    /// queue with nothing to remove still runs a scrub owed.
    public func forgetReviews(notIn taskIDs: Set<Int>, since epoch: Epoch) throws(CacheError) {
        guard let listed = recordQueue(listing: taskIDs, since: epoch) else { return }

        let kindName = CacheKind.review.rawValue
        let descriptor = FetchDescriptor<CacheEntry>(
            predicate: #Predicate { $0.kind == kindName && $0.parentKey == nil }
        )
        let context = try context(for: CacheKind.review.store)
        let leaving = try fetch(descriptor, in: context).filter { entry in
            !listed.contains(entry.key) && stored[entry.key] ?? .min < epoch.moment
        }
        guard !leaving.isEmpty else {
            if isScrubOwed() { scrubReviews() }
            return
        }

        try remove(leaving, from: context)
        scrubReviews()
    }

    /// Records a review queue's answer that a newer one overtook before it
    /// showed, so a store of a review it left out, whose epoch was read before
    /// it set out, is still refused. It removes nothing: the newer queue
    /// decides what stays.
    public func noteOvertakenQueue(listing taskIDs: Set<Int>, since epoch: Epoch) {
        _ = recordQueue(listing: taskIDs, since: epoch)
    }

    /// Records the reviews a queue's answer left out, and returns the keys it
    /// listed when it is the newest queue given since the last wipe, or nil.
    /// An older queue only records, against the reviews the newest lists,
    /// that it left them out.
    private func recordQueue(listing taskIDs: Set<Int>, since epoch: Epoch) -> Set<String>? {
        guard epoch.wipes == wipes else { return nil }

        let listed = Set(taskIDs.map { CacheKey<Components.Schemas.ReviewDetail>.review(taskID: $0).key })
        if let newest = queue, epoch.moment < newest.moment {
            noteLeftOut(newest.listed.subtracting(listed), at: epoch.moment)
            return nil
        }
        if let older = queue {
            noteLeftOut(listed.subtracting(older.listed), at: older.moment)
        }
        queue = QueueAnswer(moment: epoch.moment, listed: listed)
        return listed
    }

    private func noteLeftOut(_ reviews: Set<String>, at moment: Int) {
        for review in reviews {
            leftOut[review] = max(leftOut[review] ?? .min, moment)
        }
    }

    // MARK: Wiping

    /// Removes everything cached, for a sign-out, a revoked device or another
    /// person. The install marker beside the cache stays.
    public func wipe() throws(CacheError) {
        wipes += 1
        // An epoch from before the wipe is refused by its count of wipes, so
        // the moments start again with nothing recorded against them.
        moments = 0
        decided = [:]
        queue = nil
        leftOut = [:]
        stored = [:]

        // Empty each store first, so a widget that has it open sees nothing.
        for store in CacheStore.allCases {
            let path = file(of: store).path(percentEncoded: false)
            guard FileManager.default.fileExists(atPath: path), let context = try? context(for: store) else { continue }

            try? context.delete(model: CacheEntry.self)
            try? context.save()
        }
        containers = [:]

        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else {
            scrubOwed = false
            return
        }

        do {
            // The store files go, and their deleted bytes and the marker with
            // them, so no scrub is owed.
            try FileManager.default.removeItem(at: folder)
            scrubOwed = false
        } catch {
            // The emptied stores may still be there with their deleted rows.
            // The marker may have gone with the files that did go, so it is
            // written again whatever this process owed.
            scrubOwed = nil
            oweScrub(true)
            throw .unavailable
        }
    }

    // MARK: Entries

    private func entry(_ key: String, in context: ModelContext) throws(CacheError) -> CacheEntry? {
        var descriptor = FetchDescriptor<CacheEntry>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1

        return try fetch(descriptor, in: context).first
    }

    /// Drops the kind's entries after the newest `limit`, never the one just
    /// stored, so a clock set back cannot evict what was just opened, and
    /// says whether it dropped any.
    private func evict(
        _ kind: CacheKind,
        keeping limit: Int,
        after stored: String,
        in context: ModelContext
    ) throws(CacheError) -> Bool {
        let kindName = kind.rawValue
        var descriptor = FetchDescriptor<CacheEntry>(
            predicate: #Predicate { $0.kind == kindName && $0.parentKey == nil && $0.key != stored },
            sortBy: [SortDescriptor(\.fetchedAt, order: .reverse)]
        )
        descriptor.fetchOffset = limit - 1

        let dropped = try fetch(descriptor, in: context)
        try remove(dropped, from: context)
        return !dropped.isEmpty
    }

    /// Drops the parent's entries read from another of its lists, as a review's
    /// files of an older files version, and says whether it dropped any.
    private func dropOtherGenerations(
        under parentKey: String,
        keeping generation: String,
        in context: ModelContext
    ) throws(CacheError) -> Bool {
        let parent: String? = parentKey
        let siblings = FetchDescriptor<CacheEntry>(predicate: #Predicate { $0.parentKey == parent })
        let others = try fetch(siblings, in: context).filter { $0.generation != generation }
        for sibling in others {
            context.delete(sibling)
        }
        return !others.isEmpty
    }

    /// Deletes the entries and the entries that belong to them, and saves.
    private func remove(_ entries: [CacheEntry], from context: ModelContext) throws(CacheError) {
        for entry in entries {
            let parentKey: String? = entry.key
            let children = FetchDescriptor<CacheEntry>(predicate: #Predicate { $0.parentKey == parentKey })
            for child in try fetch(children, in: context) {
                context.delete(child)
            }
            context.delete(entry)
            stored[entry.key] = nil
        }
        try save(context)
    }

    private func fetch(
        _ descriptor: FetchDescriptor<CacheEntry>,
        in context: ModelContext
    ) throws(CacheError) -> [CacheEntry] {
        do {
            return try context.fetch(descriptor)
        } catch {
            throw .unavailable
        }
    }

    private func save(_ context: ModelContext) throws(CacheError) {
        guard context.hasChanges else { return }

        do {
            try context.save()
        } catch {
            throw .unavailable
        }
    }

    // MARK: Stores

    private func context(for store: CacheStore) throws(CacheError) -> ModelContext {
        if let container = containers[store] { return ModelContext(container) }

        let container = try open(store)
        containers[store] = container
        return ModelContext(container)
    }

    private func directory(of store: CacheStore) -> URL {
        folder.appending(path: store.rawValue, directoryHint: .isDirectory)
    }

    private func file(of store: CacheStore) -> URL {
        directory(of: store).appending(path: "Cache.store", directoryHint: .notDirectory)
    }

    /// Opens the store, resetting one that is damaged or from a version this
    /// build cannot migrate. A store that cannot be read, as while the phone is
    /// locked, is kept: resetting it then would empty the cache at every lock.
    private func open(_ store: CacheStore) throws(CacheError) -> ModelContainer {
        try prepare(store)

        switch StoreFile.check(file(of: store)) {
        case .unreadable: throw .unavailable
        case .damaged: try reset(store)
        case .missing, .sqlite: break
        }

        if let container = try? Self.makeContainer(at: file(of: store)) { return container }

        try reset(store)
        do {
            return try Self.makeContainer(at: file(of: store))
        } catch {
            throw .unavailable
        }
    }

    private func prepare(_ store: CacheStore) throws(CacheError) {
        do {
            try protect(store.protection, directory(of: store))
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var folder = folder
            try folder.setResourceValues(values)
        } catch {
            throw .unavailable
        }
    }

    private func reset(_ store: CacheStore) throws(CacheError) {
        do {
            try FileManager.default.removeItem(at: directory(of: store))
        } catch {
            throw .unavailable
        }
        try prepare(store)
    }

    private static func makeContainer(at file: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: CacheSchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, url: file, cloudKitDatabase: .none)

        return try ModelContainer(
            for: schema,
            migrationPlan: CacheMigrationPlan.self,
            configurations: configuration
        )
    }

    /// Creates the store's directory with its protection class, which the store
    /// and its journal files take when SwiftData creates them.
    static func makeDirectory(protection: FileProtectionType, at directory: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: directory.path(percentEncoded: false)) {
            try manager.setAttributes([.protectionKey: protection], ofItemAtPath: directory.path(percentEncoded: false))
        } else {
            try manager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: protection]
            )
        }
    }
}
