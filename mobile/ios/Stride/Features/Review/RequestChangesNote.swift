import Foundation

/// What a request for changes says, as it is sent, with the server's rules for
/// it: some visible text, and no more than the limit. The Request changes sheet
/// and a reply to a review notification check their text here.
struct RequestChangesNote: Equatable, Sendable {
    /// The most a note may hold, counted in Unicode scalars, as the server
    /// counts codepoints.
    static let limit = 10_000

    /// The text without the blank space around it, which is what is sent.
    let text: String

    init(_ typed: String) {
        text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The note holds something visible: the server refuses one that is only
    /// spaces, line breaks, control, format or combining characters.
    var hasText: Bool { text.unicodeScalars.contains { !Self.isInvisible($0) } }

    var isTooLong: Bool { text.unicodeScalars.count > Self.limit }

    /// The server's blank set: `[\s\p{Z}\p{Cc}\p{Cf}\p{M}]`.
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isWhitespace { return true }

        switch scalar.properties.generalCategory {
        case .spaceSeparator, .lineSeparator, .paragraphSeparator,
             .control, .format,
             .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }
}
