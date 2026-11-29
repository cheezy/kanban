/// What the Goals side shows below its filter bar, for the chosen filter.
enum GoalsState: Equatable, Sendable {
    /// The filter's first answer is still on its way.
    case loading
    /// Offline, with nothing saved on the device for the filter.
    case nothingSaved
    /// No goal matches the filter.
    case empty
    case list
}
