import SwiftUI

/// The server's lines as a list, one bullet each, or the empty line when
/// there are none. The bullets are left out of VoiceOver, which reads each
/// line on its own.
struct TaskTextList: View {
    /// The bullet's size, which grows with the text.
    @ScaledMetric(relativeTo: .body) private var dot: CGFloat = 5

    let lines: [String]
    let empty: LocalizedStringResource
    let identifier: String

    var body: some View {
        if lines.isEmpty {
            TaskEmptyLine(text: empty, identifier: "\(identifier)-empty")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        // A dot in the line's ink, as the artboard's list
                        // markers are, drawn on a hidden "•" that keeps the
                        // first line's baseline. A shape, not text: iOS 26's
                        // audit judged a lone "•" glyph's contrast from a
                        // tight crop and failed it, in any ink.
                        Text(verbatim: "•")
                            .hidden()
                            .overlay {
                                Circle()
                                    .fill(ColorToken.ink2.color)
                                    .frame(width: dot, height: dot)
                            }
                            .accessibilityHidden(true)
                        Text(verbatim: line)
                            .foregroundStyle(ColorToken.ink2.color)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .textStyle(.body)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("\(identifier)-line")
                }
            }
        }
    }
}
