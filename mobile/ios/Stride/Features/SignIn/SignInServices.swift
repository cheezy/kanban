import StrideKit

/// What signing in needs. The app gives the real ones, and previews and tests
/// give stubs and the fixtures.
struct SignInServices {
    let store: any SignInStoring
    let api: any StrideAPI
    let keyMaker: any ApprovalKeyMaking
    let device: DeviceDetails
    /// Wiped whenever the device is signed out, so nothing of the person stays.
    var cache: (any CacheWiping)? = nil
    /// Forgets the notes typed on review notifications that were not sent, at
    /// the same time as the cache is wiped (`KeptReviewNotes`).
    var forgetKeptNotes: @MainActor () async -> Void = {}
    /// Told the time zone each sign-in sent with `device`, so the app does
    /// not send the same one again.
    var zone: DeviceZone? = nil
    /// Called after each sign-in change, once the cache is wiped, so the
    /// widget never shows a list a sign-out has ended.
    var reloadWidgets: @Sendable () -> Void = {}
    /// The redirect each sign-in sends and waits on: the claimed HTTPS one
    /// from iOS 17.4, the app's scheme before. Tests pass either.
    var redirect: OAuthRedirect = .forSystem()
}
