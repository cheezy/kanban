import SwiftUI

/// A task's identifier with its priority dot beside it, as a Now card, the
/// review screen's header and the read-only task show them. The two stay in
/// one row, so the dot centres on the identifier even inside a `FlowLayout`,
/// which aligns its items by their tops.
struct IdentifierWithPriority: View {
    let identifier: String
    let priority: Priority?

    var body: some View {
        HStack(spacing: 8) {
            DecisionIdentifier(identifier: identifier)
            if let priority {
                PriorityDot(priority: priority)
            }
        }
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 12) {
        IdentifierWithPriority(identifier: "W2701", priority: .critical)
        IdentifierWithPriority(identifier: "W2702", priority: nil)
    }
    .padding()
}
