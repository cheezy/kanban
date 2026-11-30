#if DEBUG
import Foundation
import StrideKit

/// The widget's states as the previews and the drawing tests show them, with
/// the rows of the design's widget artboard.
enum DecisionsWidgetSamples {
    static let madeAt = Date(timeIntervalSince1970: 1_800_000_000)

    static let rows = [
        DecisionsWidgetRow(
            id: "review-2701",
            kind: .review,
            identifier: "W2701",
            holdsUp: 3,
            link: DecisionsWidgetRow.link(kind: .review, taskID: 2701, boardID: 7)
        ),
        DecisionsWidgetRow(
            id: "released-2702",
            kind: .released,
            identifier: "W2702",
            holdsUp: 0,
            link: DecisionsWidgetRow.link(kind: .released, taskID: 2702, boardID: 7)
        ),
        DecisionsWidgetRow(
            id: "hook_failed-509",
            kind: .hookFailed,
            identifier: "G509",
            holdsUp: 1,
            link: DecisionsWidgetRow.link(kind: .hookFailed, taskID: 509, boardID: 7)
        )
    ]

    static let waiting = DecisionsWidgetContent(
        state: .decisions,
        count: 4,
        reviews: 2,
        problems: 2,
        rows: rows,
        fetchedAt: madeAt.addingTimeInterval(-5 * 60),
        madeAt: madeAt
    )

    static let stale = DecisionsWidgetContent(
        state: .decisions,
        count: 4,
        reviews: 2,
        problems: 2,
        rows: rows,
        fetchedAt: madeAt.addingTimeInterval(-26 * 60 * 60),
        madeAt: madeAt
    )

    static let empty = DecisionsWidgetContent(
        state: .decisions,
        count: 0,
        fetchedAt: madeAt.addingTimeInterval(-5 * 60),
        madeAt: madeAt
    )
}
#endif
