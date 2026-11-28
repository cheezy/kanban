import Foundation

/// A file the task expects to change, from its `key_files`.
struct TaskKeyFile: Hashable, Sendable {
    let path: String
    /// Why it changes; nil when the task gives no reason.
    let note: String?

    /// What VoiceOver reads for the path: the file's name in its folder. A
    /// bare path is not human-readable to the audit (W2796), and VoiceOver
    /// would read it symbol by symbol.
    func placeReading(in locale: Locale) -> String {
        FilePlace.reading(of: path, in: locale)
    }
}
