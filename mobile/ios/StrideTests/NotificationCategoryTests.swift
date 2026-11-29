import Foundation
import Testing
import UserNotifications

@testable import Stride
@testable import StrideKit

/// The categories the app registers at launch: one per event type, each with
/// one action that opens the app, titled from the string catalog.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct NotificationCategoryTests {
    @Test("the categories' actions read in the person's language", arguments: [
        ("en", "Open review", "Open"), ("de", "Prüfung öffnen", "Öffnen"), ("ja", "レビューを開く", "開く"),
    ])
    func titlesFromTheCatalog(locale: String, openReview: String, open: String) throws {
        let categories = StrideAppDelegate.notificationCategories(in: Locale(identifier: locale))
        let review = try #require(categories.first { $0.identifier == NotificationKind.reviewRequested.rawValue })
        let others = categories.filter { $0.identifier != NotificationKind.reviewRequested.rawValue }

        #expect(categories.count == NotificationKind.allCases.count)
        #expect(review.actions.map(\.title) == [openReview])
        #expect(others.count == NotificationKind.allCases.count - 1)
        #expect(others.allSatisfy { $0.actions.map(\.title) == [open] })
    }

    @Test("the app registers the categories at launch")
    func registeredAtLaunch() {
        let delegate = StrideAppDelegate()
        var registered: [Set<UNNotificationCategory>] = []
        delegate.registerCategories = { registered.append($0) }

        #expect(delegate.application(.shared, didFinishLaunchingWithOptions: nil))

        #expect(registered.count == 1)
        #expect(Set(registered.joined().map(\.identifier)) == Set(NotificationKind.allCases.map(\.rawValue)))
        #expect(registered.joined().allSatisfy { $0.actions.map(\.identifier) == [NotificationCategories.openAction] })
    }
}
