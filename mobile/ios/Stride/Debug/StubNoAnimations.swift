import SwiftUI

extension View {
    /// In a debug build started with `-StrideStubNoAnimations`, takes the
    /// animation out of every change below this view, explicit or implicit,
    /// so a UI test never waits for one to end. The UI tests' launch helpers
    /// ask for it whenever the test runner has no `STRIDE_AUDITS=1`, so on
    /// every `mix ios.test` run without `--audits` (W3012). Anything else,
    /// and every release build, is left as it is.
    @ViewBuilder
    func withoutAnimationsForUITests() -> some View {
        #if DEBUG
        if StubNoAnimations.isRequested {
            transaction { transaction in
                transaction.disablesAnimations = true
                transaction.animation = nil
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if DEBUG
/// The launch argument that switches the app's animations off for UI tests.
enum StubNoAnimations {
    static let argument = "-StrideStubNoAnimations"

    /// Whether this launch asked for no animations.
    static var isRequested: Bool {
        isRequested(in: ProcessInfo.processInfo.arguments)
    }

    static func isRequested(in arguments: [String]) -> Bool {
        arguments.contains(argument)
    }

    /// Switches off UIKit's animations, which present sheets and push
    /// screens, when this launch asked for it. SwiftUI's own changes are
    /// handled by `withoutAnimationsForUITests()`.
    @MainActor
    static func applyAtLaunch() {
        guard isRequested else { return }

        UIView.setAnimationsEnabled(false)
    }
}
#endif
