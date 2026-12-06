import SwiftUI

extension View {
    /// In a debug build started with `-StrideStubNarrowLyingDown`, lays the
    /// shell out in a compact width while the window is wider than tall, so a
    /// UI test turns an iPad to move it between the sidebar and the tab bar,
    /// as Slide Over or a narrow Stage Manager window does, which XCUI cannot
    /// reach. With `-StrideStubWideLyingDown` it lays a phone out in a
    /// regular width while it lies on its side, so a UI test turns a phone to
    /// rebuild the shell as unfolding an iPhone Duo does, which XCUI cannot
    /// do either (W2972). Anything else, and every release build, is left as
    /// it is.
    @ViewBuilder
    func narrowedLyingDownForUITests() -> some View {
        #if DEBUG
        if let sizeClass = StubNarrowLyingDown.lyingDownClass {
            modifier(StubNarrowLyingDown(lyingDownClass: sizeClass))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if DEBUG
/// Sets `lyingDownClass` as the width's size class while the view is wider
/// than tall.
struct StubNarrowLyingDown: ViewModifier {
    nonisolated static let argument = "-StrideStubNarrowLyingDown"
    nonisolated static let wideArgument = "-StrideStubWideLyingDown"

    /// The size class the launch arguments ask for while lying down.
    static var lyingDownClass: UserInterfaceSizeClass? {
        lyingDownClass(in: ProcessInfo.processInfo.arguments)
    }

    static func lyingDownClass(in arguments: [String]) -> UserInterfaceSizeClass? {
        if arguments.contains(argument) { return .compact }
        if arguments.contains(wideArgument) { return .regular }
        return nil
    }

    let lyingDownClass: UserInterfaceSizeClass

    @State private var lyingDown = false

    func body(content: Content) -> some View {
        content
            .transformEnvironment(\.horizontalSizeClass) { sizeClass in
                if lyingDown { sizeClass = lyingDownClass }
            }
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width > proxy.size.height
            } action: { wider in
                lyingDown = wider
            }
    }
}
#endif
