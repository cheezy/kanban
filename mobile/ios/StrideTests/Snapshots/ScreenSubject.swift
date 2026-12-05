import SwiftUI

/// A screen ready to draw, and the check that it still shows its state.
@MainActor
struct ScreenSubject {
    let view: AnyView
    /// Whether the screen's model is in the state the case names. The suite
    /// asks before the first drawing, and again after the last for a change
    /// drawing itself makes, as an `onAppear` can. Nothing suspends between
    /// the drawings, so a drawn view's `.task` runs only after them.
    let holds: @MainActor () -> Bool
    /// What must outlive the drawings, such as a cache's directory.
    private let retained: [Any]

    init(_ view: some View, retaining retained: [Any] = [], holds: @escaping @MainActor () -> Bool) {
        self.view = AnyView(view)
        self.retained = retained
        self.holds = holds
    }

    /// A screen with no model, which has no state to leave.
    static func fixed(_ view: some View) -> ScreenSubject {
        ScreenSubject(view) { true }
    }
}
