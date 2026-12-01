/// Where the review's buttons sit: pinned under the scrolled phone screen,
/// stacked at the end of it at the accessibility text sizes, or in the iPad
/// workspace's header above the spec and the diff (W2817).
enum ReviewBarPlacement: Equatable, Sendable {
    case pinned
    case stacked
    case header

    /// The workspace's buttons: in its header, or stacked one above the
    /// other after the spec at the accessibility text sizes, where two side
    /// by side would split their words.
    init(workspaceAt isAccessibilitySize: Bool) {
        self = isAccessibilitySize ? .stacked : .header
    }

    /// The phone's buttons: pinned under the scrolled screen, or stacked at
    /// the end of it at the accessibility text sizes, where a pinned bar
    /// would cover half the screen and split its words.
    init(phoneAt isAccessibilitySize: Bool) {
        self = isAccessibilitySize ? .stacked : .pinned
    }

    /// The inset of a notice or toast above the phone's pinned bar, which
    /// floats over the screen; above stacked buttons it takes the column.
    var noticeInset: Double { isPinned ? 12 : 0 }

    /// The widest a notice or toast above the phone's pinned bar grows: the
    /// review's readable column, which stacked buttons already sit in.
    var noticeMaxWidth: Double { isPinned ? 640 : .infinity }

    /// Stacked buttons come after the spec, and its file list, as the
    /// phone's come after the files: at the largest sizes the person reads
    /// the review before reaching them. Otherwise they sit under the header.
    var followsSpec: Bool { self == .stacked }

    /// Only the phone's bar is pinned under its scrolled screen.
    var isPinned: Bool { self == .pinned }

    /// The buttons sit side by side everywhere but stacked.
    var isSideBySide: Bool { self != .stacked }

    /// The UI tests and the audit filters find the pinned and stacked bar by
    /// `review-bottom-bar`, and the header's by its own name.
    var identifier: String { self == .header ? "review-workspace-actions" : "review-bottom-bar" }
}
