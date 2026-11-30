import StrideKit
import SwiftUI
import WidgetKit

/// Picks the face for the widget's size. A tap outside a row opens Now.
struct DecisionsWidgetView: View {
    @Environment(\.widgetFamily) private var family

    let content: DecisionsWidgetContent

    var body: some View {
        DecisionsWidgetFace(content: content, size: DecisionsWidgetSize(family: family))
            .widgetURL(WidgetLink.now)
            .containerBackground(ColorToken.surface.color, for: .widget)
    }
}
