import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// The shared boards fixtures (`FixtureAPI.boardsAcrossWorkspaces`), edited
/// for one test.
enum BoardFixtures {
    /// The fixture's board list with `edit` applied to its boards, the `data`
    /// array.
    static func listData(
        editing edit: (inout [[String: Any]]) throws -> Void,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Data {
        let list = try #require(
            try FixtureAPI.boardsAcrossWorkspaces[Operations.ListMyBoards.id],
            sourceLocation: sourceLocation
        )
        var body = try #require(
            try JSONSerialization.jsonObject(with: list) as? [String: Any],
            sourceLocation: sourceLocation
        )
        var boards = try #require(body["data"] as? [[String: Any]], sourceLocation: sourceLocation)
        try edit(&boards)
        body["data"] = boards
        return try JSONSerialization.data(withJSONObject: body)
    }
}
