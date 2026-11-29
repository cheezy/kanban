import Foundation

/// One of the three example notifications at the top of the prompt, written
/// as the server writes those pushes (`Kanban.Push.PayloadBuilder`).
struct NotifySample: Identifiable, Sendable {
    let id: Int
    let title: LocalizedStringResource
    /// The line under the title, for the first sample only.
    let body: LocalizedStringResource?
    /// The first sample says it arrived now.
    let isNewest: Bool

    /// How far in from each side the sample sits, so the older ones read as
    /// a stack behind the newest.
    var inset: CGFloat { CGFloat(id) * 8 }

    /// A review, an expired claim and a failed goal hook, newest first.
    static let all: [NotifySample] = [
        NotifySample(id: 0, title: .notifySampleReview(identifier: "W2701"), body: .notifySampleHoldsUp(count: 3), isNewest: true),
        NotifySample(id: 1, title: .notifySampleClaim(identifier: "W2702"), body: nil, isNewest: false),
        NotifySample(id: 2, title: .notifySampleHook(identifier: "G509"), body: nil, isNewest: false),
    ]
}
