import Foundation
import os
import Testing

@testable import StrideKit

/// The widget's reader of the cached decisions list.
@Suite(.timeLimit(.minutes(1)))
struct DecisionsReaderTests {
    private let container: TemporaryDirectory
    private let api: any StrideAPI = FixtureAPI().client

    init() throws {
        container = try TemporaryDirectory()
    }

    @Test("reads the list the app stored, with its fetch time")
    func readsStored() async throws {
        let app = Cache(container: container.url)
        let list = try await api.listMyDecisions().ok.body.json.data
        let fetchedAt = try await app.store(list, for: .decisions, since: app.epoch)

        let cached = try #require(try await reader().decisions())

        #expect(cached.value == list)
        #expect(cached.fetchedAt == fetchedAt)
    }

    @Test("reads nothing when the app has stored nothing")
    func readsNothing() async throws {
        #expect(try await reader().decisions() == nil)
    }

    @Test("opens a fresh cache for each read, so it sees the app's wipe")
    func seesWipe() async throws {
        let opened = OSAllocatedUnfairLock(initialState: 0)
        let url = container.url
        let reader = GroupDecisionsReader {
            opened.withLock { $0 += 1 }
            return Cache(container: url)
        }
        let app = Cache(container: container.url)
        let list = try await api.listMyDecisions().ok.body.json.data
        try await app.store(list, for: .decisions, since: app.epoch)
        #expect(try await reader.decisions() != nil)

        try await app.wipe()

        #expect(try await reader.decisions() == nil)
        #expect(opened.withLock { $0 } == 2)
    }

    @Test("a target without the app group reads as unavailable")
    func noGroup() async throws {
        let reader = GroupDecisionsReader { nil }

        await #expect(throws: CacheError.unavailable) {
            try await reader.decisions()
        }
    }

    private func reader() -> GroupDecisionsReader {
        let url = container.url
        return GroupDecisionsReader { Cache(container: url) }
    }
}
