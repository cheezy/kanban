import SwiftUI

/// The files the task expects to change, each path in mono with its note.
struct TaskKeyFilesList: View {
    @Environment(\.locale) private var locale

    let files: [TaskKeyFile]

    var body: some View {
        if files.isEmpty {
            TaskEmptyLine(text: .taskNoKeyFiles, identifier: "task-key-files-empty")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: file.path)
                            .textStyle(.code)
                            .foregroundStyle(ColorToken.ink.color)
                            .fixedSize(horizontal: false, vertical: true)
                            // Its name in its folder, not the bare path.
                            .accessibilityLabel(Text(verbatim: file.placeReading(in: locale)))
                        if let note = file.note {
                            Text(verbatim: note)
                                .textStyle(.footnote)
                                .foregroundStyle(ColorToken.ink2.color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("task-key-file")
                }
            }
        }
    }
}
