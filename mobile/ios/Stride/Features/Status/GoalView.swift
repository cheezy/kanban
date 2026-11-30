import StrideKit
import SwiftUI

/// One goal's task status, from a goal row on the Target screen or a goal
/// card on Agents (the Goals list will open it too): its header, then its
/// tasks in five groups in the web's order, each task opening its review
/// when the person can decide it, or the read-only task. A goal that is gone, or that the person can no longer
/// see, shows no detail and offers Goals instead.
struct GoalView: View {
    @Environment(\.locale) private var locale
    @State private var model: GoalModel

    /// Opens a task's row: its task or its review, pushed after this
    /// screen, or the task as a sheet over the iPad's status detail column.
    let open: (AppRoute) -> Void

    /// Opens the Goals side of the Agents tab, for a goal that is gone.
    let showGoals: () -> Void

    init(model: GoalModel, open: @escaping (AppRoute) -> Void, showGoals: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.open = open
        self.showGoals = showGoals
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let banner = model.offlineBanner {
                    OfflineBanner(content: banner)
                        .accessibilityIdentifier("goal-offline")
                }
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            // A readable column on an iPad's full width.
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(ColorToken.bg.color)
        .navigationTitle(Text(verbatim: model.title(in: locale)))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load() }
        .task { await model.load() }
        .task { await model.observe() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            LoadingSkeleton(label: .goalLoading, cardHeight: 72, identifier: "goal-loading")
        case .nothingSaved:
            NothingSavedView(message: .nowOfflineNothing, identifier: "goal-nothing-saved")
        case .gone:
            GoalGoneView(showGoals: showGoals)
        case .goal:
            if let content = model.content {
                GoalHeaderView(content: content)
                ForEach(content.groups) { group in
                    GoalGroupSection(group: group, open: open)
                }
            }
        }
    }
}

#if DEBUG
private struct GoalPreview: View {
    let replacements: [String: Data]
    let statuses: [String: Int]

    init(replacing replacements: [String: Data] = (try? FixtureAPI.goalWithEveryColumn) ?? [:], statuses: [String: Int] = [:]) {
        self.replacements = replacements
        self.statuses = statuses
    }

    var body: some View {
        NavigationStack {
            GoalView(
                model: GoalModel(
                    goalID: 4790,
                    api: FixtureAPI(replacing: replacements, statuses: statuses).client
                ),
                open: { _ in },
                showGoals: {}
            )
        }
    }
}

#Preview("Light") {
    GoalPreview().preferredColorScheme(.light)
}

#Preview("Dark") {
    GoalPreview().preferredColorScheme(.dark)
}

#Preview("German, largest text") {
    GoalPreview()
        .environment(\.locale, Locale(identifier: "de"))
        .dynamicTypeSize(.accessibility5)
}

#Preview("No tasks") {
    GoalPreview(replacing: (try? FixtureAPI.goalWithNoTasks) ?? [:])
}

#Preview("Gone") {
    GoalPreview(
        replacing: [Operations.GetMyGoal.id: Data(#"{"error": "Not Found"}"#.utf8)],
        statuses: [Operations.GetMyGoal.id: 404]
    )
}
#endif
