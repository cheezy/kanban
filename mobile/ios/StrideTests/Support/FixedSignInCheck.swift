import StrideKit

/// Answers the widget's sign-in check with a fixed result.
struct FixedSignInCheck: SignInChecking {
    let result: Result<Bool, AuthStoreError>

    func isSignedIn() async throws(AuthStoreError) -> Bool {
        try result.get()
    }
}
