#if DEBUG
import Foundation
import StrideKit

/// A browser that answers at once, as the server would, at the redirect the
/// page names. It records each page it was asked to open.
@MainActor
final class StubWebAuthenticator: WebAuthenticating {
    enum Outcome {
        /// The person allows the device: the callback has a code and the state.
        case allow
        /// The person presses Cancel on the web page.
        case deny
        /// The person closes the browser window.
        case cancel
        /// A callback whose state is not the attempt's.
        case otherState
    }

    private let outcome: Outcome
    private(set) var opened: [URL] = []

    init(outcome: Outcome) {
        self.outcome = outcome
    }

    func authenticate(_ url: URL) async throws(SignInError) -> URL {
        opened.append(url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let state = query.first { $0.name == "state" }?.value ?? ""
        let callback = query.first { $0.name == "redirect_uri" }?.value ?? ""

        switch outcome {
        case .allow: return URL(string: "\(callback)?code=EXAMPLE&state=\(state)")!
        case .deny: return URL(string: "\(callback)?error=access_denied&state=\(state)")!
        case .otherState: return URL(string: "\(callback)?code=EXAMPLE&state=OTHER")!
        case .cancel: throw .cancelled
        }
    }
}
#endif
