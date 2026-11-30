import Foundation

/// Names one cached response and the type it decodes to.
public struct CacheKey<Value: Codable & Sendable>: Hashable, Sendable {
    let kind: CacheKind
    let itemID: String
    /// The key of the entry this one belongs to.
    let parentKey: String?
    /// The list of its parent's this response was read from; storing it drops
    /// the parent's entries of any other generation.
    let generation: String?

    init(kind: CacheKind, itemID: String, parentKey: String? = nil, generation: String? = nil) {
        self.kind = kind
        self.itemID = itemID
        self.parentKey = parentKey
        self.generation = generation
    }

    var key: String { Self.key(kind, itemID) }

    static func key(_ kind: CacheKind, _ itemID: String) -> String {
        "\(kind.rawValue)/\(itemID)"
    }
}

extension CacheKey where Value == Components.Schemas.DecisionList {
    /// The person's decisions list, from `GET /api/me/decisions`.
    public static var decisions: Self { Self(kind: .decisions, itemID: "me") }
}

extension CacheKey where Value == [Components.Schemas.DecisionItem] {
    /// The person's pending reviews in the server's order, from
    /// `GET /api/me/reviews`.
    public static var reviewQueue: Self { Self(kind: .reviewQueue, itemID: "me") }
}

extension CacheKey where Value == Components.Schemas.ReviewDetail {
    /// One review, from `GET /api/me/reviews/{task_id}`.
    public static func review(taskID: Int) -> Self {
        Self(kind: .review, itemID: String(taskID))
    }
}

extension CacheKey where Value == Components.Schemas.ReviewFileDiff {
    /// One of a review's files, from `GET /api/me/reviews/{task_id}/files/{index}`.
    ///
    /// The files version is part of the key, so a file read from an older list
    /// is never shown beside a newer review, and storing a file of one version
    /// drops the review's files of the others.
    public static func reviewFile(taskID: Int, index: Int, filesVersion: String) -> Self {
        Self(
            kind: .reviewFile,
            itemID: "\(taskID)/\(index)/\(filesVersion)",
            parentKey: CacheKey<Components.Schemas.ReviewDetail>.key(.review, String(taskID)),
            generation: filesVersion
        )
    }
}

extension CacheKey where Value == Components.Schemas.MeTaskDetail {
    /// One read-only task, from `GET /api/me/tasks/{id}`.
    public static func task(taskID: Int) -> Self {
        Self(kind: .task, itemID: String(taskID))
    }
}

extension CacheKey where Value == [Components.Schemas.MeBoard] {
    /// Every board the person can see, from `GET /api/me/boards`.
    public static var boards: Self { Self(kind: .boards, itemID: "me") }
}

extension CacheKey where Value == Components.Schemas.MeAgents {
    /// The person's agents and the open goals they work on, from
    /// `GET /api/me/agents` or the `me:agents` channel.
    public static var agents: Self { Self(kind: .agents, itemID: "me") }
}

extension CacheKey where Value == [Components.Schemas.MeTarget] {
    /// The person's targets, soonest target date first, from
    /// `GET /api/me/targets`.
    public static var targets: Self { Self(kind: .targets, itemID: "me") }
}

extension CacheKey where Value == Components.Schemas.MeTargetDetail {
    /// One target the person owns, with its goals and risk, from
    /// `GET /api/me/targets/{id}`.
    public static func target(id: Int) -> Self {
        Self(kind: .target, itemID: String(id))
    }
}

extension CacheKey where Value == Components.Schemas.MeGoalDetail {
    /// One goal on a board the person can see, with its tasks by column,
    /// from `GET /api/me/goals/{id}`.
    public static func goal(id: Int) -> Self {
        Self(kind: .goal, itemID: String(id))
    }
}

extension CacheKey where Value == Components.Schemas.MeColumnPage {
    /// The first page of one board's column, from
    /// `GET /api/me/boards/{id}/columns/{name}`, keyed by the name asked for.
    public static func boardColumn(boardID: Int, column: String) -> Self {
        Self(kind: .boardColumn, itemID: "\(boardID)/\(column)")
    }
}

extension CacheKey where Value == Components.Schemas.MeGoalList {
    /// The first page of one filter of the Goals list, newest first, with
    /// every filter's count, from `GET /api/me/goals`.
    public static func goals(filter: Operations.ListMyGoals.Input.Query.FilterPayload) -> Self {
        Self(kind: .goals, itemID: filter.rawValue)
    }
}

extension CacheKey where Value == Components.Schemas.NotificationSettings {
    /// The person's push settings, from `GET /api/me/notification_settings`.
    public static var notificationSettings: Self { Self(kind: .settings, itemID: "notifications") }
}

extension CacheKey where Value == Components.Schemas.Me {
    /// The person, their Organization and this device, from `GET /api/me`.
    public static var me: Self { Self(kind: .settings, itemID: "me") }
}
