import Foundation
import SwiftUI

/// A key the review screens answer with a hardware keyboard (design
/// TabletReview's footer): J and K step through the queue, F shows the next
/// file, A approves through the same Face ID or Touch ID as the button, and
/// R opens Request changes. None takes a modifier.
enum ReviewShortcut: CaseIterable, Hashable, Sendable {
    case next
    case previous
    case nextFile
    case approve
    case requestChanges

    /// The key, as SwiftUI reads it.
    var key: Character {
        switch self {
        case .next: "j"
        case .previous: "k"
        case .nextFile: "f"
        case .approve: "a"
        case .requestChanges: "r"
        }
    }

    /// The key's cap in the footer: the letter in capitals.
    var cap: String { String(key).uppercased() }

    var keyEquivalent: KeyEquivalent { KeyEquivalent(key) }

    /// The ⌘ menu's name for it.
    var title: LocalizedStringResource {
        switch self {
        case .next: .reviewShortcutNext
        case .previous: .reviewShortcutPrevious
        case .nextFile: .diffNextFile
        case .approve: .reviewApprove
        case .requestChanges: .reviewRequestChanges
        }
    }
}
