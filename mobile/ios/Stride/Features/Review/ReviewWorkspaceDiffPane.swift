import SwiftUI

/// The file shown beside the spec in the iPad workspace, with its offline
/// banner. VoiceOver has Next file and Previous file as actions, as on the
/// file's own screen.
struct ReviewWorkspaceDiffPane: View {
    let offlineBanner: OfflineBannerContent?
    let state: DiffScreenState
    let content: DiffContent?
    let position: LocalizedStringResource?
    let canPage: Bool
    let next: () -> Void
    let previous: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let offlineBanner {
                OfflineBanner(content: offlineBanner)
                    .accessibilityIdentifier("diff-offline")
            }
            DiffScreenContent(state: state, content: content, position: position, next: next, previous: previous)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-workspace-diff")
        .accessibilityActions {
            if canPage {
                Button(action: next) { Text(.diffNextFile) }
                Button(action: previous) { Text(.diffPreviousFile) }
            }
        }
    }
}
