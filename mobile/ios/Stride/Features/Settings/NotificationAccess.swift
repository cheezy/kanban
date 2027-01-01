import Foundation
import Observation
import UIKit

/// iOS's notification permission as the Settings sheet shows it: Turn on
/// notifications while iOS was never asked, as after Not now in the first
/// prompt, and the link to iOS Settings once it holds an answer.
///
/// The sheet reads it each time it opens or comes back to the front. Turning
/// on asks iOS only on the person's own tap and saves nothing of their
/// choices. Once it is allowed it asks iOS for the push token, which
/// `PushRegistration` sends, unless the session that asked has ended.
@MainActor
@Observable
final class NotificationAccess {
    /// Nil until iOS first answers.
    private var permission: PushPermission?
    /// iOS's prompt is up, or its answer on its way.
    private(set) var isAsking = false

    /// Nil in the previews, where the row is the link.
    @ObservationIgnored private let authorizer: (any PushAuthorizing)?
    /// Whether the person who opened the sheet is still signed in, with no
    /// sign-out on its way.
    @ObservationIgnored private let isSignedIn: @MainActor () -> Bool
    /// Bumped by each read and each ask, so an older read never puts back
    /// what a newer answer changed.
    @ObservationIgnored private var reads = 0

    init(authorizer: (any PushAuthorizing)?, isSignedIn: @escaping @MainActor () -> Bool = { true }) {
        self.authorizer = authorizer
        self.isSignedIn = isSignedIn
    }

    /// Nil while iOS has not answered the first read, so the sheet never
    /// shows the wrong row first.
    var row: NotificationAccessRow? {
        guard authorizer != nil else { return systemSettings }

        return switch permission {
        case nil: nil
        case .neverAsked: .turnOn
        case .allowed, .refused: systemSettings
        }
    }

    /// This app's page in iOS Settings, where the sounds and banners are set.
    private var systemSettings: NotificationAccessRow? {
        URL(string: UIApplication.openNotificationSettingsURLString).map(NotificationAccessRow.systemSettings)
    }

    /// Reads what iOS holds, without asking the person. While iOS asks, the
    /// answer on its way says it instead.
    func read() async {
        guard let authorizer, isAsking == false else { return }

        reads += 1
        let read = reads
        let answer = await authorizer.permission()
        guard read == reads else { return }

        permission = answer
    }

    /// Has iOS ask the person, then asks for the push token when they allow
    /// it. A second tap while iOS asks does nothing, and an ask iOS could not
    /// show leaves the row to try again.
    func turnOn() async {
        guard let authorizer, permission == .neverAsked, isAsking == false else { return }

        isAsking = true
        reads += 1
        let answer = await authorizer.requestAuthorization()
        isAsking = false
        permission = answer
        guard answer == .allowed, isSignedIn() else { return }

        authorizer.registerForRemoteNotifications()
    }
}
