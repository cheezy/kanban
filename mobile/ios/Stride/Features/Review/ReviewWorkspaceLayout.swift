/// How the iPad review workspace lays out its spec and its file: side by
/// side, as the design draws it on an iPad lying down, or one above the
/// other where the detail column is too narrow for two readable columns,
/// as upright, and at the accessibility text sizes (W2817).
enum ReviewWorkspaceLayout: Equatable, Sendable {
    case sideBySide
    case stacked

    /// The narrowest detail column that still gives the spec and the diff
    /// a readable width each. An 11-inch iPad lying down, with the sidebar
    /// and the queue beside it, leaves the detail 599 points (W2817).
    static let sideBySideWidth: Double = 560

    init(width: Double, isAccessibilitySize: Bool) {
        self = !isAccessibilitySize && width >= Self.sideBySideWidth ? .sideBySide : .stacked
    }

    /// The space around the columns and between them, as the design draws it.
    static let padding: Double = 24
    static let gap: Double = 16

    /// The spec column's width in a detail column `width` wide: 0.85 parts
    /// of the two columns' 2, the diff taking the other 1.15.
    static func specWidth(in width: Double) -> Double {
        max(0, width - 2 * padding - gap) * 0.85 / 2
    }

    /// The narrowest spec column that still holds two verdict tiles side by
    /// side: in a narrower one each tile's name broke into syllables, so
    /// the tiles go one to a row (W2817).
    static let twoTileSpecWidth: Double = 320

    /// Whether the verdict tiles go one to a row in a detail column
    /// `width` wide laid out as `self`: side by side, the spec is narrow.
    func tilesInOneColumn(in width: Double) -> Bool {
        self == .sideBySide && Self.specWidth(in: width) < Self.twoTileSpecWidth
    }
}
