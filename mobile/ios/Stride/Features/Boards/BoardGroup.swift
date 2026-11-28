import Foundation
import StrideKit

/// One group of the board picker (design 5.1): a workspace of the person's
/// Organization, by its name, then their personal workspace, then every board
/// shared with them from anywhere else, which is never named.
struct BoardGroup: Identifiable, Equatable, Sendable {
    enum Kind: Hashable, Sendable {
        case workspace(id: Int, name: String)
        case personal
        case shared
    }

    struct Board: Identifiable, Equatable, Sendable {
        let id: Int
        let name: String
    }

    let kind: Kind
    let boards: [Board]

    var id: Kind { kind }

    /// The group's heading: the workspace's own name, shown as the server
    /// sent it, or Personal, or Shared with you.
    func heading(in locale: Locale) -> String {
        switch kind {
        case .workspace(_, let name): name
        case .personal: LocalizedStringResource.boardsGroupPersonal.resolved(in: locale)
        case .shared: LocalizedStringResource.boardsGroupShared.resolved(in: locale)
        }
    }

    /// Groups `boards` as the picker shows them: the Organization's
    /// workspaces by name, then Personal, then shared, each group's boards by
    /// name. A group the app does not know, or a workspace board with no
    /// workspace, goes with the shared boards, so nothing is named that the
    /// server did not name.
    static func grouping(_ boards: [Components.Schemas.MeBoard]) -> [BoardGroup] {
        let grouped = Dictionary(grouping: boards, by: kind(of:))
        let workspaces = grouped.keys
            .compactMap { kind -> (kind: Kind, id: Int, name: String)? in
                guard case .workspace(let id, let name) = kind else { return nil }
                return (kind, id, name)
            }
            .sorted { lhs, rhs in
                switch lhs.name.localizedStandardCompare(rhs.name) {
                case .orderedAscending: true
                case .orderedDescending: false
                case .orderedSame: lhs.id < rhs.id
                }
            }
            .map(\.kind)

        return (workspaces + [.personal, .shared]).compactMap { kind in
            guard let members = grouped[kind], !members.isEmpty else { return nil }

            let sorted = members
                .sorted { lhs, rhs in
                    switch lhs.name.localizedStandardCompare(rhs.name) {
                    case .orderedAscending: true
                    case .orderedDescending: false
                    case .orderedSame: lhs.id < rhs.id
                    }
                }
                .map { Board(id: $0.id, name: $0.name) }
            return BoardGroup(kind: kind, boards: sorted)
        }
    }

    private static func kind(of board: Components.Schemas.MeBoard) -> Kind {
        switch board.group.value1 {
        case .workspace:
            guard let workspace = board.workspace else { return .shared }
            return .workspace(id: workspace.id, name: workspace.name)
        case .personal:
            return .personal
        case .shared, nil:
            return .shared
        }
    }
}
