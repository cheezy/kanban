import SwiftUI

/// The widget's face for its size, with its text capped. A widget's size is
/// fixed, so text stops growing at `largestText`, where the faces still fit
/// by leaving parts out.
struct DecisionsWidgetFace: View {
    /// The largest text size the widget draws at, whatever the device's.
    static let largestText = DynamicTypeSize.xxLarge

    let content: DecisionsWidgetContent
    let size: DecisionsWidgetSize

    var body: some View {
        Group {
            switch size {
            case .small:
                DecisionsSmallView(content: content)
            case .medium:
                DecisionsMediumView(content: content)
            }
        }
        .dynamicTypeSize(...Self.largestText)
    }
}
