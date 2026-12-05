/// How a screen lays out in an iPad's regular width, which the iPad test
/// proves from its two drawings, upright and lying down.
enum PadLayout: Sendable, Equatable {
    /// Its content keeps to a centred column at most this many points wide.
    case column(Int)
    /// Its content spreads wider than any readable column.
    case fills
    /// A sheet over the iPad's screen. It is drawn across the whole window,
    /// where the iPad shows it in a narrower form sheet, so the drawings
    /// prove its theme and no layout.
    case sheet
    /// The shell: it draws the sidebar's layout, which differs from the
    /// tab bar's that a compact width of the same size draws.
    case sidebar
}
