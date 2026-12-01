/// What the file screen pushed over a review (on a phone, in a compact
/// window, or for a review opened outside the iPad's workspace) needs from
/// the router for F:
/// whether a sheet shows over the app, and whether the screen is out of
/// sight, under another screen or on a tab that is not shown.
struct ReviewFileKeys: Equatable, Sendable {
    let isShellSheetOpen: Bool
    let isCovered: Bool

    /// Shown, with no sheet over it, for previews.
    static let shown = ReviewFileKeys(isShellSheetOpen: false, isCovered: false)
}
