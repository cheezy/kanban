import Foundation
import StrideKit

/// Where a push tap, a widget tap or a link asks the app to go, before
/// `RouteResolver` checks whether it still applies (design section 6.20). A
/// route only ever opens a screen: nothing here approves, moves or sends.
enum Route: Hashable, Sendable {
    /// Now, scrolled to a decision's card while it waits, and once it has
    /// cleared the task, or the goal for a failed goal hook. Nil opens Now
    /// at its top.
    case now(card: NowCardRef?)
    /// The review of a task, or the read-only task once it is not pending.
    case review(TaskTarget, from: Source)
    /// The read-only task, or the web for a link to one the app cannot show.
    case task(TaskTarget, from: Source)
    /// The Goal screen. A link names the goal's board, for the web page of a
    /// goal the app cannot show; a push names none.
    case goal(Int, boardID: Int?)
    /// The Target screen for anyone who may view it, and otherwise
    /// `otherwise`: the Goals list after a push, the Targets list after a
    /// link.
    case target(Int, otherwise: AgentsSide)
    case reviewQueue
    case board(Int)
    case agents
    /// A page the app has no screen for, which stays in the browser.
    case web(URL)

    /// Where a task's route came from, which picks its fallback: a push's
    /// review that is no longer pending was decided, and its task opens
    /// with that said, while a link's task that the app cannot show (archived,
    /// gone, or on a board outside the plan) opens in the browser. The notice
    /// of a reply that was not sent opens its review as a push does, and with
    /// it Request changes, filled with the note that was kept (`ReplyNotice`).
    enum Source: Hashable, Sendable {
        case push
        case link
        case notice
    }

    /// The card a decision's push opens Now on: its kind and the task it is
    /// about, which for a failed goal hook is the goal.
    struct NowCardRef: Hashable, Sendable {
        let kind: DecisionKind
        let taskID: Int
        let boardID: Int?
    }
}

// MARK: Pushes and the widget

extension Route {
    /// The route of a push the person tapped, from the keys the server sends
    /// beside `aps` (`Kanban.Push.PayloadBuilder`), each a string. An event
    /// this build does not know, or one missing an id its screen needs, opens
    /// Now.
    init(push userInfo: [AnyHashable: Any]) {
        let values = userInfo.reduce(into: [String: String]()) { values, pair in
            if let key = pair.key as? String, let value = pair.value as? String { values[key] = value }
        }
        self = Self.decision(values) ?? .now(card: nil)
    }

    private static func decision(_ values: [String: String]) -> Route? {
        guard let kind = values["kind"].flatMap(NotificationKind.init(rawValue:)) else { return nil }

        let task = values["task_id"].flatMap(Self.id)
        let board = values["board_id"].flatMap(Self.id)
        switch kind {
        case .reviewRequested:
            return target(task, board).map { .review($0, from: .push) }
        case .taskUnclaimed:
            return card(.released, task, board)
        case .claimExpired:
            return card(.claimExpired, task, board)
        case .afterGoalFailed:
            // The goal's own id is the task id, as on its Now card.
            return card(.hookFailed, task, board)
        case .taskReviewed:
            return target(task, board).map { .task($0, from: .push) }
        case .goalCompleted:
            // The goal screen says itself when the goal is gone.
            return task.map { .goal($0, boardID: nil) }
        case .targetStatusChanged:
            return values["target_id"].flatMap(Self.id).map { .target($0, otherwise: .goals) }
        case .mentioned:
            return target(task, board).map { .task(atComments($0), from: .push) }
        case .agentWaiting, .agentHookFailed, .agentSilent:
            // The app has no screen for one agent.
            return .agents
        case .quietHoursSummary:
            return .now(card: nil)
        }
    }

    private static func target(_ task: Int?, _ board: Int?) -> TaskTarget? {
        guard let task, let board else { return nil }

        return TaskTarget(taskID: task, boardID: board)
    }

    private static func atComments(_ target: TaskTarget) -> TaskTarget {
        var target = target
        target.opensAtComments = true
        return target
    }

    private static func card(_ kind: DecisionKind, _ task: Int?, _ board: Int?) -> Route? {
        task.map { .now(card: NowCardRef(kind: kind, taskID: $0, boardID: board)) }
    }

    /// The route of a widget tap (`WidgetLink`): a decision's row opens what
    /// its push opens, and anything else Now.
    private init(widget url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let values = items.reduce(into: [String: String]()) { $0[$1.name] = $1.value }
        self = url.host() == WidgetLink.decisionHost ? Route(push: values) : .now(card: nil)
    }

    /// A positive id in a push or a path, in digits alone; anything else,
    /// such as `+7` or `7a`, names nothing.
    private static func id(_ text: some StringProtocol) -> Int? {
        PushedID.read(text)
    }
}

// MARK: Links

extension Route {
    /// The route of an address the app was asked to open: a widget tap, or a
    /// universal link on one of the web paths in section 6.20. Any other
    /// Stride page, or a link the app itself opened on the web (`web=1`),
    /// stays in the browser. Nil for another site or another scheme, which
    /// name nothing the app opens, so the app never sends the browser to a
    /// page it was handed from elsewhere.
    init?(url: URL) {
        if url.scheme == WidgetLink.scheme {
            self.init(widget: url)
        } else if StrideWeb.isStridePage(url) {
            self = Self.link(url) ?? .web(url)
        } else {
            return nil
        }
    }

    private static func link(_ url: URL) -> Route? {
        guard
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.queryItems?.contains(where: { $0.name == "web" && $0.value == "1" }) != true
        else { return nil }

        guard components.path.hasPrefix("/") else { return nil }

        // Empty segments are kept, so a trailing slash or a doubled one
        // matches no path below and stays in the browser, as the site file
        // has it.
        let segments = components.path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        return path(segments, fragment: components.fragment)
    }

    private static func path(_ segments: [Substring], fragment: String?) -> Route? {
        switch segments.count {
        case 1:
            return named(segments[0])
        case 2 where segments[0] == "boards":
            return id(segments[1]).map { .board($0) }
        case 2 where segments[0] == "targets":
            return id(segments[1]).map { .target($0, otherwise: .targets) }
        case 4 where segments[0] == "boards" && segments[2] == "goals":
            guard let board = id(segments[1]), let goal = id(segments[3]) else { return nil }
            return .goal(goal, boardID: board)
        case 5 where segments[0] == "boards" && segments[2] == "tasks" && segments[4] == "edit":
            guard let board = id(segments[1]), let task = id(segments[3]) else { return nil }
            return taskLink(TaskTarget(taskID: task, boardID: board), fragment: fragment)
        default:
            return nil
        }
    }

    private static func named(_ segment: Substring) -> Route? {
        switch segment {
        case "review": .reviewQueue
        case "agents": .agents
        default: nil
        }
    }

    /// A mention links to a comment (`#comment-<id>`), which opens the task
    /// at its comments; any other task link opens its review.
    private static func taskLink(_ target: TaskTarget, fragment: String?) -> Route {
        guard fragment?.hasPrefix("comment-") == true else { return .review(target, from: .link) }

        return .task(atComments(target), from: .link)
    }
}
