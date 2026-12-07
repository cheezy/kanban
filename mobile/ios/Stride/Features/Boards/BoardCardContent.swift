import Foundation
import StrideKit

/// What one card of a board's column shows (design 6.9): its identifier,
/// priority, first label and title, and how many criteria, key files and
/// security notes it has. The server sends the counts only, never the text.
struct BoardCardContent: Identifiable, Equatable, Sendable {
    struct Label: Equatable, Sendable {
        let name: String
        let color: LabelColor
    }

    let id: Int
    let identifier: String
    let title: String
    let priority: Priority?
    let label: Label?
    let criteria: Int
    let keyFiles: Int
    let securityNotes: Int
    /// The id of the card's goal, or nil for a task with no goal. It may name
    /// a goal the column page's goals leave out, which shows the card loose
    /// (W3033).
    let parentID: Int?

    init(_ card: Components.Schemas.MeTaskCard) {
        id = card.id
        identifier = card.identifier
        title = card.title
        priority = (card.priority.value1?.rawValue ?? card.priority.value2).flatMap(Priority.init(rawValue:))
        label = card.label.map { label in
            Label(name: label.name, color: LabelColor(apiName: label.color.value1?.rawValue ?? label.color.value2 ?? ""))
        }
        criteria = card.criteriaCount
        keyFiles = card.keyFilesCount
        securityNotes = card.securityConsiderationsCount
        parentID = card.parentId
    }

    /// The counts in the order the card reads them: "3 criteria", "2 key
    /// files", then "2 security notes" or "No security notes". A task captured
    /// on a phone reads "0 criteria" and "0 key files".
    var counts: [LocalizedStringResource] {
        [
            .boardsCardCriteria(count: criteria),
            .boardsCardFiles(count: keyFiles),
            securityNotes > 0 ? .boardsCardSecurity(count: securityNotes) : .boardsNoSecurity,
        ]
    }
}
