import Foundation
import StrideKit

/// What the "Why it's at risk" box says, from the server's structured reason,
/// never one the app works out: the slipped estimate, in the web's words, and
/// each stalled goal with its agents.
struct TargetRisk: Hashable, Sendable {
    /// The estimate and the target date, as the API's calendar dates, when
    /// the estimate slipped past the target date.
    let slippedEstimate: String?
    let slippedTargetDate: String?
    let stalled: [TargetStalledGoal]

    /// Nil when the server gives no reason, so no empty box shows.
    init?(_ risk: Components.Schemas.MeTargetRisk) {
        slippedEstimate = risk.slipped?.estimate
        slippedTargetDate = risk.slipped?.targetDate
        stalled = risk.stalled.map(TargetStalledGoal.init)
        guard slippedEstimate != nil || !stalled.isEmpty else { return nil }
    }

    var hasSlipped: Bool { slippedEstimate != nil }

    /// "Finishing at the current pace would land Dec 19, 2026, after the
    /// Dec 15, 2026 target. …", the web's sentence with each date as the
    /// locale writes it. Nil when nothing slipped or a date cannot be read.
    func slip(in locale: Locale) -> LocalizedStringResource? {
        guard
            let estimate = slippedEstimate.flatMap({ TargetRow.formattedDay($0, in: locale) }),
            let targetDate = slippedTargetDate.flatMap({ TargetRow.formattedDay($0, in: locale) })
        else { return nil }

        return .targetRiskSlip(estimate: estimate, targetDate: targetDate)
    }
}
