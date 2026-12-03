import Testing

@testable import Stride

/// Which launches switch the app's animations off for UI tests: only one
/// with `-StrideStubNoAnimations`, which the UI tests' launch helpers add
/// whenever the test runner has no `STRIDE_AUDITS=1` (W3012).
struct StubNoAnimationsTests {
    @Test(
        "the argument switches animations off wherever it stands",
        arguments: [
            ["-StrideStubNoAnimations"],
            ["-StrideStubSignIn", "allow", "-StrideStubNoAnimations", "-AppleLanguages", "(de)"]
        ]
    )
    func requested(arguments: [String]) {
        #expect(StubNoAnimations.isRequested(in: arguments))
    }

    @Test(
        "no argument, or one that only looks like it, keeps the animations",
        arguments: [[], ["-StrideStubSignIn", "allow"], ["StrideStubNoAnimations"], ["-StrideStubNoAnimationsX"]]
    )
    func notRequested(arguments: [String]) {
        #expect(StubNoAnimations.isRequested(in: arguments) == false)
    }
}
