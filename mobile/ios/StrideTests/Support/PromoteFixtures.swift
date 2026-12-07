import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// The Boards fixtures the promote suites share (`PromoteTests`,
/// `GoalPromoteTests`): a server that records what it was sent, the Mobile
/// board loaded, and a promote answered as a test chooses.
@MainActor
enum PromoteFixtures {
    nonisolated static let promoteID = Operations.PromoteMyBoardTasks.id

    /// The Boards fixtures with `extra` replacing their answers, telling
    /// `sent` each request.
    nonisolated static func api(
        sent: HeardRequests = HeardRequests(),
        replacing extra: [String: Data] = [:],
        isOffline: @escaping @Sendable () -> Bool = { false },
        answering answer: @escaping @Sendable (String) -> Data? = { _ in nil },
        answeringPath pathAnswer: @escaping @Sendable (String, String) -> (status: Int, body: Data)? = { _, _ in nil },
        hold: @escaping @Sendable (String) async -> Void = { _ in }
    ) throws -> FixtureAPI {
        FixtureAPI(
            replacing: try FixtureAPI.boardsAcrossWorkspaces.merging(extra) { _, new in new },
            isOffline: isOffline,
            onSend: { sent.hear($0, $1) },
            answering: answer,
            answeringPath: pathAnswer,
            hold: hold
        )
    }

    /// The Mobile board's Backlog, which the person may change: D431 (4901)
    /// alone, G88 over W2714 (4902) and W2715 (4903), then W2716 (4904) and
    /// W2720 (4905) alone.
    static func loaded(
        _ api: FixtureAPI,
        connectivity: Connectivity = ConnectivitySwitch(online: true).connectivity
    ) async -> BoardsModel {
        let model = BoardsModel(api: api.client, connectivity: connectivity)
        await model.load()
        return model
    }

    /// The Backlog over two pages: the fixture's column, saying a second
    /// page waits, and that page, which holds W2799 (4999), a further task
    /// of goal `goal`. Answers each column ask with the page it names.
    static func answeringTwoPages(
        under goal: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> @Sendable (String, String) -> (status: Int, body: Data)? {
        let first = try BoardFixtures.columnData(editing: { data in
            data["next_page"] = 2
        }, sourceLocation: sourceLocation)
        let second = try BoardFixtures.columnData(editing: { data in
            let tasks = try #require(data["tasks"] as? [[String: Any]], sourceLocation: sourceLocation)
            var later = try #require(
                tasks.first { $0["parent_id"] as? Int == goal },
                sourceLocation: sourceLocation
            )
            later["id"] = 4999
            later["identifier"] = "W2799"
            data["tasks"] = [later]
            data["page"] = 2
            data["next_page"] = NSNull()
        }, sourceLocation: sourceLocation)
        return { operation, path in
            guard operation == Operations.GetMyBoardColumn.id else { return nil }
            return (200, path.contains("page=2") ? second : first)
        }
    }

    /// The fixture's column as a first page with no card of goal `goal`
    /// and no goal, saying a second page waits.
    static func firstPage(
        without goal: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Data {
        try BoardFixtures.columnData(editing: { data in
            let tasks = try #require(data["tasks"] as? [[String: Any]], sourceLocation: sourceLocation)
            data["tasks"] = tasks.filter { $0["parent_id"] as? Int != goal }
            data["goals"] = [[String: Any]]()
            data["next_page"] = 2
        }, sourceLocation: sourceLocation)
    }

    /// A promote answered with `status` and `body`.
    nonisolated static func answeringPromote(
        _ status: Int,
        _ body: String
    ) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        { operation, _ in operation == promoteID ? (status, Data(body.utf8)) : nil }
    }
}
