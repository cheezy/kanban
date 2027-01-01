import Foundation

/// Reads the ids the server sends as text, in a push or in a page's path.
public enum PushedID {
    /// A positive id, in digits alone; anything else, such as `+7` or `7a`,
    /// names nothing.
    public static func read(_ text: some StringProtocol) -> Int? {
        guard text.allSatisfy({ $0.isASCII && $0.isWholeNumber }) else { return nil }

        return Int(text).flatMap { $0 > 0 ? $0 : nil }
    }
}
