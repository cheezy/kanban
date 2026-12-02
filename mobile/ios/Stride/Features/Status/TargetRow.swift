import Foundation
import StrideKit

/// One target on the Targets list, as its row shows it: the status the server
/// worked out, never one the app computes, the target date and estimate, how
/// many of its tasks are done and how many goals it has, whether the
/// server lets the person open it, which decides whether the row opens the
/// Target screen, and whether it was archived.
struct TargetRow: Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    /// The server's status, or nil for a value this version does not know.
    let status: TargetStatus?
    /// The target date and the estimate, as the API's calendar dates.
    let targetDate: String
    let estimate: String?
    let progress: ProgressCounts
    let goalCount: Int
    /// The row opens its Target screen, so it shows a chevron: the server's
    /// `can_open`, true for the owner and for a read-only viewer who can
    /// reach the board of every member goal. A server from before W2975
    /// sends no `can_open` and answers the detail only to the owner, so
    /// then only the owner's row opens.
    let opens: Bool
    /// The server set the target's `archived_at`. A target whose
    /// `archived_at` is null, or missing as in older answers, is live.
    let isArchived: Bool

    init(_ target: Components.Schemas.MeTarget) {
        id = target.id
        name = target.name
        status = Self.status(of: target.status)
        targetDate = target.targetDate
        estimate = target.estimatedCompletionDate
        progress = ProgressCounts(total: target.total, done: target.completed)
        goalCount = max(target.goalCount, 0)
        opens = target.canOpen ?? target.owner
        isArchived = target.archivedAt != nil
    }

    /// The pill's words and colours. A status this version of the app does
    /// not know reads "Unknown status" in the backlog colours, rather than a
    /// guess at what it means.
    var pill: (label: LocalizedStringResource, tone: StatusTone) {
        guard let status else { return (.targetsStatusUnknown, .backlog) }

        return (status.label, status.tone)
    }

    /// The "Archived" pill shown after the status pill, or nil for a live
    /// target, which shows none. The list shows what the server lists; an
    /// archived target is labelled, never hidden.
    var archivedPill: (label: LocalizedStringResource, tone: StatusTone)? {
        isArchived ? (.targetsArchived, .backlog) : nil
    }

    /// The Target screen, for a row that opens; nil for any other.
    var route: AppRoute? { opens ? .target(id) : nil }

    /// "Due Dec 15, 2026 · est. Dec 19, 2026", or the due date alone when
    /// there is no estimate, each date as the locale writes it. Nil when the
    /// target date cannot be read.
    func dates(in locale: Locale) -> LocalizedStringResource? {
        guard let due = Self.formattedDay(targetDate, in: locale) else { return nil }
        guard let estimate = estimate.flatMap({ Self.formattedDay($0, in: locale) }) else {
            return .targetsDue(date: due)
        }

        return .targetsDueEstimate(date: due, estimate: estimate)
    }

    /// "6 of 20 tasks · 5 goals".
    func counts(in locale: Locale) -> String {
        [
            LocalizedStringResource.targetTaskProgress(done: progress.done, count: progress.total),
            .targetGoalCount(count: goalCount),
        ]
        .map { $0.resolved(in: locale) }
        .joined(separator: " · ")
    }

    // MARK: Helpers

    private static func status(of payload: Components.Schemas.MeTarget.StatusPayload) -> TargetStatus? {
        if let known = payload.value1 { return TargetStatus(rawValue: known.rawValue) }

        return payload.value2.flatMap(TargetStatus.init(rawValue:))
    }

    /// A calendar date ("2026-12-15") as the locale writes it, read and shown
    /// in UTC so no time zone moves it to another day. Nil when it cannot be
    /// read.
    static func formattedDay(_ day: String, in locale: Locale) -> String? {
        guard let date = try? Date(day, strategy: Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()) else {
            return nil
        }

        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)
        style.timeZone = .gmt
        return date.formatted(style)
    }
}
