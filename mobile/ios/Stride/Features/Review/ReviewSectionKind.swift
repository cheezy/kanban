import Foundation

/// A section of the review screen under its header.
enum ReviewSectionKind: Hashable, Sendable {
    case summary
    /// Each acceptance criterion as a line, on the iPad workspace only.
    case criteria
    case verdicts
    case checks
    case files
}
