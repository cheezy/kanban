extension String {
    /// Whether the text is `parts` in their order and no other number. What
    /// stands between them, such as the comma of a list or of "1 hr, 15 min",
    /// is the system's and changes with its version.
    func reads(as parts: [String]) -> Bool {
        var rest = map { $0.isWhitespace ? " " : String($0) }.joined()
        for part in parts {
            guard let found = rest.firstRange(of: part), rest[..<found.lowerBound].contains(where: \.isNumber) == false
            else { return false }
            rest = String(rest[found.upperBound...])
        }
        return rest.contains(where: \.isNumber) == false
    }
}
