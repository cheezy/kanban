import Foundation
import StrideKit

/// One decision on the medium widget: its kind's dot, its identifier and its
/// kind with how many tasks it holds up, as "W2701 Review · holds up 3".
///
/// It keeps no title. The widget shows only an item's structured fields
/// (design section 9.4), which also keeps an Organization's hidden titles
/// (`hide_titles_in_notifications`) off the Home Screen, since the API does
/// not tell the app whether they are hidden.
struct DecisionsWidgetRow: Identifiable, Hashable, Sendable {
    typealias Item = Components.Schemas.DecisionItem

    let id: String
    let kind: DecisionKind
    /// Nil for Ready is empty, which is about a board, not a task.
    let identifier: String?
    let holdsUp: Int
    /// What a tap opens: the decision's push route, or Now.
    let link: URL

    var dot: ColorToken { kind.color }

    init(id: String, kind: DecisionKind, identifier: String?, holdsUp: Int, link: URL) {
        self.id = id
        self.kind = kind
        self.identifier = identifier
        self.holdsUp = max(0, holdsUp)
        self.link = link
    }

    /// Nil for a kind this build does not know, which the widget skips as
    /// Now does.
    init?(_ item: Item) {
        guard let kind = item.kind.value1.flatMap({ DecisionKind(rawValue: $0.rawValue) }) else { return nil }

        self.init(
            id: item.id,
            kind: kind,
            identifier: item.summary.identifier,
            holdsUp: item.holdsUp ?? 0,
            link: Self.link(kind: kind, taskID: item.taskId, boardID: item.boardId)
        )
    }

    /// The row's words after its identifier: the kind, and how many tasks it
    /// holds up when it holds any.
    func phrase(in locale: Locale) -> String {
        let kindLabel = kind.label.resolved(in: locale)
        guard holdsUp > 0 else { return kindLabel }

        let holds = LocalizedStringResource.decisionHoldsUp(count: holdsUp).resolved(in: locale)
        return LocalizedStringResource.widgetRow(kind: kindLabel, holdsUp: holds).resolved(in: locale)
    }

    /// The address of a row's tap: the keys of the decision's push, so it
    /// opens what the push would, or Now for a kind without a push or an item
    /// without a task.
    static func link(kind: DecisionKind, taskID: Int?, boardID: Int) -> URL {
        guard let push = kind.pushKind, let taskID else { return WidgetLink.now }

        return WidgetLink.decision([
            "kind": push.rawValue,
            "task_id": String(taskID),
            "board_id": String(boardID)
        ])
    }
}
