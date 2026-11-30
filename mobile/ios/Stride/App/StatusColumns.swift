/// The Agents tab's stack, read as the iPad's status columns (design 5.4).
/// The phone pushes each route of `paths[.agents]` in turn; beside a sidebar
/// the same routes fill the columns, so a change of width keeps what the
/// person picked:
/// - a target or goal picked in the list is the detail column's first
///   screen;
/// - what that screen opened (a goal from a target, a review, a file) is
///   pushed in the detail column;
/// - a task opened last shows as a sheet over the detail column.
struct StatusColumns: Equatable, Sendable {
    /// The target or goal picked in the list, or nil while nothing is.
    private(set) var selection: AppRoute?

    /// The screens pushed in the detail column after the selection.
    var detailPath: [AppRoute]

    /// The task shown as a sheet over the detail column.
    var sheetTask: TaskTarget?

    /// Reads `path`, the Agents tab's stack. Only a target or a goal can be
    /// picked in the list, so a stack that starts with anything else has no
    /// selection and shows all of it in the detail column. Only the last
    /// route can be the sheet.
    init(path: [AppRoute]) {
        var rest = path[...]
        if let first = rest.first, Self.isPickable(first) {
            selection = first
            rest = rest.dropFirst()
        } else {
            selection = nil
        }
        if case .task(let target) = rest.last {
            sheetTask = target
            rest = rest.dropLast()
        } else {
            sheetTask = nil
        }
        detailPath = Array(rest)
    }

    /// The Agents tab's stack these columns show.
    var path: [AppRoute] {
        (selection.map { [$0] } ?? []) + detailPath + (sheetTask.map { [.task($0)] } ?? [])
    }

    private static func isPickable(_ route: AppRoute) -> Bool {
        switch route {
        case .goal, .target: true
        default: false
        }
    }
}
