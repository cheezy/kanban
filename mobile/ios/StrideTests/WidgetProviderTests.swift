import Foundation
import Security
import Testing
import UIKit
import WidgetKit

@testable import Stride
@testable import StrideKit

/// What the Home Screen widget shows, made from what the app left in the app
/// group: the counts, the first rows, the sign-in and offline states, and
/// where each tap goes.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct WidgetProviderTests {
    private static let english = Locale(identifier: "en")
    private static let fetched = Date(timeIntervalSince1970: 1_795_000_000)

    @Test("small shows counts by kind")
    func smallCounts() async throws {
        let content = try await entry(fetchedAt: Self.fetched, at: Self.fetched.addingTimeInterval(60)).content

        #expect(content.state == .decisions)
        #expect(content.countText(in: Self.english) == "4")
        #expect(content.reviews == 1)
        #expect(content.problems == 3)
        #expect(content.detail(in: Self.english) == "1 review · 3 problems")
        #expect(content.smallNote(in: Self.english) == "1 review · 3 problems")
    }

    @Test("either count alone, and neither when there are none")
    func countsLine() {
        let reviews = DecisionsWidgetContent(state: .decisions, count: 2, reviews: 2)
        let problems = DecisionsWidgetContent(state: .decisions, count: 1, problems: 1)
        let neither = DecisionsWidgetContent(state: .decisions, count: 1)

        #expect(reviews.countsLine(in: Self.english) == "2 reviews")
        #expect(problems.countsLine(in: Self.english) == "1 problem")
        #expect(neither.countsLine(in: Self.english) == nil)
    }

    @Test("medium shows the top three")
    func mediumTopThree() async throws {
        let content = try await entry(fetchedAt: Self.fetched, at: Self.fetched).content

        #expect(content.visibleRows.map(\.identifier) == ["W101", "W104", "D21"])
        #expect(content.visibleRows.map(\.kind) == [.review, .released, .claimExpired])
        #expect(content.visibleRows.map { $0.phrase(in: Self.english) } == ["Review · holds up 2", "Released by agent", "Claim expired"])
        #expect(content.mediumNote(in: Self.english) == nil)
    }

    @Test("signed out shows the sign-in entry, whatever is cached")
    func signedOut() async throws {
        let list = try await DecisionFixtures.list(DecisionFixtures.data())
        let loader = DecisionsWidgetLoader(
            signIn: FixedSignInCheck(result: .success(false)),
            decisions: FixedDecisionsReader(list, fetchedAt: Self.fetched)
        )

        let content = await loader.entry(at: Self.fetched).content

        #expect(content == .signedOut)
        #expect(content.showsCount == false)
        #expect(content.rows.isEmpty)
        #expect(content.smallNote(in: Self.english) == "Sign in to see what is waiting on you.")
    }

    @Test("hidden titles show identifiers only")
    func identifiersOnly() async throws {
        let secret = "Rotate the payroll signing key"
        let data = try DecisionFixtures.data { items in
            for index in items.indices {
                var summary = items[index]["summary"] as? [String: Any] ?? [:]
                summary["title"] = secret
                items[index]["summary"] = summary
            }
        }
        let content = try await entry(list: DecisionFixtures.list(data), fetchedAt: Self.fetched, at: Self.fetched).content

        // A row keeps no title at all, so nothing it shows can hold one.
        let shown = content.rows.map { "\($0.identifier ?? "") \($0.phrase(in: Self.english)) \($0.link)" }
        #expect(shown.allSatisfy { $0.contains(secret) == false })
        #expect(content.rows.map(\.identifier) == ["W101", "W104", "D21"])
        #expect(String(describing: content).contains(secret) == false)
    }

    @Test("nothing waiting shows a count of 0 and says so")
    func nothingWaiting() async throws {
        let data = Data(#"{"data": {"items": [], "summary": {"waiting": 0, "held_up": 0, "agents_working": 0}}}"#.utf8)
        let content = try await entry(list: DecisionFixtures.list(data), fetchedAt: Self.fetched, at: Self.fetched).content

        #expect(content.countText(in: Self.english) == "0")
        #expect(content.rows.isEmpty)
        #expect(content.smallNote(in: Self.english) == LocalizedStringResource.nowEmpty.resolved(in: Self.english))
        #expect(content.mediumNote(in: Self.english) == LocalizedStringResource.nowEmpty.resolved(in: Self.english))
    }

    @Test("a list older than a day says when it was read, in place of the counts and the third row")
    func stale() async throws {
        let content = try await entry(fetchedAt: Self.fetched, at: Self.fetched.addingTimeInterval(25 * 60 * 60)).content

        #expect(content.isStale)
        #expect(content.visibleRows.map(\.identifier) == ["W101", "W104"])
        #expect(content.detail(in: Self.english) == "Updated 1d ago")
        #expect(content.mediumNote(in: Self.english) == "Updated 1d ago")
    }

    @Test("a list less than a day old shows no age")
    func fresh() async throws {
        let content = try await entry(fetchedAt: Self.fetched, at: Self.fetched.addingTimeInterval(23 * 60 * 60)).content

        #expect(content.isStale == false)
        #expect(content.visibleRows.count == 3)
        #expect(content.staleLine(in: Self.english) == nil)
    }

    @Test("signed in with nothing cached asks to open the app")
    func notLoaded() async {
        let loader = DecisionsWidgetLoader(
            signIn: FixedSignInCheck(result: .success(true)),
            decisions: FixedDecisionsReader(result: .success(nil))
        )

        let content = await loader.entry(at: Self.fetched).content

        #expect(content == .notLoaded)
        #expect(content.smallNote(in: Self.english) == "Open Stride to see what is waiting on you.")
    }

    @Test(
        "a store that cannot be read yet shows only the title, never signed out",
        arguments: [
            DecisionsWidgetLoader(signIn: FixedSignInCheck(result: .failure(.keychain(errSecInteractionNotAllowed))), decisions: FixedDecisionsReader(result: .success(nil))),
            DecisionsWidgetLoader(signIn: FixedSignInCheck(result: .success(true)), decisions: FixedDecisionsReader(result: .failure(.unavailable))),
            DecisionsWidgetLoader(signIn: nil, decisions: nil)
        ]
    )
    func unavailable(loader: DecisionsWidgetLoader) async {
        let content = await loader.entry(at: Self.fetched).content

        #expect(content == .unavailable)
        #expect(content.showsCount == false)
        #expect(content.smallNote(in: Self.english) == nil)
        #expect(content.mediumNote(in: Self.english) == nil)
    }

    @Test("each row opens what its decision's push opens, and Now otherwise")
    func rowLinks() async throws {
        let list = try await DecisionFixtures.list(DecisionFixtures.data())
        let rows = list.items.compactMap(DecisionsWidgetRow.init)
        let routes = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, Route(url: $0.link)) })

        #expect(routes["review-4812"] == .review(TaskTarget(taskID: 4812, boardID: 12), from: .push))
        #expect(routes["released-9001"] == .now(card: Route.NowCardRef(kind: .released, taskID: 4813, boardID: 12)))
        #expect(routes["claim_expired-4814"] == .now(card: Route.NowCardRef(kind: .claimExpired, taskID: 4814, boardID: 12)))
        // A failed goal hook's task is its goal, as on its push.
        #expect(routes["hook_failed-4815"] == .now(card: Route.NowCardRef(kind: .hookFailed, taskID: 4815, boardID: 12)))
        #expect(routes["ready_empty-12"] == .now(card: nil))
        for row in rows where row.kind.pushKind != nil {
            let keys = try #require(URLComponents(url: row.link, resolvingAgainstBaseURL: false)?.queryItems)
            let push = keys.reduce(into: [AnyHashable: Any]()) { $0[$1.name] = $1.value }
            #expect(Route(url: row.link) == Route(push: push))
        }
    }

    @Test(
        "the medium widget draws the medium face and every other size the small one",
        arguments: [
            (WidgetFamily.systemSmall, DecisionsWidgetSize.small),
            (.systemMedium, .medium),
            (.systemLarge, .small)
        ]
    )
    func faceForSize(family: WidgetFamily, size: DecisionsWidgetSize) {
        #expect(DecisionsWidgetSize(family: family) == size)
    }

    @Test("the widget asks again after half an hour")
    func refreshPolicy() {
        #expect(DecisionsWidgetLoader.nextRefresh(after: Self.fetched) == Self.fetched.addingTimeInterval(30 * 60))
    }

    @Test("the widget's bundle carries the strings, colours and logo it draws with")
    func bundleResources() throws {
        let widget = try #require(try BuiltBundle.embeddedExtensions()["StrideWidgets"])
        let bundle = widget.bundle
        let german = try #require(bundle.url(forResource: "de", withExtension: "lproj").flatMap(Bundle.init(url:)))

        #expect(bundle.url(forResource: "Assets", withExtension: "car") != nil)
        #expect(bundle.localizations.contains("de"))
        #expect(german.localizedString(forKey: "widget_waiting_title", value: nil, table: nil) == "Für Sie offen")
        #expect(UIImage(named: "StrideLogoTile", in: bundle, with: nil) != nil)
        #expect(UIColor(named: "ink", in: bundle, compatibleWith: nil) != nil)
    }

    // MARK: Helpers

    private func entry(fetchedAt: Date, at date: Date) async throws -> DecisionsWidgetEntry {
        try await entry(list: DecisionFixtures.list(DecisionFixtures.data()), fetchedAt: fetchedAt, at: date)
    }

    private func entry(list: Components.Schemas.DecisionList, fetchedAt: Date, at date: Date) async -> DecisionsWidgetEntry {
        let loader = DecisionsWidgetLoader(
            signIn: FixedSignInCheck(result: .success(true)),
            decisions: FixedDecisionsReader(list, fetchedAt: fetchedAt)
        )
        return await loader.entry(at: date)
    }
}
