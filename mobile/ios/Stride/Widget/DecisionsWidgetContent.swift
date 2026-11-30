import Foundation
import StrideKit

/// What the widget shows, made from the decisions list the app last cached:
/// how many decisions wait, how many are reviews and problems, and the first
/// three as rows (design section 6.13). It keeps only counts, identifiers,
/// kinds and links, never a title, so nothing an Organization hides reaches
/// the Home Screen. The views only draw it.
struct DecisionsWidgetContent: Hashable, Sendable {
    typealias List = Components.Schemas.DecisionList

    /// How many rows the medium widget lists.
    static let rowLimit = 3
    /// How old a cached list may be before the widget says when it was read.
    static let staleAfter: TimeInterval = 24 * 60 * 60

    let state: DecisionsWidgetState
    /// Every decision waiting, counted by the server before its 100-item cap;
    /// nil when the widget has no list.
    let count: Int?
    let reviews: Int
    let problems: Int
    /// The first decisions of a kind this build knows, in the server's order.
    let rows: [DecisionsWidgetRow]
    /// When the app fetched the list.
    let fetchedAt: Date?
    /// When the entry was made, which the list's age is measured to.
    let madeAt: Date?

    init(
        state: DecisionsWidgetState,
        count: Int? = nil,
        reviews: Int = 0,
        problems: Int = 0,
        rows: [DecisionsWidgetRow] = [],
        fetchedAt: Date? = nil,
        madeAt: Date? = nil
    ) {
        self.state = state
        self.count = count.map { max(0, $0) }
        self.reviews = reviews
        self.problems = problems
        self.rows = Array(rows.prefix(Self.rowLimit))
        self.fetchedAt = fetchedAt
        self.madeAt = madeAt
    }

    init(list: List, fetchedAt: Date, at now: Date) {
        let known = list.items.compactMap(DecisionsWidgetRow.init)

        self.init(
            state: .decisions,
            count: list.summary.waiting,
            reviews: known.filter { $0.kind == .review }.count,
            problems: known.filter { $0.kind.isProblem }.count,
            rows: known,
            fetchedAt: fetchedAt,
            madeAt: now
        )
    }

    static let signedOut = Self(state: .signedOut)
    static let notLoaded = Self(state: .notLoaded)
    static let unavailable = Self(state: .unavailable)

    /// Whether the list was fetched more than a day before the entry.
    var isStale: Bool {
        guard let fetchedAt, let madeAt else { return false }

        return madeAt.timeIntervalSince(fetchedAt) > Self.staleAfter
    }

    /// The rows the medium widget has room for: one fewer while stale, as
    /// the line saying how old the list is takes the last row's place.
    var visibleRows: [DecisionsWidgetRow] {
        isStale ? Array(rows.prefix(Self.rowLimit - 1)) : rows
    }

    /// The line shown in place of the decisions: sign in, open the app, or
    /// nothing waits. Nil when there are decisions, or nothing can be read.
    var message: LocalizedStringResource? {
        switch state {
        case .signedOut: .widgetSignedOut
        case .notLoaded: .widgetOpenApp
        case .decisions: count == 0 ? .nowEmpty : nil
        case .unavailable: nil
        }
    }

    /// The count, in the locale's digits.
    func countText(in locale: Locale) -> String? {
        count.map { $0.formatted(.number.locale(locale)) }
    }

    /// "1 review · 3 problems", either part alone when the other is none, and
    /// nil when both are.
    func countsLine(in locale: Locale) -> String? {
        let reviewsText = reviews > 0 ? LocalizedStringResource.widgetReviews(count: reviews).resolved(in: locale) : nil
        let problemsText = problems > 0 ? LocalizedStringResource.widgetProblems(count: problems).resolved(in: locale) : nil

        switch (reviewsText, problemsText) {
        case let (reviewsText?, problemsText?):
            return LocalizedStringResource.widgetCounts(reviews: reviewsText, problems: problemsText).resolved(in: locale)
        case let (reviewsText?, nil):
            return reviewsText
        case let (nil, problemsText?):
            return problemsText
        case (nil, nil):
            return nil
        }
    }

    /// "Updated 1d ago" while the list is stale, else nil.
    func staleLine(in locale: Locale) -> String? {
        guard isStale, let fetchedAt, let madeAt else { return nil }

        let age = ElapsedTime.text(since: fetchedAt, at: madeAt, in: locale)
        return LocalizedStringResource.widgetUpdated(age: age).resolved(in: locale)
    }

    /// The small widget's line under its count: how old the list is while
    /// stale, else the counts by kind.
    func detail(in locale: Locale) -> String? {
        staleLine(in: locale) ?? countsLine(in: locale)
    }

    /// Whether the widget shows a count: only when it has a list.
    var showsCount: Bool { state == .decisions }

    /// The small widget's last line: the detail when there is one, else the
    /// message, as "Nothing waiting on you" under a count of 0.
    func smallNote(in locale: Locale) -> String? {
        detail(in: locale) ?? message?.resolved(in: locale)
    }

    /// The medium widget's line under its rows: how old the list is while
    /// stale, else the message.
    func mediumNote(in locale: Locale) -> String? {
        staleLine(in: locale) ?? message?.resolved(in: locale)
    }
}
