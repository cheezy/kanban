import SwiftUI

/// A sidebar row's icon and title: beside each other, or at the
/// accessibility sizes the icon above the title, so the title has the
/// row's whole width. Beside its icon in the iPhone Duo's inner display's
/// sidebar, about 235 points wide, German "Jetzt" and "Boards" broke
/// mid-word at the largest text (D491, W2974).
struct SidebarLabelStyle: LabelStyle {
    let stacks: Bool

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if stacks {
            VStack(alignment: .leading, spacing: 4) {
                // As `Label` leaves it out beside the title, so VoiceOver
                // reads the title alone either way.
                configuration.icon
                    .accessibilityHidden(true)
                configuration.title
            }
        } else {
            Label(configuration)
        }
    }
}
