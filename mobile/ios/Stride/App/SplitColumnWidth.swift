import CoreGraphics

/// The list column's width in a three-column split view: the Agents tab's
/// list, or the review queue beside the review workspace, which the design
/// draws narrower so the spec and the diff keep their width (W2817).
struct SplitColumnWidth: Equatable, Sendable {
    let min: CGFloat
    let ideal: CGFloat
    let max: CGFloat

    /// The Agents tab's list of agents, targets or goals.
    static let status = SplitColumnWidth(min: 320, ideal: 375, max: 420)

    /// The review queue, 300 points in design TabletReview.
    static let reviewQueue = SplitColumnWidth(min: 280, ideal: 300, max: 360)
}
