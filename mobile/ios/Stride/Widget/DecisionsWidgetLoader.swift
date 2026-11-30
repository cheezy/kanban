import Foundation
import StrideKit

/// Makes the widget's entry from what the app left in the app group: whether
/// the device is signed in, then the decisions list it last cached. It reads
/// only, never calls the API, and never stores, forgets, wipes or logs.
struct DecisionsWidgetLoader: Sendable {
    /// How long WidgetKit waits before asking for the next entry; a push
    /// reloads the widget sooner.
    static let refreshInterval: TimeInterval = 30 * 60

    let signIn: (any SignInChecking)?
    let decisions: (any DecisionsReading)?

    /// The readers of the app group named in `bundle`'s Info.plist, or none
    /// when the target is not entitled to it.
    static func live(bundle: Bundle = .main) -> Self {
        guard let group = AppGroup(bundle: bundle) else { return Self(signIn: nil, decisions: nil) }

        return Self(signIn: AuthStore(group: group), decisions: GroupDecisionsReader(group: group))
    }

    /// When the entry made at `date` should be replaced.
    static func nextRefresh(after date: Date) -> Date {
        date.addingTimeInterval(refreshInterval)
    }

    /// The entry for `date`. The sign-in is checked first, so a signed-out
    /// device never shows a list a wipe has not reached yet; a store that
    /// cannot be read yet shows only the widget's title, never "signed out".
    func entry(at date: Date) async -> DecisionsWidgetEntry {
        DecisionsWidgetEntry(date: date, content: await content(at: date))
    }

    private func content(at date: Date) async -> DecisionsWidgetContent {
        guard let signIn, let decisions else { return .unavailable }

        do {
            guard try await signIn.isSignedIn() else { return .signedOut }
            guard let cached = try await decisions.decisions() else { return .notLoaded }

            return DecisionsWidgetContent(list: cached.value, fetchedAt: cached.fetchedAt, at: date)
        } catch {
            return .unavailable
        }
    }
}
