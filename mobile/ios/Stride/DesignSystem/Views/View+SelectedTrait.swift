import SwiftUI

extension View {
    /// Marks a row VoiceOver reads as picked with the `.isSelected` trait,
    /// and leaves any other row's traits as they are (W2817).
    func accessibilitySelected(_ isSelected: Bool) -> some View {
        accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
