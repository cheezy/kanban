import StrideKit
import SwiftUI

/// The Agents tab's first screen: the switch between Agents, Targets and
/// Goals, and on the Agents side who is working now, each agent with its
/// status pill, its tasks and their steps, the open goals they work on and
/// the goals whose after-goal step failed, which update live. The idle
/// agents not seen for a while stand under one line there
/// (`OlderAgentsLine`). A task opens the read-only task, and a goal its Goal
/// status screen. The Targets side is `TargetsView`, and the Goals side
/// `GoalsView`.
struct AgentsView: View {
    @Environment(\.showsDetailBar) private var showsDetailBar
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase

    let model: AgentsModel
    /// Opens an agent's task, a goal card's goal, or a target or goal on the
    /// other sides, all pushed on a phone. On an iPad a goal or a target fills
    /// the detail column beside the list, and a task is a sheet over that
    /// column (`AppRouter.selectStatus`).
    let open: (AppRoute) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                AgentsHeader(isLive: model.isLive)
                    .padding(.top, 8)

                CountSegmentBar(
                    items: AgentsSide.allCases,
                    selection: model.side,
                    select: { model.side = $0 },
                    label: \.label,
                    count: model.count(for:),
                    identifier: "agents-side",
                    labelIdentifier: "agents-side-label"
                )

                if let banner = model.sideBanner {
                    OfflineBanner(content: banner)
                        .accessibilityIdentifier("agents-offline")
                }

                side
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            // A readable column on an iPad's full width.
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(ColorToken.bg.color)
        .refreshable { await model.refresh() }
        .toolbar(showsDetailBar ? .automatic : .hidden, for: .navigationBar)
    }

    @ViewBuilder
    private var side: some View {
        switch model.side {
        case .agents:
            agents
        case .targets:
            TargetsView(model: model.targets, open: open)
        case .goals:
            GoalsView(model: model.goalList, open: open)
        }
    }

    @ViewBuilder
    private var agents: some View {
        switch model.state {
        case .loading:
            LoadingSkeleton(label: .agentsLoading, cardHeight: 72, identifier: "agents-loading")
        case .nothingSaved:
            NothingSavedView(message: .nowOfflineNothing, identifier: "agents-nothing-saved")
        case .empty:
            EmptyStateView(message: .agentsEmpty, identifier: "agents-empty")
        case .roster:
            if model.showsWorkingNow {
                workingNow
            }
            if model.showsGoals {
                goals
            }
        }
    }

    /// Each agent with its pill and its steps, all counted to the minute
    /// shown, which moves on by itself and ages the lights with it. The idle
    /// agents whose time has passed follow under one line that opens them.
    /// The task ends when the list leaves the screen, so the model ages
    /// nothing it does not show.
    private var workingNow: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeading(.agentsWorkingNow, detail: model.busySummary)

            TimelineView(.everyMinute) { context in
                VStack(spacing: 0) {
                    ForEach(Array(model.agents.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            divider
                        }
                        AgentRowView(row: row, now: context.date, open: open)
                    }
                    if let older = model.older {
                        if !model.agents.isEmpty {
                            divider
                        }
                        OlderAgentsLine(older: older, isOpen: model.isOlderOpen, toggle: model.toggleOlder)
                        if model.isOlderOpen {
                            ForEach(older.rows) { row in
                                divider
                                AgentRowView(row: row, now: context.date, open: open)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 2)
                .cardChrome(.task)
                .task(id: ShownMinute(date: context.date, phase: scenePhase)) {
                    await model.minutePassed(in: scenePhase)
                }
            }
            // The UI tests find the list by this identifier.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("agents-rows")
        }
    }

    private var divider: some View {
        Divider().overlay(ColorToken.line.color)
    }

    private var goals: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeading(model.goalsHeading, detail: nil)

            VStack(spacing: 12) {
                ForEach(model.goals) { goal in
                    Button {
                        open(goal.route)
                    } label: {
                        GoalCard(content: goal.card)
                    }
                    .buttonStyle(.plain)
                    // One button that reads the card's parts in turn, as the
                    // Review queue's rows do (W2797).
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("agents-goal")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("agents-goals-open")
        }
    }

    /// A small upper-case heading in ink-3 with its count beside it, as the
    /// design's `.ucase` and `.meta` are, or under it at the accessibility
    /// sizes, so neither word breaks.
    private func sectionHeading(_ title: LocalizedStringResource, detail: LocalizedStringResource?) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        return layout {
            Text(title)
                .textStyle(.label)
                .foregroundStyle(ColorToken.ink3.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("agents-section-heading")
            if let detail {
                Text(detail)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
                    .accessibilityIdentifier("agents-busy")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG
private struct AgentsPreview: View {
    @State private var model: AgentsModel

    init(replacing replacements: [String: Data] = [:]) {
        _model = State(initialValue: AgentsModel(api: FixtureAPI(replacing: replacements).client))
    }

    var body: some View {
        NavigationStack {
            AgentsView(model: model, open: { _ in })
        }
        .task { await model.load() }
    }
}

#Preview("Light") {
    AgentsPreview().preferredColorScheme(.light)
}

#Preview("Dark") {
    AgentsPreview().preferredColorScheme(.dark)
}

#Preview("German, largest text") {
    AgentsPreview()
        .environment(\.locale, Locale(identifier: "de"))
        .dynamicTypeSize(.accessibility5)
}

#Preview("Older agents") {
    AgentsPreview(replacing: (try? FixtureAPI.agentsWithOlder()) ?? [:])
}

#Preview("Empty") {
    AgentsPreview(replacing: [Operations.ListMyAgents.id: Data(#"{"data": {"agents": [], "goals": []}}"#.utf8)])
}
#endif
