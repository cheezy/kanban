import Foundation
import StrideKit

/// One acceptance criterion as the reviewer judged it, for the iPad
/// workspace's spec pane (design TabletReview): its text, as the server sent
/// it, and whether the reviewer marked it met.
struct ReviewCriterionLine: Hashable, Sendable {
    /// The criterion's text, as the server sent it.
    let text: String
    let status: ReviewCriterionStatus

    init(text: String, status: ReviewCriterionStatus) {
        self.text = text
        self.status = status
    }

    /// Nil for an entry with no text, or only blank text, which would draw
    /// an empty line: the count still includes it (W2817).
    init?(_ criterion: Components.Schemas.ReviewAcceptanceCriterion) {
        guard let text = criterion.criterion, text.unicodeScalars.contains(where: { !$0.properties.isWhitespace }) else {
            return nil
        }

        self.text = text
        status = ReviewCriterionStatus(apiValue: criterion.status)
    }

    /// What VoiceOver reads as the line's value, since the line shows its
    /// status only as an icon: "Met", "Not met" or "Not assessed".
    var statusWord: LocalizedStringResource {
        switch status {
        case .met: .reviewCriterionMet
        case .notMet: .reviewCriterionNotMet
        case .notAssessed: .reviewVerdictNotAssessed
        }
    }
}
