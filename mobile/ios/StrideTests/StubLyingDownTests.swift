import SwiftUI
import Testing

@testable import Stride

/// Which width the lying-down stub gives the shell for each launch argument:
/// compact for an iPad's narrow window, regular for an unfolded iPhone Duo
/// (W2972).
@MainActor
struct StubLyingDownTests {
    @Test(
        "reads the lying-down width from the launch arguments",
        arguments: [
            (["-StrideStubNarrowLyingDown"], UserInterfaceSizeClass.compact),
            (["-StrideStubSignIn", "allow", "-StrideStubWideLyingDown"], .regular),
            // Both: the narrow stub wins, since `lyingDownClass(in:)` reads it first.
            (["-StrideStubWideLyingDown", "-StrideStubNarrowLyingDown"], .compact)
        ]
    )
    func sizeClass(arguments: [String], expected: UserInterfaceSizeClass) {
        #expect(StubNarrowLyingDown.lyingDownClass(in: arguments) == expected)
    }

    @Test("no stub without either argument", arguments: [[], ["-StrideStubSignIn", "allow"], ["WideLyingDown"]])
    func noStub(arguments: [String]) {
        #expect(StubNarrowLyingDown.lyingDownClass(in: arguments) == nil)
    }
}
