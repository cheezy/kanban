/// The decision toast's shadow: a toast floating over the phone's screen
/// casts one, and a toast drawn in line, as the iPad workspace draws it,
/// none, since the shadow's glow, light in dark mode, lay behind the text
/// above it and failed its contrast (W2817).
enum DecisionToastShadow {
    /// The opacity of the ink the shadow is drawn in.
    static func opacity(floats: Bool) -> Double {
        floats ? 0.18 : 0
    }
}
