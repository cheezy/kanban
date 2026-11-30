import SwiftUI
import WidgetKit

/// The Home Screen widget: what waits on the person, in the small and
/// medium sizes (design section 6.13).
struct DecisionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DecisionsWidgetKind.name, provider: DecisionsProvider()) { entry in
            DecisionsWidgetView(content: entry.content)
        }
        .configurationDisplayName(.widgetWaitingTitle)
        .description(.widgetGalleryDescription)
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
