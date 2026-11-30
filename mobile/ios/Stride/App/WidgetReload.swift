import WidgetKit

/// Tells WidgetKit that what the widget reads has changed, so it asks for a
/// new entry now rather than at its next half-hour refresh.
enum WidgetReload {
    /// Reloads the decisions widget's timelines.
    static let decisions: @Sendable () -> Void = {
        WidgetCenter.shared.reloadTimelines(ofKind: DecisionsWidgetKind.name)
    }
}
