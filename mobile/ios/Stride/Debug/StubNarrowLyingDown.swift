import SwiftUI

extension View {
    /// In a debug build started with `-StrideStubNarrowLyingDown`, lays the
    /// shell out in a compact width while the window is wider than tall, so a
    /// UI test turns an iPad to move it between the sidebar and the tab bar,
    /// as Slide Over or a narrow Stage Manager window does, which XCUI cannot
    /// reach. Anything else, and every release build, is left as it is.
    @ViewBuilder
    func narrowedLyingDownForUITests() -> some View {
        #if DEBUG
        if StubNarrowLyingDown.isOn {
            modifier(StubNarrowLyingDown())
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if DEBUG
/// Sets a compact width in the environment while the view is wider than tall.
struct StubNarrowLyingDown: ViewModifier {
    static let argument = "-StrideStubNarrowLyingDown"

    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    @State private var lyingDown = false

    func body(content: Content) -> some View {
        content
            .transformEnvironment(\.horizontalSizeClass) { sizeClass in
                if lyingDown { sizeClass = .compact }
            }
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width > proxy.size.height
            } action: { wider in
                lyingDown = wider
            }
    }
}
#endif
