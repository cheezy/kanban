/// The bars whose bands a screen's audit excuses, which
/// `XCUIApplication.auditedPart(of:excusing:)` leaves out of the part it
/// judges in full (W2969).
enum ExcusedBars {
    /// A tab bar and the band over it, as on most screens.
    case tab
    /// A navigation bar over the top too, as `isUnderBarsContrast` excuses.
    case navigationAndTab
    /// Neither, as in a sheet that covers the screen's bars.
    case none
}
