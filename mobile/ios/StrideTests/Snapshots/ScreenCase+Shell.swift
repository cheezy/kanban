import Foundation
import SwiftUI
import Testing

@testable import Stride
@testable import StrideKit

/// The screens before sign-in, the shell around the tabs, and the sheet
/// only an iPad shows.
extension ScreenCase {
    static let signIn: [ScreenCase] = [
        ScreenCase("Sign in", "signed out", background: nil, height: 844, pad: .column(480), inGerman: true) {
            signInScreen(.signedOut(nil))
        },
        ScreenCase("Sign in", "could not sign in", background: nil, height: 844) {
            signInScreen(.signedOut(.network))
        },
        ScreenCase("Sign in", "signing in", background: nil, height: 844) {
            signInScreen(.signingIn)
        },
        ScreenCase("Sign in", "locked", background: nil, height: 844) {
            signInScreen(.locked)
        },
    ]

    static let updateRequired: [ScreenCase] = [
        ScreenCase("Update required", "update", background: nil, height: 844, pad: .column(480), inGerman: true) {
            let store = try #require(URL(string: "https://apps.apple.com/app/stride"))

            return ScreenSubject.fixed(UpdateRequiredView(storeURL: store))
        },
    ]

    static let shell: [ScreenCase] = AppTab.allCases.map { tab in
        ScreenCase("Shell", tab.rawValue, height: 844, pad: .sidebar) {
            let boards = ScreenFixtures.replacing(try FixtureAPI.boardsAcrossWorkspaces)
            let router = AppRouter(api: boards, connectivity: ScreenFixtures.online)
            await router.refresh()
            router.select(tab)

            return ScreenSubject(AppShell(router: router)) {
                router.selectedTab == tab && showsItsList(tab, in: router)
            }
        }
    }

    /// The chosen tab's own model loaded what its first screen lists.
    @MainActor
    private static func showsItsList(_ tab: AppTab, in router: AppRouter) -> Bool {
        switch tab {
        case .now: router.now.state == .cards
        case .review: router.reviews.state == .rows
        case .boards: router.boards.state == .board
        case .agents: router.agents.state == .roster
        }
    }

    /// A read-only task over the iPad's status detail column.
    static let taskSheet: [ScreenCase] = [
        ScreenCase("Task sheet", "task", pad: .sheet) {
            let target = TaskTarget(taskID: 4812, boardID: 55, alreadyDecided: false)
            let model = TaskDetailModel(target: target, api: ScreenFixtures.api, connectivity: ScreenFixtures.online)
            await model.load()

            return ScreenSubject(TaskSheetView(model: model)) { model.state == .task }
        },
    ]

    /// The cases only an iPad shows, which every test draws in a regular
    /// width.
    static let padOnly: [ScreenCase] = workspace + taskSheet

    @MainActor
    private static func signInScreen(_ phase: SignInPhase) -> ScreenSubject {
        let model = SignInModel(services: nil, unlock: .faceID, phase: phase)

        return ScreenSubject(SignInView(model: model)) { model.phase == phase }
    }
}
