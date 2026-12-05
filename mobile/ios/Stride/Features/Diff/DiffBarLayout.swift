/// How the file screen's bar lays out Back to verdicts, Previous file and
/// Next file: side by side, pinned under the diff, or stacked, each on its
/// own line, at the accessibility text sizes, where the bar ends the
/// scrolled diff, and in a window too narrow for the three (W2819).
enum DiffBarLayout: Equatable, Sendable {
    case sideBySide
    case stacked

    /// The narrowest bar that keeps the three side by side: 375 points, a
    /// standard iPhone's width. Narrower, as in an iPad's 320-point window
    /// or on a 375-point iPhone with Display Zoom on, which lays out 320
    /// points wide, the two worded buttons have 86 points each for their words
    /// once Previous file has taken its tap target, and at the largest text
    /// below the accessibility sizes the Spanish "veredictos" measures 99
    /// and "Siguiente" 90, so each broke in the middle of the word. At 375
    /// points each has 113.5, and Next file's words 91.5 beside its 16-point
    /// chevron and 6-point gap, which "Siguiente" fits by under 2 points
    /// (CoreText, the variable Geist at weight 500); `DiffBarLayoutTests`
    /// measures every word of both buttons against that room,
    /// `wordsFitAtTheNarrowestSideBySide`. The
    /// iPhone Duo's outer display, whose tabs stand in a column down its
    /// right edge, still gives the pinned bar the window's 466 points
    /// (measured on iOS 27.2), so it stays side by side there.
    static let sideBySideWidth: Double = 375

    /// `width` is the bar's, nil until it has been measured; `inline` is the
    /// bar at the end of the scrolled diff, which always stacks.
    init(width: Double?, inline: Bool) {
        let fits = (width ?? Self.sideBySideWidth) >= Self.sideBySideWidth
        self = !inline && fits ? .sideBySide : .stacked
    }
}
