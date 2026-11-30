import WidgetKit

/// Which face the widget draws, from the size WidgetKit gives it.
enum DecisionsWidgetSize: Hashable, Sendable {
    case small
    case medium

    /// The medium face for the medium widget, and the small face otherwise:
    /// the widget offers only those two sizes.
    init(family: WidgetFamily) {
        self = family == .systemMedium ? .medium : .small
    }
}
