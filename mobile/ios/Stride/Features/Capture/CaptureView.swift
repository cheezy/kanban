import StrideKit
import SwiftUI

/// The New task sheet (Capture.dc.html, design 6.11): Cancel, the title and
/// Save across the top, the board, Work or Defect, the title, one sentence
/// about it with the dictation hint, and after a save the confirmation. The
/// fields wait for a tap: focused on opening, the keyboard would come up
/// uninvited (mobile/ios/CLAUDE.md).
struct CaptureView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .body) private var aboutHeight = 110
    @Namespace private var fieldNames

    @State private var model: CaptureModel
    /// Called after a save, so the Boards tab can ask for its counts again.
    let saved: () -> Void

    init(model: CaptureModel, saved: @escaping () -> Void = {}) {
        _model = State(initialValue: model)
        self.saved = saved
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                topRow
                board
                type
                titleField
                aboutField
                dictate
                messages
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(ColorToken.surface.color)
        .presentationDragIndicator(.visible)
        // A save on its way cannot be dropped, or its answer is lost.
        .interactiveDismissDisabled(model.isSaving)
        .task { await model.load() }
        .task { await model.observe() }
    }

    // MARK: The top row

    /// Cancel, the title and Save in a row, or, at the accessibility text
    /// sizes, each on its own line, so no word breaks (W2800).
    @ViewBuilder
    private var topRow: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                heading
                cancelButton
                saveButton
            }
        } else {
            HStack(spacing: 8) {
                cancelButton
                Spacer(minLength: 0)
                heading
                Spacer(minLength: 0)
                saveButton
            }
        }
    }

    private var heading: some View {
        Text(.shellNewTask)
            .textStyle(.headline)
            .foregroundStyle(ColorToken.ink.color)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("sheet-title")
    }

    /// Cancel, or Close once a task was saved.
    private var cancelButton: some View {
        Button { dismiss() } label: {
            Text(model.dismissLabel)
        }
        .buttonStyle(NavButtonStyle())
        .disabled(model.isSaving)
        .accessibilityIdentifier("capture-cancel")
    }

    private var saveButton: some View {
        Button {
            Task {
                if await model.save() { saved() }
            }
        } label: {
            if model.isSaving {
                ProgressView()
                    .accessibilityLabel(Text(.captureSave))
            } else {
                Text(.captureSave)
            }
        }
        // Off, it reads in ink-3; `.plain` would fade it below 4.5:1.
        .buttonStyle(NavButtonStyle(weight: .semibold))
        .disabled(!model.canSave)
        .accessibilityHint(model.saveHint.map { Text($0) } ?? Text(verbatim: ""))
        .accessibilityIdentifier("capture-save")
    }

    // MARK: The board and the type

    /// The design's `.group` row: Board, the chosen board's name and a
    /// chevron, opening a picker grouped as the Boards tab's is.
    private var board: some View {
        Menu {
            ForEach(model.groups) { group in
                Section(group.heading(in: locale)) {
                    ForEach(group.boards) { board in
                        boardChoice(board)
                    }
                }
            }
        } label: {
            boardLabel
        }
        .buttonStyle(.plain)
        .disabled(!model.canPickBoard)
        .accessibilityLabel(Text(.captureBoard))
        .accessibilityValue(boardValue)
        .accessibilityIdentifier("capture-board")
    }

    private func boardChoice(_ board: BoardGroup.Board) -> some View {
        let isChosen = board.id == model.selectedBoardID
        return Button {
            model.choose(boardID: board.id)
        } label: {
            if isChosen {
                Label { Text(verbatim: board.name) } icon: { Image(systemName: "checkmark") }
            } else {
                Text(verbatim: board.name)
            }
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var boardLabel: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        // The design's `.group` is 12px, between the generated radii; `lg`
        // matches the fields below it.
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.lg)
        return HStack(spacing: 12) {
            layout {
                Text(.captureBoard)
                    .textStyle(.callout)
                    .foregroundStyle(ColorToken.ink.color)
                    .frame(maxWidth: typeSize.isAccessibilitySize ? nil : .infinity, alignment: .leading)
                boardValue
                    .textStyle(.callout)
                    .foregroundStyle(ColorToken.ink2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("capture-board-name")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .foregroundStyle(ColorToken.ink3.color)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
        .background(ColorToken.surface.color, in: shape)
        .overlay { shape.strokeBorder(ColorToken.line.color, lineWidth: 1) }
        .contentShape(shape)
    }

    private var boardValue: Text {
        switch model.boardValue {
        case .board(let name): Text(verbatim: name)
        case .loading: Text(.captureLoading)
        case .none: Text(verbatim: "")
        }
    }

    private var type: some View {
        CountSegmentBar(
            items: CaptureKind.allCases,
            selection: model.kind,
            select: { model.kind = $0 },
            label: \.label,
            count: { _ in nil },
            identifier: "capture-type",
            labelIdentifier: "capture-type-label"
        )
        .disabled(model.isSaving)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(.captureType))
    }

    // MARK: The fields

    private var titleField: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel(.captureTitle, of: "capture-title")

            TextField(text: $model.title) {
                Text(.captureTitle)
            }
            .textStyle(.callout)
            .foregroundStyle(ColorToken.ink.color)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .inputChrome()
            .disabled(model.isSaving)
            .accessibilityLabel(Text(.captureTitle))
            .accessibilityLabeledPair(role: .content, id: "capture-title", in: fieldNames)
            .accessibilityIdentifier("capture-title")

            if let error = model.titleError {
                Text(verbatim: error)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.stBlocked.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("capture-title-error")
            }
        }
    }

    private var aboutField: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel(.captureAbout, of: "capture-about")

            TextEditor(text: $model.about)
                .textStyle(.callout)
                .foregroundStyle(ColorToken.ink.color)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(minHeight: aboutHeight)
                .inputChrome()
                .disabled(model.isSaving)
                .accessibilityLabel(Text(.captureAbout))
                .accessibilityLabeledPair(role: .content, id: "capture-about", in: fieldNames)
                .accessibilityIdentifier("capture-about")
        }
    }

    /// The design's `.field label`, drawn above its field and tied to it
    /// as a labeled pair, which names nothing. It stays visible to
    /// VoiceOver: when it was hidden, the audit found German "Titel" with
    /// no element at a scroll stop on the iPhone Duo's outer display at
    /// the largest text, as a hidden Settings label was (W2974).
    /// The field keeps its own label too, unlike the Settings time picker:
    /// the pair names nothing on iOS, and a field with no name of its own
    /// reads only what was typed once its placeholder goes, so the name
    /// read again on the field is the lesser cost (W2974 review).
    private func fieldLabel(_ text: LocalizedStringResource, of field: String) -> some View {
        Text(text)
            .textStyle(.footnote)
            .fontWeight(.medium)
            .foregroundStyle(ColorToken.ink2.color)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabeledPair(role: .label, id: field, in: fieldNames)
    }

    private var dictate: some View {
        Label {
            Text(.captureDictate)
                .textStyle(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "mic")
                .accessibilityHidden(true)
        }
        .foregroundStyle(ColorToken.ink3.color)
        .frame(minHeight: 44)
        .accessibilityIdentifier("capture-dictate")
    }

    // MARK: Messages

    /// Why Save waits, and what the last save did.
    @ViewBuilder
    private var messages: some View {
        if model.hasNoBoards {
            message(.captureNoBoards, identifier: "capture-no-boards")
        }
        if let hint = model.saveHint {
            message(hint, identifier: "capture-offline")
        }
        if let problem = model.loadProblem {
            message(problem.text, identifier: "capture-load-problem")
            if model.canReload {
                Button { Task { await model.load() } } label: { Text(.reviewReload) }
                    .buttonStyle(NavButtonStyle())
                    .accessibilityIdentifier("capture-reload")
            }
        }
        if let notice = model.notice {
            NoticeView(text: notice.text, isProblem: notice.isProblem, identifier: "capture-notice") {
                model.dismissNotice()
            }
        }
    }

    private func message(_ text: LocalizedStringResource, identifier: String) -> some View {
        Text(text)
            .textStyle(.footnote)
            .foregroundStyle(ColorToken.ink2.color)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }
}

#if DEBUG
#Preview("Light") {
    CaptureView(model: CaptureModel(api: FixtureAPI.capturePreview))
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    CaptureView(model: CaptureModel(api: FixtureAPI.capturePreview))
        .preferredColorScheme(.dark)
}

#Preview("German, largest text") {
    CaptureView(model: CaptureModel(api: FixtureAPI.capturePreview))
        .environment(\.locale, Locale(identifier: "de"))
        .dynamicTypeSize(.accessibility5)
}

private extension FixtureAPI {
    /// Boards across two workspaces, Personal and a shared, read-only one.
    static var capturePreview: any StrideAPI {
        FixtureAPI(replacing: (try? FixtureAPI.boardsAcrossWorkspaces) ?? [:]).client
    }
}
#endif
