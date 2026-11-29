import Foundation
import StrideKit

/// What the Target screen shows of one target: the header the Targets row
/// shows too, the "Why it's at risk" box when the server gives an at-risk
/// target a reason, the progress and its two readings, and one row per goal.
/// Every status and reason is the server's, never one the app works out.
struct TargetDetailContent: Hashable, Sendable {
    /// The name, the status pill, the dates and the task progress.
    let header: TargetRow
    /// The box's content, only for an at-risk target whose estimate slipped
    /// or that has stalled goals. A missed or on-track target shows none.
    let risk: TargetRisk?
    let goals: [TargetGoalRow]
    /// The server says the estimate slipped past the target date, so the
    /// estimated finish reads in the at-risk colour.
    let estimateSlipped: Bool

    init(_ detail: Components.Schemas.MeTargetDetail) {
        let header = TargetRow(detail.target)
        let risk = detail.risk.flatMap(TargetRisk.init)
        self.header = header
        self.risk = header.status == .atRisk ? risk : nil
        goals = detail.goals.map(TargetGoalRow.init)
        estimateSlipped = risk?.hasSlipped ?? false
    }

    /// "30% · 6 of 20 tasks", the percent as the locale writes it.
    func workDone(in locale: Locale) -> String {
        let progress = header.progress
        let share = progress.total > 0 ? Double(progress.done) / Double(progress.total) : 0
        return [
            share.formatted(.percent.precision(.fractionLength(0)).locale(locale)),
            LocalizedStringResource.targetTaskProgress(done: progress.done, count: progress.total).resolved(in: locale),
        ]
        .joined(separator: " · ")
    }

    /// The estimate as the locale writes it, or nil when there is none, so
    /// the row is left out.
    func estimatedFinish(in locale: Locale) -> String? {
        header.estimate.flatMap { TargetRow.formattedDay($0, in: locale) }
    }

    /// "1 of 2 done", beside the Goals heading.
    var goalsSummary: LocalizedStringResource {
        .progressDone(done: goals.count(where: \.isDone), count: goals.count)
    }

    /// The target has no goals yet, so the list shows the empty line.
    var showsNoGoals: Bool { goals.isEmpty }
}
