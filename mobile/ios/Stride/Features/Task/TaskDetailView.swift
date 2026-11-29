import StrideKit
import SwiftUI

/// One task, read-only, from Boards, a goal, a link or a notification: its
/// spec and its last 20 comments. It opens scrolled to the comments when the
/// route asks, as a mention does, and reads from the cache offline.
struct TaskDetailView: View {
    @Environment(\.openURL) private var openURL
    @State private var model: TaskDetailModel

    init(model: TaskDetailModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let banner = model.offlineBanner {
                        OfflineBanner(content: banner)
                            .accessibilityIdentifier("task-offline")
                    }
                    content
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                // A readable column on an iPad's full width.
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            // Runs once the task has laid out, so the comments are there to
            // scroll to.
            .task(id: model.state) {
                guard let target = model.pendingScroll else { return }
                proxy.scrollTo(target, anchor: .top)
                model.didScroll()
            }
        }
        .background(ColorToken.bg.color)
        .navigationTitle(Text(.taskTitle))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load() }
        .task { await model.load() }
        .task { await model.observe() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            LoadingSkeleton(label: .taskLoading, cardHeight: 96, identifier: "task-loading")
        case .nothingSaved:
            NothingSavedView(message: .nowOfflineNothing, identifier: "task-nothing-saved")
        case .gone:
            TaskGoneView(canOpenOnWeb: model.canOpenOnWeb, openOnWeb: openOnWeb)
        case .task:
            if let content = model.content {
                TaskSections(
                    content: content,
                    saysDecided: model.target.alreadyDecided,
                    canOpenOnWeb: model.canOpenOnWeb,
                    openOnWeb: openOnWeb
                )
            }
        }
    }

    /// The task's page on the web, in the browser.
    private func openOnWeb() {
        if let url = model.webTaskURL { openURL(url) }
    }
}

#if DEBUG
private struct TaskDetailPreview: View {
    let replacements: [String: Data]
    let statuses: [String: Int]

    init(replacing replacements: [String: Data] = [:], statuses: [String: Int] = [:]) {
        self.replacements = replacements
        self.statuses = statuses
    }

    var body: some View {
        NavigationStack {
            TaskDetailView(model: TaskDetailModel(
                target: TaskTarget(taskID: 4812, boardID: 55),
                api: FixtureAPI(replacing: replacements, statuses: statuses).client
            ))
        }
    }
}

#Preview("Light") {
    TaskDetailPreview().preferredColorScheme(.light)
}

#Preview("Dark") {
    TaskDetailPreview().preferredColorScheme(.dark)
}

#Preview("German, largest text") {
    TaskDetailPreview()
        .environment(\.locale, Locale(identifier: "de"))
        .dynamicTypeSize(.accessibility5)
}

#Preview("Gone") {
    TaskDetailPreview(
        replacing: [Operations.GetMyTask.id: Data(#"{"error": "Not Found"}"#.utf8)],
        statuses: [Operations.GetMyTask.id: 404]
    )
}
#endif
