import Foundation

/// The zones the Time zone list offers: every zone the device knows, by its
/// name in the reader's language, narrowed by a search.
struct TimeZoneSearch: Sendable {
    /// One zone in the list.
    struct Choice: Hashable, Sendable, Identifiable {
        /// The tz name the server takes, such as "Europe/London".
        let id: String
        /// Such as "United Kingdom Time".
        let name: String
        /// Such as "London", the city in the tz name.
        let city: String
    }

    let identifiers: [String]

    init(identifiers: [String] = TimeZone.knownTimeZoneIdentifiers) {
        self.identifiers = identifiers
    }

    /// The zones whose name, city or tz name contains `query`, ignoring case
    /// and accents, by city; every zone when `query` is blank.
    func choices(matching query: String, in locale: Locale) -> [Choice] {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = identifiers.compactMap { identifier -> Choice? in
            guard let zone = TimeZone(identifier: identifier) else { return nil }

            let city = identifier.split(separator: "/").last.map { String($0).replacing("_", with: " ") } ?? identifier
            return Choice(id: identifier, name: zone.localizedName(for: .generic, locale: locale) ?? identifier, city: city)
        }
        let matches = wanted.isEmpty ? all : all.filter { choice in
            let texts: [String] = [choice.name, choice.city, choice.id]
            return texts.contains { text in
                text.range(of: wanted, options: [String.CompareOptions.caseInsensitive, .diacriticInsensitive], locale: locale) != nil
            }
        }
        return matches.sorted { $0.city.localizedStandardCompare($1.city) == .orderedAscending }
    }
}
