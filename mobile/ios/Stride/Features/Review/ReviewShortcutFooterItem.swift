import Foundation

/// One entry of the workspace's shortcut line: J and K share one, as the
/// design writes them, and F, A and R have one each.
struct ReviewShortcutFooterItem: Identifiable, Equatable {
    let shortcuts: [ReviewShortcut]
    let title: LocalizedStringResource

    var id: [ReviewShortcut] { shortcuts }

    /// The keys' caps, in order.
    var caps: [String] { shortcuts.map(\.cap) }

    static let all: [ReviewShortcutFooterItem] = [
        ReviewShortcutFooterItem(shortcuts: [.next, .previous], title: .reviewShortcutNextPrevious),
        ReviewShortcutFooterItem(shortcuts: [.nextFile], title: ReviewShortcut.nextFile.title),
        ReviewShortcutFooterItem(shortcuts: [.approve], title: ReviewShortcut.approve.title),
        ReviewShortcutFooterItem(shortcuts: [.requestChanges], title: ReviewShortcut.requestChanges.title),
    ]
}
