import StrideKit
import SwiftUI

/// "See the plans", the locked panel's link to the web's pricing page, shown
/// where the app says the plan stopped a decision: in the review screen's
/// notice and under the Request changes sheet's problem. It opens only the
/// fixed `StrideWeb.pricing` address, never one from an answer.
struct PlansLink: View {
    /// The link's accessibility identifier.
    let identifier: String

    var body: some View {
        Link(destination: StrideWeb.pricing) {
            HStack(spacing: 6) {
                Text(.signInLockedAction)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "arrow.up.forward")
                    .accessibilityHidden(true)
            }
        }
        // Orange ink, never faded, as a sheet's Cancel and Send.
        .buttonStyle(NavButtonStyle(weight: .semibold))
        .accessibilityAddTraits(.isLink)
        .accessibilityRemoveTraits(.isButton)
        .accessibilityIdentifier(identifier)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
#Preview("Light") {
    PlansLink(identifier: "plans")
        .padding()
        .background(ColorToken.bg.color)
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    PlansLink(identifier: "plans")
        .padding()
        .background(ColorToken.bg.color)
        .preferredColorScheme(.dark)
}
#endif
