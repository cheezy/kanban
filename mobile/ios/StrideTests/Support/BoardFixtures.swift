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

extension BoardFixtures {
    /// The fixture's column page with `edit` applied to its `data` object.
    static func columnData(
        editing edit: (inout [String: Any]) throws -> Void,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Data {
        let page = try #require(
            try FixtureAPI.boardsAcrossWorkspaces[Operations.GetMyBoardColumn.id],
            sourceLocation: sourceLocation
        )
        var body = try #require(
            try JSONSerialization.jsonObject(with: page) as? [String: Any],
            sourceLocation: sourceLocation
        )
        var data = try #require(body["data"] as? [String: Any], sourceLocation: sourceLocation)
        try edit(&data)
        body["data"] = data
        return try JSONSerialization.data(withJSONObject: body)
    }

    /// A Backlog card as the column page sends it, under the goal `goal`, or
    /// under none (W3033).
    static func card(
        _ id: Int,
        _ identifier: String,
        goal: Int?
    ) throws -> BoardCardContent {
        let json: [String: Any] = [
            "id": id,
            "identifier": identifier,
            "title": "Task \(identifier)",
            "type": "work",
            "priority": "medium",
            "status": "open",
            "needs_review": false,
            "position": id,
            "label": NSNull(),
            "parent_id": goal ?? NSNull(),
            "criteria_count": 0,
            "key_files_count": 0,
            "security_considerations_count": 0,
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        return BoardCardContent(try JSONDecoder().decode(Components.Schemas.MeTaskCard.self, from: data))
    }

    /// The goal G88, "Ship the Stride app", with `done` of `total` tasks done.
    static func goal(_ id: Int = 4790, _ identifier: String = "G88", done: Int = 2, total: Int = 7) -> BoardGoalContent {
        BoardGoalContent(id: id, identifier: identifier, title: "Ship the Stride app", done: done, total: total)
    }
}
