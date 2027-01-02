import Foundation
import StrideKit

@testable import Stride

/// A browser that answers every page with one callback, whatever the page
/// asked for, as when an earlier attempt's callback comes late.
struct FixedCallbackAuthenticator: WebAuthenticating {
    let callback: URL

    func authenticate(_ url: URL) async throws(SignInError) -> URL {
        callback
    }
}
