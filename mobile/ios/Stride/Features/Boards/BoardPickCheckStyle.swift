import SwiftUI

/// The Backlog check's button style: it never fades a check that cannot be
/// tapped, as `.plain` would, so a task picked with its goal keeps its full
/// stride-orange-ink fill and surface tick (W2814, W3034). The check draws
/// its own quieter ring when it cannot be tapped (`BoardPick.ring`).
struct BoardPickCheckStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
