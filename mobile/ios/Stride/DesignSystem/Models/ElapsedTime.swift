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
        let waited = max(0, now.timeIntervalSince(since))
        return Duration.seconds(waited).formatted(style.locale(locale))
    }
}
