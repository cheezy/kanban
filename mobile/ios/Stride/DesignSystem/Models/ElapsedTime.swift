import Foundation

/// How long something has waited, in its largest unit of days, hours or
/// minutes: "2m" when `width` is narrow, "2 minutes" when it is wide, for
/// VoiceOver. A start later than `now`, from a clock behind the server's,
/// reads as no time at all. Decision cards and the Goal screen's task rows
/// share it, so the two read alike.
enum ElapsedTime {
    static func text(
        since: Date,
        at now: Date,
        in locale: Locale,
        width: Duration.UnitsFormatStyle.UnitWidth = .narrow
    ) -> String {
        let style = Duration.UnitsFormatStyle(
            allowedUnits: [.days, .hours, .minutes],
            width: width,
            maximumUnitCount: 1
        )
        return waited(since: since, at: now).formatted(style.locale(locale))
    }

    /// The same with the minutes kept past an hour, for a step a person
    /// watches: "8 min", "1 hr, 15 min", with only the whole minutes that
    /// have passed. From a day on it is what `text` says, in the nearest day,
    /// as the Goal screen says it of the same task.
    static func detailed(
        since: Date,
        at now: Date,
        in locale: Locale,
        width: Duration.UnitsFormatStyle.UnitWidth = .abbreviated
    ) -> String {
        let waited = waited(since: since, at: now)
        guard waited < .seconds(86_400) else { return text(since: since, at: now, in: locale, width: width) }

        let style = Duration.UnitsFormatStyle(
            allowedUnits: [.hours, .minutes],
            width: width,
            maximumUnitCount: 2,
            fractionalPart: .hide(rounded: .down)
        )
        return waited.formatted(style.locale(locale))
    }

    private static func waited(since: Date, at now: Date) -> Duration {
        .seconds(max(0, now.timeIntervalSince(since)))
    }
}
