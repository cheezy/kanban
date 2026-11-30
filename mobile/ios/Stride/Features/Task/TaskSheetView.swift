import SwiftUI

/// A read-only task opened over the iPad's status detail column (design
/// 5.4): the title and Close in the sheet's content, as Settings has them,
/// since a text bar button on the glass fails the contrast audit (W2790),
/// then the task.
struct TaskSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    let model: TaskDetailModel

    var body: some View {
        VStack(spacing: 0) {
            topRow
                .padding(.horizontal, 16)
                .padding(.top, 8)
            TaskDetailView(model: model)
        }
        .background(ColorToken.bg.color)
    }

    /// The title centred with Close at the start, or Close under the title at
    /// the accessibility sizes, where the two would overlap.
    @ViewBuilder
    private var topRow: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                heading
                closeButton
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ZStack {
                heading
                closeButton
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var heading: some View {
        Text(.taskTitle)
            .textStyle(.headline)
            .foregroundStyle(ColorToken.ink.color)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("sheet-title")
    }

    private var closeButton: some View {
        Button { dismiss() } label: { Text(.shellClose) }
            .buttonStyle(NavButtonStyle())
            .accessibilityIdentifier("task-sheet-close")
    }
}
