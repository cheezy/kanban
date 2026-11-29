import Foundation

/// The addresses a widget's taps send to the app (design section 6.20): Now
/// for the small widget, and for a row of the medium one its decision, as
/// the same keys its push carries beside `aps`, so the row opens what the
/// push opens. The app registers no URL scheme, so only its widget, which
/// iOS hands to the app directly, sends one.
public enum WidgetLink {
    public static let scheme = "stride-widget"

    /// The host of the small widget's tap, which opens Now.
    public static let nowHost = "now"
    /// The host of a medium widget row's tap, which carries its push's keys.
    public static let decisionHost = "decision"

    /// Now, at its top.
    public static var now: URL { url(host: nowHost, items: []) }

    /// One decision, by its push's keys, sorted so a row always sends the
    /// same address.
    public static func decision(_ keys: [String: String]) -> URL {
        url(host: decisionHost, items: keys.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
    }

    private static func url(host: String, items: [URLQueryItem]) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems = items.isEmpty ? nil : items
        // A scheme and a host always make an address.
        return components.url ?? URL(filePath: "/")
    }
}
