import WidgetKit

extension DecisionsWidgetEntry: TimelineEntry {}

/// Gives WidgetKit the widget's entries from what the app left in the app
/// group, read through `DecisionsWidgetLoader`. It logs nothing.
struct DecisionsProvider: TimelineProvider {
    private let loader = DecisionsWidgetLoader.live()

    /// Shown while the widget loads, and in the gallery before an entry:
    /// only the title, so no one's decisions are ever a placeholder.
    func placeholder(in context: Context) -> DecisionsWidgetEntry {
        DecisionsWidgetEntry(date: .now, content: .unavailable)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (DecisionsWidgetEntry) -> Void) {
        let loader = loader
        Task {
            completion(await loader.entry(at: .now))
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<DecisionsWidgetEntry>) -> Void) {
        let loader = loader
        Task {
            let now = Date.now
            let entry = await loader.entry(at: now)
            completion(Timeline(entries: [entry], policy: .after(DecisionsWidgetLoader.nextRefresh(after: now))))
        }
    }
}
