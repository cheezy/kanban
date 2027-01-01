import StrideKit
import SwiftUI

@main
struct StrideApp: App {
    static let appGroup = AppGroup(bundle: .main)
    static let authStore = appGroup.flatMap { AuthStore(group: $0) }
    static let update = AppUpdateState.atLaunch()
    static let cache = appGroup.flatMap { Cache(group: $0) }

    /// The one client of the app. Two would refresh the same token twice, and the
    /// server revokes the device for that.
    static let api: (any StrideAPI)? = {
        guard let authStore, let version = AppVersion(bundle: .main) else { return nil }

        return APIClient.make(version: version, store: authStore, update: update)
    }()

    /// The one socket of the app, carrying both live channels.
    static let live: LiveChannel? = {
        guard let api, let authStore else { return nil }

        return LiveChannel(api: api, store: authStore)
    }()

    /// Sends the device's push token to the server. A debug build's token is
    /// for APNs' sandbox, whose entitlement is `development`.
    static let push: PushRegistration? = {
        guard let api else { return nil }

        #if DEBUG
        let environment = PushRegistration.Environment.sandbox
        #else
        let environment = PushRegistration.Environment.production
        #endif
        return PushRegistration(api: api, environment: environment, memory: DefaultsPushTokenMemory())
    }()

    /// Sends the device's time zone to the server when it changes.
    static let zone = api.map { DeviceZone(api: $0, memory: DefaultsDeviceZoneMemory()) }

    /// The routes of the notifications, widget taps and links the person
    /// opens, which the shell opens once it shows.
    static let routes = RouteInbox()

    /// The notes typed on review notifications that were not sent.
    static let keptNotes: KeptReviewNotes? = authStore.map { store in
        KeptReviewNotes(
            file: KeptReviewNotes.fileInApplicationSupport,
            signInID: { try store.signInID() },
            notices: .system
        )
    }

    /// Sends the notes typed on review notifications, with or without a window.
    static let replies: NotificationReply? = {
        guard let authStore, let keptNotes else { return nil }

        return NotificationReply(
            flow: api.map { RequestChangesFlow(api: $0) },
            keptNotes: keptNotes,
            notices: .system,
            signInID: { try authStore.signInID() },
            forgetReview: { await forgetReview($0) },
            background: .system
        )
    }()

    private static func forgetReview(_ taskID: Int) async {
        try? await cache?.forget(.review(taskID: taskID))
    }

    @UIApplicationDelegateAdaptor(StrideAppDelegate.self) private var delegate
    @State private var signIn = SignInModel.atLaunch()
    @State private var router = AppRouter.atLaunch()

    init() {
        #if DEBUG
        StubNoAnimations.applyAtLaunch()
        if
            StubSignIn(arguments: ProcessInfo.processInfo.arguments) != nil,
            let url = StubOpenURL.url(arguments: ProcessInfo.processInfo.arguments)
        {
            // Before the window there is no browser to open a page in, so a
            // page the app cannot show opens nothing here.
            _ = Self.routes.receive(url: url)
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView(update: Self.update, signIn: signIn, router: router, routes: Self.routes)
                .withoutAnimationsForUITests()
                .task {
                    // After a failure every read stays nil, and the next launch or
                    // sign-in tries again.
                    try? await Self.authStore?.clearItemsFromPreviousInstall()
                }
        }
        .commands {
            ReviewCommands()
        }
    }
}
