import Foundation

/// What a route opens once `RouteResolver` has checked it: Now, on one of its
/// cards when it is still there, a screen opened on a tab from its first
/// screen, a tab's first screen, a side of the Agents tab, or a page on the
/// web, which the caller opens in the browser.
enum RouteDestination: Hashable, Sendable {
    case now(focus: String?)
    case screen(AppRoute, on: AppTab)
    case tab(AppTab)
    case agents(AgentsSide)
    case web(URL)
}
