import StrideKit
import SwiftUI

/// One target the person may view, as its owner or a read-only viewer, from
/// the Targets list: its name, status and dates, why it is at risk when the
/// server says so, its progress, and its goals, each opening its Goal status
/// screen. The bar's button opens the target's page on the web, where its
/// owner edits it and a viewer reads it. Anyone who may not view it gets a
/// 404, and the screen then says it cannot be opened, shows no detail and
/// offers Goals instead.
struct TargetView: View {
    @Environment(\.openURL) private var openURL
    @State private var model: TargetModel

    /// Opens the Goals side of the Agents tab, for a target the person
    /// cannot see.
    let showGoals: () -> Void

    init(model: TargetModel, showGoals: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.showGoals = showGoals
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let banner = model.offlineBanner {
                    OfflineBanner(content: banner)
                        .accessibilityIdentifier("target-offline")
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
        .navigationTitle(Text(.targetTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.showsWebLink {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: openOnWeb) {
                        Label { Text(.nowOpenOnWeb) } icon: { Image(systemName: "arrow.up.right.square") }
                    }
                    .accessibilityIdentifier("target-open-on-web")
                }
            }
        }
        .refreshable { await model.load() }
        .task { await model.load() }
        .task { await model.observe() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            LoadingSkeleton(label: .targetLoading, cardHeight: 96, identifier: "target-loading")
        case .nothingSaved:
            NothingSavedView(message: .nowOfflineNothing, identifier: "target-nothing-saved")
        case .notFound:
            TargetNotFoundView(showGoals: showGoals)
        case .target:
            if let content = model.content {
                TargetHeaderView(header: content.header)
                if let risk = content.risk {
                    TargetRiskBox(risk: risk)
                }
                TargetProgressSection(content: content)
                TargetGoalsSection(content: content)
                Text(.targetFooter)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                    .accessibilityIdentifier("target-footer")
            }
        }
    }

    /// The target's page on the web, in the browser.
    private func openOnWeb() {
        if let url = model.webTargetURL { openURL(url) }
    }
}

#if DEBUG
private struct TargetPreview: View {
    let replacements: [String: Data]
    let statuses: [String: Int]

    init(replacing replacements: [String: Data] = [:], statuses: [String: Int] = [:]) {
        self.replacements = replacements
        self.statuses = statuses
    }

    var body: some View {
        NavigationStack {
            TargetView(
                model: TargetModel(
                    targetID: 3,
                    api: FixtureAPI(replacing: replacements, statuses: statuses).client
                ),
                showGoals: {}
            )
        }
    }
}

#Preview("Light") {
    TargetPreview().preferredColorScheme(.light)
}

#Preview("Dark") {
    TargetPreview().preferredColorScheme(.dark)
}

#Preview("German, largest text") {
    TargetPreview()
        .environment(\.locale, Locale(identifier: "de"))
        .dynamicTypeSize(.accessibility5)
}

#Preview("Not found") {
    TargetPreview(
        replacing: [Operations.GetMyTarget.id: Data(#"{"error": "Not Found"}"#.utf8)],
        statuses: [Operations.GetMyTarget.id: 404]
    )
}
#endif
