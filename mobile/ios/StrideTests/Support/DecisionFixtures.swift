import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// The shared `listMyDecisions` fixture, edited for one test. On the main
/// actor, like its suites, so an edit closure never crosses an isolation.
@MainActor
enum DecisionFixtures {
    typealias List = Components.Schemas.DecisionList

    /// The fixture's body with `edit` applied to its list of items.
    static func data(editingItems edit: (inout [[String: Any]]) throws -> Void = { _ in }) throws -> Data {
        let fixture = try FixtureAPI.fixture(named: Operations.ListMyDecisions.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var data = try #require(root["data"] as? [String: Any])
        var items = try #require(data["items"] as? [[String: Any]])
        try edit(&items)
        data["items"] = items
        root["data"] = data
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// The `listMyReviews` fixture's body with `edit` applied to its queue,
    /// which is the bare `data` array.
    static func reviewsData(editingItems edit: (inout [[String: Any]]) throws -> Void = { _ in }) throws -> Data {
        let fixture = try FixtureAPI.fixture(named: Operations.ListMyReviews.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var items = try #require(root["data"] as? [[String: Any]])
        try edit(&items)
        root["data"] = items
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// The `getMyReview` fixture's body with `edit` applied to its review,
    /// the `data` object.
    static func reviewData(editing edit: (inout [String: Any]) throws -> Void = { _ in }) throws -> Data {
        let fixture = try FixtureAPI.fixture(named: Operations.GetMyReview.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var review = try #require(root["data"] as? [String: Any])
        try edit(&review)
        root["data"] = review
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// A change of fourteen renamed files, with no changed line, that this
    /// device may not approve.
    static func renamesReview() throws -> Data {
        try reviewData { review in
            review["approvable_here"] = false
            review["approvable_here_reason"] = "too_large_for_phone"
            let files = try #require(review["files"] as? [[String: Any]])
            let file = try #require(files.first)
            review["files"] = (0..<14).map { index in
                file.merging([
                    "index": index,
                    "path": "docs/renamed/part-\(index + 1).md",
                    "additions": 0,
                    "deletions": 0,
                ]) { $1 }
            }
            review["size"] = [
                "files": 14,
                "files_unknown": false,
                "changed_lines": 0,
                "truncated": false,
                "large_change": true,
            ] as [String: Any]
        }
    }

    /// A client that answers `listMyDecisions` with `data`.
    static func api(_ data: Data) -> some StrideAPI {
        FixtureAPI(replacing: [Operations.ListMyDecisions.id: data]).client
    }

    /// The list `data` decodes to, as the client reads it.
    static func list(_ data: Data) async throws -> List {
        try await api(data).listMyDecisions().ok.body.json.data
    }

    /// The fixture's cards, as the Now screen reads them.
    static func cards(editingItems edit: (inout [[String: Any]]) throws -> Void = { _ in }) async throws -> [NowCard] {
        try await list(data(editingItems: edit)).items.compactMap(NowCard.init)
    }

    /// The 409 a decision on the review 4812 (W101) meets when it changed
    /// first: `error` says how, `status` is the review's status then, and
    /// `name`, when someone decided it, says who, at `date`.
    nonisolated static func conflict(
        _ error: Components.Schemas.ReviewConflict._ErrorPayload.Value1Payload,
        status: Components.Schemas.ReviewState.ReviewStatusPayload.Value1Payload?,
        by name: String?,
        at date: Date = Date(timeIntervalSince1970: 1_795_000_000),
        message: String = "This review has already been decided."
    ) -> Components.Schemas.ReviewConflict {
        Components.Schemas.ReviewConflict(
            error: .init(value1: error),
            message: message,
            review: .init(
                taskId: 4812,
                identifier: "W101",
                reviewStatus: status.map { .init(value1: $0) },
                reviewRequestedAt: date,
                reviewedAt: name == nil ? nil : date,
                reviewedBy: name
            )
        )
    }
}

/// Live updates a test sends by hand.
struct ManualLive: LiveUpdating {
    let stream: AsyncStream<LiveUpdate>
    let continuation: AsyncStream<LiveUpdate>.Continuation

    init() {
        (stream, continuation) = AsyncStream.makeStream()
    }

    func updates(of topic: LiveTopic) async -> AsyncStream<LiveUpdate> {
        stream
    }
}

/// A connection a test switches on and off.
final class ConnectivitySwitch: Sendable {
    private let report = ReporterBox()
    private let startsOnline: Bool

    init(online: Bool) {
        startsOnline = online
    }

    var connectivity: Connectivity {
        Connectivity { [report, startsOnline] send in
            report.add(send)
            send(startsOnline)
            return {}
        }
    }

    /// Whether the model has started listening, so a change reaches it.
    var isListening: Bool { listeners > 0 }

    /// How many have started to follow the switch.
    var listeners: Int { report.all.count }

    /// Tells everything that follows the switch, as iOS does.
    func set(online: Bool) {
        for report in report.all { report(online) }
    }
}

/// Holds the reporters of everything that follows the switch behind a lock.
final class ReporterBox: Sendable {
    private let lock = OSAllocatedUnfairLock<[@Sendable (Bool) -> Void]>(initialState: [])

    func add(_ report: @escaping @Sendable (Bool) -> Void) {
        lock.withLock { $0.append(report) }
    }

    var all: [@Sendable (Bool) -> Void] { lock.withLock { $0 } }
}

/// A directory that stands for the app group container, removed with the object.
final class TemporaryContainer {
    let url: URL

    init() throws {
        url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Gives a request that should not set out, or an answer on its way, time to
/// do so, so a count after it is an upper bound too.
@MainActor
func settle() async {
    for _ in 0..<100 { await Task.yield() }
}

/// Waits up to five seconds for `condition`, and records an issue at the
/// caller when it never holds.
@MainActor
func waitUntil(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
    for _ in 0..<500 where !condition() {
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition(), "timed out", sourceLocation: sourceLocation)
}
