import StrideKit
import SwiftUI

/// The Targets side of the Agents tab: a heading with the at-risk count, a
/// tile per status with its count, then each target, soonest first, with its
/// status pill, its dates, its task progress and its goal count. A row the
/// server lets the person open, as its owner or a read-only viewer, has a
/// chevron and opens its Target screen; any other is plain text.
/// It sits inside the tab's scroll view, whose pull to refresh asks again.
struct TargetsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let model: TargetsModel
    /// Opens a row's target: pushed on a phone, and in the detail
    /// column beside the list on an iPad (`AppRouter.selectStatus`).
    let open: (AppRoute) -> Void

    var body: some View {
        switch model.state {
        case .loading:
            LoadingSkeleton(label: .targetsLoading, cardHeight: 72, identifier: "targets-loading")
        case .nothingSaved:
            NothingSavedView(message: .nowOfflineNothing, identifier: "targets-nothing-saved")
        case .empty:
            EmptyStateView(message: .targetsEmpty, identifier: "targets-empty")
        case .list:
            list
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.heading)
                .textStyle(.label)
                .foregroundStyle(ColorToken.ink3.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("targets-heading")

            tiles

            VStack(spacing: 0) {
                ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Divider().overlay(ColorToken.line.color)
                    }
                    rowView(row)
                }
            }
            .padding(.horizontal, 14)
            .cardChrome(.task)
            // The UI tests find the list by this identifier.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("targets-rows")

            Text(.targetsFooter)
                .textStyle(.footnote)
                .foregroundStyle(ColorToken.ink3.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
                .accessibilityIdentifier("targets-footer")
        }
    }

    /// Four tiles in a row, or one to a row at the accessibility sizes, as
    /// the model lays them out.
    private var tiles: some View {
        let rows = model.statusTileRows(atAccessibilitySize: dynamicTypeSize.isAccessibilitySize)

        return Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(row, id: \.status) { tile in
                        TargetStatusTile(tile: tile)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("targets-tiles")
    }

    @ViewBuilder
    private func rowView(_ row: TargetRow) -> some View {
        if let route = row.route {
            Button {
                open(route)
            } label: {
                TargetRowView(row: row)
            }
            .buttonStyle(.plain)
            // One button that reads the row's parts in turn, as the goal
            // cards do (W2797).
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("targets-row-opens")
        } else {
            TargetRowView(row: row)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("targets-row")
        }
    }
}

#if DEBUG
private struct TargetsPreview: View {
    @State private var model: AgentsModel

    init() {
        let model = AgentsModel(api: FixtureAPI().client)
        model.side = .targets
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            AgentsView(model: model, open: { _ in })
        }
        .task { await model.targets.load() }
    }
}

#Preview("Light") {
    TargetsPreview().preferredColorScheme(.light)
}

#Preview("Dark") {
    TargetsPreview().preferredColorScheme(.dark)
}

#Preview("German, largest text") {
    TargetsPreview()
        .environment(\.locale, Locale(identifier: "de"))
        .dynamicTypeSize(.accessibility5)
}
#endif
