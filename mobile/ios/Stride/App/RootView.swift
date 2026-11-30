import StrideKit
import SwiftUI

/// The screen `RootScreen` picks: Update required once the server refuses this
/// version of the app, the Sign in screen until the device is signed in and
/// the person's plan includes the app, and then the shell, which opens each
/// route the person asked for once it shows. A link to a page the app has no
/// screen for opens in the browser straight away, signed in or not.
struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    let update: AppUpdateState
    let signIn: SignInModel
    let router: AppRouter
    var routes = RouteInbox()

    var body: some View {
        let screen = RootScreen(storeURL: update.storeURL, phase: signIn.phase)

        content(for: screen)
            .onChange(of: screen) { router.follow(screen) }
            .onOpenURL { url in
                if let page = routes.receive(url: url) { openURL(page) }
            }
            .task { await signIn.observeSignIn() }
            .task(id: scenePhase) {
                if scenePhase == .active { await signIn.recheckAccess() }
            }
    }

    @ViewBuilder private func content(for screen: RootScreen) -> some View {
        switch screen {
        case .updateRequired(let storeURL):
            UpdateRequiredView(storeURL: storeURL)
        case .signIn:
            SignInView(model: signIn)
        case .waiting:
            ColorToken.bg.color
                .ignoresSafeArea()
        case .shell:
            AppShell(router: router)
                .narrowedLyingDownForUITests()
                // Cancelled when the shell goes, so a route still being
                // checked opens nothing over the Sign in screen.
                .task(id: routes.latest?.number) {
                    guard let route = routes.take(), let url = await router.open(route) else { return }

                    openURL(url)
                }
        }
    }
}

#if DEBUG
#Preview("Signed in, light") {
    RootView(
        update: AppUpdateState(),
        signIn: SignInModel(services: nil, phase: .signedIn(.unlocked)),
        router: AppRouter(api: FixtureAPI().client)
    )
    .preferredColorScheme(.light)
}

#Preview("Signed in, dark") {
    RootView(
        update: AppUpdateState(),
        signIn: SignInModel(services: nil, phase: .signedIn(.unlocked)),
        router: AppRouter(api: FixtureAPI().client)
    )
    .preferredColorScheme(.dark)
}

#Preview("Signed out") {
    RootView(update: AppUpdateState(), signIn: StubSignIn.allow.model(), router: AppRouter(api: nil))
}
#endif
