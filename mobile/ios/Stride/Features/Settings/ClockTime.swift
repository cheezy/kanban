import Foundation

/// A time on the clock, as the server keeps quiet hours: "22:00", with no
/// date and no zone.
struct ClockTime: Hashable, Sendable {
    let hour: Int
    let minute: Int

    init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    /// Reads the server's "HH:MM", or "HH:MM:SS" with the seconds dropped;
    /// nil for any other form.
    init?(server: String) {
        let parts = server.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard
            (2...3).contains(parts.count),
            let hour = parts.first ?? nil, (0..<24).contains(hour),
            let minute = parts.dropFirst().first ?? nil, (0..<60).contains(minute)
        else { return nil }

        self.init(hour: hour, minute: minute)
    }

    /// The time `date` shows on the clock in `zone`.
    init(date: Date, in zone: TimeZone) {
        let parts = Self.calendar(in: zone).dateComponents([.hour, .minute], from: date)
        self.init(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }

    /// "07:00", as the server takes it.
    var server: String {
        "\(Self.twoDigits(hour)):\(Self.twoDigits(minute))"
    }

    /// The time on a day in `zone` with no change of clocks, for a time
    /// picker and for formatting.
    func date(in zone: TimeZone) -> Date {
        let parts = DateComponents(year: 2001, month: 1, day: 15, hour: hour, minute: minute)
        return Self.calendar(in: zone).date(from: parts) ?? .distantPast
    }

    /// The time as the clock reads it in `locale`, such as "10:00 PM".
    func text(in locale: Locale, zone: TimeZone) -> String {
        let style = Date.FormatStyle(
            date: .omitted,
            time: .shortened,
            locale: locale,
            calendar: Self.calendar(in: zone),
            timeZone: zone
        )
        return date(in: zone).formatted(style)
    }

    private static func calendar(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
