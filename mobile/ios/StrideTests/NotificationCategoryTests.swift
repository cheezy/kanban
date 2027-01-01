import Foundation
import Testing
import UserNotifications

@testable import Stride
@testable import StrideKit

/// The categories the app registers at launch: one per event type, each with
/// an action that opens the app, and one for a review that also takes a note,
/// titled from the string catalog.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct NotificationCategoryTests {
    @Test("the categories' actions read in the person's language", arguments: [
        ("en", "Open review", "Open"), ("de", "Prüfung öffnen", "Öffnen"), ("ja", "レビューを開く", "開く"),
    ])
    func titlesFromTheCatalog(locale: String, openReview: String, open: String) throws {
        let reviews = [NotificationKind.reviewRequested.rawValue, NotificationCategories.replyCategory]
        let categories = StrideAppDelegate.notificationCategories(in: Locale(identifier: locale))
        let review = try #require(categories.first { $0.identifier == NotificationKind.reviewRequested.rawValue })
        let others = categories.filter { reviews.contains($0.identifier) == false }

        #expect(categories.count == NotificationKind.allCases.count + 1)
        #expect(review.actions.map(\.title) == [openReview])
        #expect(others.count == NotificationKind.allCases.count - 1)
        #expect(others.allSatisfy { $0.actions.map(\.title) == [open] })
    }

    @Test("the reply reads in the person's language", arguments: [
        ("en", "Request changes", "Send", "What needs to change", "Open review"),
        ("de", "Änderungen anfordern", "Senden", "Was geändert werden muss", "Prüfung öffnen"),
        ("ja", "変更を依頼", "送信", "変更が必要な点", "レビューを開く"),
    ])
    func replyFromTheCatalog(
        locale: String, requestChanges: String, send: String, placeholder: String, openReview: String
    ) throws {
        let categories = StrideAppDelegate.notificationCategories(in: Locale(identifier: locale))
        let category = try #require(categories.first { $0.identifier == NotificationCategories.replyCategory })
        let reply = try #require(category.actions.first as? UNTextInputNotificationAction)

        #expect(category.actions.map(\.title) == [requestChanges, openReview])
        #expect(reply.textInputButtonTitle == send)
        #expect(reply.textInputPlaceholder == placeholder)
    }

    @Test("only review_requested has the text action, and it asks to unlock")
    func onlyReviewsTakeText() throws {
        let categories = StrideAppDelegate.notificationCategories()
        let withText = categories.filter { $0.actions.contains { $0 is UNTextInputNotificationAction } }

        #expect(withText.map(\.identifier) == ["review_requested.reply"])
        let reply = try #require(withText.first?.actions.first as? UNTextInputNotificationAction)
        // Unlocked first, so a locked phone sends nothing, and never in front.
        #expect(reply.options == [.authenticationRequired])
    }

    @Test("no category offers an approval")
    func noApprove() {
        let categories = StrideAppDelegate.notificationCategories(in: Locale(identifier: "en"))
        let actions = categories.flatMap(\.actions)

        #expect(Set(actions.map(\.identifier)) == ["open", "request_changes"])
        #expect(actions.contains { $0.title.localizedCaseInsensitiveContains("approve") } == false)
    }

    @Test("the app registers the categories at launch")
    func registeredAtLaunch() throws {
        let delegate = StrideAppDelegate()
        var registered: [Set<UNNotificationCategory>] = []
        delegate.registerCategories = { registered.append($0) }

        #expect(delegate.application(.shared, didFinishLaunchingWithOptions: nil))

        #expect(registered.count == 1)
        let categories = try #require(registered.first)
        #expect(Set(categories.map(\.identifier)) == Set(NotificationKind.allCases.map(\.rawValue) + ["review_requested.reply"]))
        // Every one opens the app, and only the reply does anything else.
        #expect(categories.allSatisfy { $0.actions.last?.identifier == NotificationCategories.openAction })
        #expect(categories.filter { $0.actions.count > 1 }.map(\.identifier) == [NotificationCategories.replyCategory])
    }
}
