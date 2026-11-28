import Foundation
import StrideKit

/// What the read-only task shows, built from the server's answer. The server's
/// text is kept as it came, to be shown as plain text; blank lines and blank
/// notes are dropped so an empty section says so instead of showing nothing.
struct TaskDetailContent: Hashable, Sendable {
    let taskID: Int
    let boardID: Int
    let identifier: String
    let title: String
    let priority: Priority?
    /// The column's name, which the board's owner chose.
    let column: String
    /// Nil when the task has none.
    let description: String?
    /// One criterion per line of `acceptance_criteria`.
    let criteria: [String]
    /// In the task's order.
    let keyFiles: [TaskKeyFile]
    let securityNotes: [String]
    /// The last 20, oldest first.
    let comments: [TaskCommentRow]
    /// The task has comments older than these, which only the web shows.
    let hasMoreComments: Bool
    let isArchived: Bool
}

extension TaskDetailContent {
    init(_ detail: Components.Schemas.MeTaskDetail) {
        taskID = detail.id
        boardID = detail.boardId
        identifier = detail.identifier
        title = detail.title
        priority = (detail.priority.value1?.rawValue ?? detail.priority.value2).flatMap(Priority.init(rawValue:))
        column = detail.column.name
        description = Self.nonBlank(detail.description)
        criteria = Self.lines(detail.acceptanceCriteria)
        keyFiles = detail.keyFiles
            .enumerated()
            .sorted { ($0.element.position ?? $0.offset, $0.offset) < ($1.element.position ?? $1.offset, $1.offset) }
            .map { TaskKeyFile(path: $0.element.filePath, note: Self.nonBlank($0.element.note)) }
        securityNotes = detail.securityConsiderations.compactMap(Self.nonBlank)
        comments = detail.comments.map { comment in
            TaskCommentRow(
                id: comment.id,
                author: Self.nonBlank(comment.authorAgentName) ?? comment.authorName,
                content: comment.content,
                postedAt: comment.insertedAt
            )
        }
        hasMoreComments = detail.hasMoreComments
        isArchived = detail.archivedAt != nil
    }

    /// The text's lines with something on them, trimmed.
    static func lines(_ text: String?) -> [String] {
        (text ?? "").split(whereSeparator: \.isNewline).compactMap { nonBlank(String($0)) }
    }

    /// The text trimmed, or nil when nothing is left.
    static func nonBlank(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
