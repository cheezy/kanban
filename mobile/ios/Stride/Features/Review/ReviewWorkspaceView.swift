import AuthenticationServices
import StrideKit
import SwiftUI

/// The iPad's review workspace (design TabletReview), the detail beside the
/// review queue: the review's header and its buttons, then its spec beside
/// one of its files, or the two one above the other where the column is
/// narrow, as upright, and at the accessibility text sizes. Approve is the
/// phone's: Face ID or Touch ID signs it, and the server alone decides
/// whether this device may approve a large change.
struct ReviewWorkspaceView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL
    @Environment(\.webAuthenticationSession) private var webSession
    @State private var model: ReviewWorkspaceModel
    /// The detail column's width, measured, which picks the layout.
    @State private var width: Double = 0

    /// Selects the next review in the queue, after a decision.
    private let next: () -> Void
    /// J and K through the queue, and whether a sheet covers the app.
    private let keys: ReviewQueueKeys

    init(model: ReviewWorkspaceModel, keys: ReviewQueueKeys = .unqueued, next: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.keys = keys
        self.next = next
    }

    var body: some View {
        let review = model.review
        Group {
            switch layout {
            case .sideBySide:
                ReviewWorkspaceSideBySide(specWidth: ReviewWorkspaceLayout.specWidth(in: width), refresh: model.load) {
                    HStack(alignment: .top, spacing: 16) {
                        header
                        bar(placement: .header)
                            .fixedSize()
                    }
                    notices
                } spec: {
                    spec
                } diff: {
                    diff
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    ReviewShortcutFooter()
                        .background(ColorToken.bg.color)
                }
            case .stacked:
                ReviewWorkspaceStacked(refresh: model.load) {
                    stacked
                }
            }
        }
        // Zero minimums make the frame the column's width whatever the
        // content asks for, so the width measured below never feeds back:
        // without them a side-by-side header wider than the column widened
        // the frame, the spec with it, and the layout never settled (W2817).
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        .background(ColorToken.bg.color)
        .onGeometryChange(for: Double.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            width = newWidth
        }
        .navigationTitle(Text(.tabReview))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .task { await review.observe() }
        // A new file list, from a reload or a live update, starts again
        // from its first file.
        .task(id: model.filesVersion) { await model.showFirstFile() }
        .task(id: model.diff.map(ObjectIdentifier.init)) { await model.diff?.observe() }
        .focusedSceneValue(\.reviewShortcuts, shortcuts)
    }

    /// J, K, F, A and R for this review, A through the button's own path.
    private var shortcuts: ReviewShortcuts? {
        model.shortcuts(keys: keys, approve: approve)
    }

    /// The one column's parts: the header, the spec, then the file, with
    /// the buttons under the header, or after the spec at the accessibility
    /// text sizes, as the phone's follow the files.
    @ViewBuilder
    private var stacked: some View {
        if model.showsReview {
            header
            notices
            if !placement.followsSpec {
                stackedBar
            }
            spec
            if placement.followsSpec {
                stackedBar
            }
            diff
            ReviewShortcutFooter()
        } else {
            ReviewStateView(state: model.review.state)
        }
    }

    private var layout: ReviewWorkspaceLayout {
        model.layout(width: width, isAccessibilitySize: typeSize.isAccessibilitySize)
    }

    /// Where the stacked column puts its buttons.
    private var placement: ReviewBarPlacement {
        ReviewBarPlacement(workspaceAt: typeSize.isAccessibilitySize)
    }

    private var stackedBar: some View {
        bar(placement: placement)
            .frame(maxWidth: 420, alignment: .leading)
    }

    @ViewBuilder
    private var header: some View {
        if let content = model.review.content {
            ReviewWorkspaceHeader(content: content, offlineBanner: model.review.offlineBanner)
        }
    }

    private var notices: some View {
        let review = model.review
        return ReviewWorkspaceNotices(
            conflict: review.conflict,
            largeChange: review.largeChange,
            approveProblem: review.approveProblem,
            approvedMessage: review.approvedMessage(in: locale),
            changesRequestedMessage: review.changesRequestedMessage,
            reload: { Task { await review.reload() } },
            dismissProblem: review.dismissApproveProblem,
            next: next
        )
    }

    private func bar(placement: ReviewBarPlacement) -> some View {
        let review = model.review
        return ReviewBottomBar(
            canApprove: review.canApprove,
            canRequestChanges: review.canRequestChanges,
            isApproving: review.isApproving,
            approvableHere: review.approvableHere,
            canOpenOnWeb: review.canOpenOnWeb,
            placement: placement,
            requestChanges: review.openRequestChanges,
            approve: approve,
            openOnWeb: openOnWeb
        )
    }

    @ViewBuilder
    private var spec: some View {
        if let content = model.review.content {
            SpecPane(
                content: content,
                shownFileIndex: model.shownFileIndex,
                showsApprovalNote: model.showsApprovalNote,
                tilesInOneColumn: layout.tilesInOneColumn(in: width)
            ) { target in
                Task { await model.select(target) }
            }
        }
    }

    @ViewBuilder
    private var diff: some View {
        if let diff = model.diff {
            ReviewWorkspaceDiffPane(
                offlineBanner: diff.offlineBanner,
                state: diff.state,
                content: diff.content,
                position: diff.position,
                canPage: diff.canPage,
                next: { Task { await diff.showNext() } },
                previous: { Task { await diff.showPrevious() } }
            )
        }
    }

    /// The web's Review page with this task selected, in the browser.
    private func openOnWeb() {
        if let url = model.review.webReviewURL { openURL(url) }
    }

    private func approve() {
        let web = SystemWebAuthenticator(session: webSession)
        Task { await model.review.approve(web: web) }
    }
}

#if DEBUG
private struct ReviewWorkspacePreview: View {
    @State private var presenter: RequestChangesPresenter
    @State private var model: ReviewWorkspaceModel

    init() {
        let presenter = RequestChangesPresenter()
        _presenter = State(initialValue: presenter)
        _model = State(initialValue: Self.model(presenter: presenter))
    }

    var body: some View {
        NavigationStack {
            // The preview has no queue, so Next loads the review again.
            ReviewWorkspaceView(model: model) {
                Task { await model.load() }
            }
        }
        .requestChangesSheet(presenter)
    }

    static func model(presenter: RequestChangesPresenter) -> ReviewWorkspaceModel {
        let api = FixtureAPI().client
        return ReviewWorkspaceModel(review: ReviewModel(taskID: 4812, api: api, presenter: presenter)) { target in
            DiffModel(target: target, api: api)
        }
    }
}

#Preview("Light", traits: .landscapeLeft) {
    ReviewWorkspacePreview().preferredColorScheme(.light)
}

#Preview("Dark", traits: .landscapeLeft) {
    ReviewWorkspacePreview().preferredColorScheme(.dark)
}

#Preview("German, largest text") {
    ReviewWorkspacePreview()
        .environment(\.locale, Locale(identifier: "de"))
        .dynamicTypeSize(.accessibility5)
}
#endif
