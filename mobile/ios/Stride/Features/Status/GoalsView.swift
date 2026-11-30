import StrideKit
import SwiftUI

/// The Goals side of the Agents tab: a bar of three filters, Open (the
/// default), Done and No target, each with its count, then every goal the
/// filter matches on the boards the person can see, newest first, each with
/// its board and its target. A tap opens the goal's Goal status screen. It
/// sits inside the tab's scroll view, whose pull to refresh asks again.
struct GoalsView: View {
    let model: GoalsModel
    /// Opens a row's goal: pushed on a phone, and in the detail
    /// column beside the list on an iPad (`AppRouter.selectStatus`).
    let open: (AppRoute) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CountSegmentBar(
                items: model.filters,
                selection: model.filter,
                // The model asks for the chosen filter's goals.
                select: { filter in Task { await model.select(filter) } },
                label: \.label,
                count: model.count(for:),
                identifier: "goals-filter",
                labelIdentifier: "goals-filter-label"
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(.goalsFilterLabel))

            content
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            LoadingSkeleton(label: .goalsLoading, cardHeight: 72, identifier: "goals-loading")
        case .nothingSaved:
            NothingSavedView(message: .nowOfflineNothing, identifier: "goals-nothing-saved")
        case .empty:
            EmptyStateView(message: .goalsEmpty, identifier: "goals-empty")
        case .list:
            list
        }
    }

    private var list: some View {
        VStack(spacing: 12) {
            // Eager, as the other status lists are: the audit's larger text
            // would push a lazy row off the screen and the list let go of it.
            // Show more keeps the rows to the pages asked for.
            VStack(spacing: 0) {
                ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Divider().overlay(ColorToken.line.color)
                    }
                    Button {
                        open(row.route)
                    } label: {
                        GoalsRowView(row: row)
                    }
                    .buttonStyle(.plain)
                    // One button that reads the row's parts in turn, as the
                    // goal cards do (W2797).
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("goals-row")
                }
            }
            .padding(.horizontal, 14)
            .cardChrome(.task)
            // The UI tests find the list by this identifier.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("goals-rows")

            if model.canShowMore {
                Button {
                    Task { await model.loadMore() }
                } label: {
                    Text(.boardsShowMore)
                }
                .buttonStyle(.stride)
                .disabled(model.isLoadingMore)
                .accessibilityIdentifier("goals-show-more")
            }
        }
    }
}

#if DEBUG
private struct GoalsPreview: View {
    @State private var model: AgentsModel

    init() {
        let model = AgentsModel(api: FixtureAPI().client)
        model.side = .goals
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            AgentsView(model: model, open: { _ in })
        }
        .task { await model.goalList.load() }
    }
}

#Preview("Light") {
    GoalsPreview().preferredColorScheme(.light)
}

#Preview("Dark") {
    GoalsPreview().preferredColorScheme(.dark)
}

#Preview("German, largest text") {
    GoalsPreview()
        .environment(\.locale, Locale(identifier: "de"))
        .dynamicTypeSize(.accessibility5)
}
#endif
