import SwiftUI

/// A minute the agents list shows, and whether the app is in front then: the
/// lights age as either changes, so they are right at once on coming back.
struct ShownMinute: Equatable {
    let date: Date
    let phase: ScenePhase
}
