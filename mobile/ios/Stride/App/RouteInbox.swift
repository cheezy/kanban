import Foundation
import Observation
import StrideKit

/// The last route a push tap, a widget tap or a link asked for, kept until
/// the shell shows and takes it, so one that arrives at launch or while the
/// person is signed out opens once they are in. Each route is taken once.
@MainActor
@Observable
final class RouteInbox {
    /// One route as it arrived, numbered so the same route asked for twice
    /// opens twice.
    struct Delivery: Equatable, Sendable {
        let number: Int
        let route: Route
    }

    private(set) var latest: Delivery?

    @ObservationIgnored private var received = 0
    @ObservationIgnored private var taken = 0

    func receive(_ route: Route) {
        received += 1
        latest = Delivery(number: received, route: route)
    }

    /// Takes an address iOS handed the app. A route on the table waits for
    /// the shell, and a Stride page the app has no screen for comes back,
    /// marked `web=1`, for the caller to open in the browser at once, signed
    /// in or not. Another site or scheme names nothing and waits for nothing.
    func receive(url: URL) -> URL? {
        switch Route(url: url) {
        case .web(let page):
            return StrideWeb.onWeb(page)
        case let route?:
            receive(route)
            return nil
        case nil:
            return nil
        }
    }

    /// The latest route, if nothing has taken it yet. Taking it leaves
    /// `latest` as it is, so the shell's task, which follows it, is not
    /// started again and cancelled by its own take.
    func take() -> Route? {
        guard let latest, latest.number > taken else { return nil }

        taken = latest.number
        return latest.route
    }
}
