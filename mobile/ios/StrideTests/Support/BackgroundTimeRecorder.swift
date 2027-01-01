import UIKit

@testable import Stride

/// Background time a test hands out and takes back, as iOS does when the app's
/// time runs out.
@MainActor
final class BackgroundTimeRecorder {
    private let identifier: UIBackgroundTaskIdentifier
    private var expires: (@MainActor @Sendable () -> Void)?
    private(set) var begun = 0
    private(set) var ended: [UIBackgroundTaskIdentifier] = []

    /// `identifier` is `.invalid` when iOS grants no time.
    init(identifier: UIBackgroundTaskIdentifier = UIBackgroundTaskIdentifier(rawValue: 7)) {
        self.identifier = identifier
    }

    var time: BackgroundTime {
        BackgroundTime(
            begin: { expires in
                self.begun += 1
                self.expires = expires
                return self.identifier
            },
            end: { self.ended.append($0) }
        )
    }

    /// iOS says the time is up.
    func runOut() {
        expires?()
    }
}
