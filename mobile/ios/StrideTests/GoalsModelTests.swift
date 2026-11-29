import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// What the Goals side shows: the three filters and their counts, each row
/// from the server's fields in the server's order, which goal a row opens,
/// Show more, and what it shows with no goals, offline, after a refresh,
/// after a sign-out and when answers race.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct GoalsModelTests {
    typealias Filter = Operations.ListMyGoals.Input.Query.FilterPayload

    private nonisolated static let english = Locale(identifier: "en")
    private nonisolated static let fetched = Date(timeIntervalSince1970: 1_795_000_000)

    // MARK: Filters

    @Test("Open is the default filter")
    func openIsDefault() async throws {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let model = GoalsModel(api: try Self.api(heard: asked))
        #expect(model.filter == .open)
        #expect(model.state == .loading)
        #expect(model.count == nil)

        await model.load()

        #expect(model.filter == .open)
        #expect(asked.withLock { $0 } == ["open/1"])
        #expect(model.rows.map(\.goal.card.identifier) == ["G93", "G91", "G88"])
        #expect(model.filters == [.open, .done, .noTarget])
        #expect(model.filters.map { $0.label.resolved(in: Self.english) } == ["Open", "Done", "No target"])
        #expect(model.filters.map(model.count(for:)) == [3, 1, 1])
        #expect(model.count == 3)
    }

    @Test("each filter asks the API by the name it knows")
    func filterQueries() {
        #expect(GoalsFilter.allCases.map(\.query) == [.open, .done, .noTarget])
        #expect(GoalsFilter.allCases.map(\.query.rawValue) == ["open", "done", "no_target"])
    }

    @Test("No target shows only goals outside targets")
    func noTarget() async throws {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let model = GoalsModel(api: try Self.api(heard: asked))
        await model.load()

        await model.select(.noTarget)

        #expect(model.filter == .noTarget)
        #expect(asked.withLock { $0 } == ["open/1", "no_target/1"])
        #expect(model.rows.map(\.goal.card.identifier) == ["G93"])
        let row = try #require(model.rows.first)
        #expect(row.target == nil)
        #expect(row.targetText(in: Self.english) == "No target")
        #expect(row.targetInk == .ink2)
        #expect(String(row.place(in: Self.english).characters) == "Mobile · No target")
    }

    @Test("Done shows the done goals with their Done pill")
    func done() async throws {
        let model = GoalsModel(api: try Self.api())
        await model.load()

        await model.select(.done)

        #expect(model.rows.map(\.goal.card.identifier) == ["G80"])
        let row = try #require(model.rows.first)
        #expect(row.goal.badge?.label.resolved(in: Self.english) == "Done")
        #expect(row.goal.badge?.tone == .done)
    }

    @Test("choosing the filter shown asks nothing again")
    func sameFilter() async throws {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let model = GoalsModel(api: try Self.api(heard: asked))
        await model.load()

        await model.select(.open)

        #expect(asked.withLock { $0 } == ["open/1"])
    }

    @Test("an empty filter shows its empty state")
    func emptyFilter() async throws {
        let bodies = try Self.stubBodies().merging(["done/1": try FixtureAPI.goalList(.done, empty: true)]) { $1 }
        let model = GoalsModel(api: try Self.api(bodies))
        await model.load()
        #expect(model.state == .list)

        await model.select(.done)

        #expect(model.state == .empty)
        #expect(model.rows.isEmpty)
        #expect(model.canShowMore == false)
        #expect(model.filters.map(model.count(for:)) == [3, 0, 1])
        #expect(LocalizedStringResource.goalsEmpty.resolved(in: Self.english) == "No goals match this filter.")

        await model.select(.open)
        #expect(model.state == .list)
    }

    // MARK: Rows

    @Test("rows are newest first, in the server's order")
    func newestFirst() async throws {
        // The server sorts; the app keeps its order rather than sorting by id
        // or identifier, either of which would put G93 first.
        let body = try Self.body(.open) { data in
            var goals = try #require(data["goals"] as? [[String: Any]])
            goals.swapAt(0, 2)
            data["goals"] = goals
        }
        let model = GoalsModel(api: try Self.api(["open/1": body]))

        await model.load()

        #expect(model.rows.map(\.goal.card.identifier) == ["G88", "G91", "G93"])
    }

    @Test("each row reads the server's goal: its badge, progress, note, board and target")
    func rowFields() async throws {
        let model = GoalsModel(api: try Self.api())
        await model.load()
        try #require(model.rows.count == 3)
        let runners = model.rows[1]
        let ship = model.rows[2]

        #expect(runners.goal.badge?.label.resolved(in: Self.english) == "Hook failed")
        #expect(runners.goal.badge?.tone == .blocked)
        #expect(runners.goal.note(in: Self.english) == "1 in progress")
        #expect(String(runners.place(in: Self.english).characters) == "Platform · 1.0 launch")
        #expect(runners.targetInk == .ink3)
        #expect(ship.goal.badge == nil)
        #expect(ship.goal.fraction(in: Self.english) == "4/9")
        #expect(ship.goal.card.progress == ProgressCounts(total: 9, done: 4, review: 1, doing: 2, blocked: 0))
        #expect(ship.goal.note(in: Self.english) == "1 waiting on you · 2 in progress")
        #expect(ship.target == "1.0 launch")
    }

    @Test("goals from boards in several workspaces show together, each with its board")
    func severalWorkspaces() async throws {
        let body = try Self.body(.open) { data in
            var goals = try #require(data["goals"] as? [[String: Any]])
            goals[0]["board"] = ["id": 31, "name": "Shared with me"]
            goals[2]["board"] = ["id": 20, "name": "Personal"]
            data["goals"] = goals
        }
        let model = GoalsModel(api: try Self.api(["open/1": body]))

        await model.load()

        #expect(model.rows.map(\.goal.board) == ["Shared with me", "Platform", "Personal"])
    }

    /// The row's link pushes this route; `GoalsUITests` taps it.
    @Test("Tapping opens Goal status")
    func tapOpensGoal() async throws {
        let model = GoalsModel(api: try Self.api())
        await model.load()

        #expect(model.rows.map(\.route) == [.goal(4810), .goal(4800), .goal(4790)])
    }

    // MARK: Show more

    @Test("Show more adds the next page, leaving out goals already shown")
    func showMore() async throws {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let model = GoalsModel(api: try Self.api(try Self.pagedBodies(), heard: asked))
        await model.load()
        #expect(model.canShowMore)

        await model.loadMore()

        #expect(asked.withLock { $0 } == ["open/1", "open/2"])
        #expect(model.rows.map(\.goal.card.identifier) == ["G93", "G91", "G88", "G70"])
        #expect(model.canShowMore == false)
        #expect(model.isLoadingMore == false)
    }

    @Test("a next page that lands after a newer first page showed is dropped")
    func pageAfterReloadDropped() async throws {
        let gate = RequestGate()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let reloading = OSAllocatedUnfairLock(initialState: false)
        let reloaded = try Self.body(.open) { data in
            var goals = try #require(data["goals"] as? [[String: Any]])
            goals[0]["title"] = "Reloaded"
            data["goals"] = goals
            data["next_page"] = 2
        }
        let bodies = try Self.pagedBodies()
        let api = FixtureAPI(
            answeringPath: { id, path in
                guard id == Operations.ListMyGoals.id else { return nil }
                let key = Self.key(of: path)
                if key == "open/1", reloading.withLock({ $0 }) { return (200, reloaded) }
                return bodies[key].map { (200, $0) }
            },
            hold: { id in
                guard id == Operations.ListMyGoals.id else { return }
                // The second ask is Show more's.
                let call = calls.withLock { count in
                    count += 1
                    return count
                }
                if call == 2 { await gate.wait() }
            }
        ).client
        let model = GoalsModel(api: api)
        await model.load()

        let more = Task { await model.loadMore() }
        await gate.untilHeld()
        reloading.withLock { $0 = true }
        await model.load()
        #expect(model.rows.first?.goal.card.title == "Reloaded")
        gate.open()
        await more.value

        #expect(model.rows.map(\.goal.card.identifier) == ["G93", "G91", "G88"])
        #expect(model.rows.first?.goal.card.title == "Reloaded")
        #expect(model.canShowMore)
    }

    @Test("a next page that set out before a sign-out is dropped, though the same filter shows again")
    func pageAfterSignOutDropped() async throws {
        let gate = RequestGate()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let api = FixtureAPI(
            answeringPath: Self.routed(try Self.pagedBodies()),
            hold: { id in
                guard id == Operations.ListMyGoals.id else { return }
                // The second ask is Show more's.
                let call = calls.withLock { count in
                    count += 1
                    return count
                }
                if call == 2 { await gate.wait() }
            }
        ).client
        let model = GoalsModel(api: api)
        await model.load()

        let more = Task { await model.loadMore() }
        await gate.untilHeld()
        model.forget()
        await model.load()
        gate.open()
        await more.value

        #expect(model.rows.map(\.goal.card.identifier) == ["G93", "G91", "G88"])
        #expect(model.canShowMore)
        #expect(model.isLoadingMore == false)
    }

    @Test("a Show more on its way waits only on its own filter")
    func loadingMorePerFilter() async throws {
        let gate = RequestGate()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let api = FixtureAPI(
            answeringPath: Self.routed(try Self.pagedBodies()),
            hold: { id in
                guard id == Operations.ListMyGoals.id else { return }
                let call = calls.withLock { count in
                    count += 1
                    return count
                }
                if call == 2 { await gate.wait() }
            }
        ).client
        let model = GoalsModel(api: api)
        await model.load()

        let more = Task { await model.loadMore() }
        await gate.untilHeld()
        #expect(model.isLoadingMore)
        await model.select(.done)
        #expect(model.isLoadingMore == false)
        gate.open()
        await more.value

        #expect(model.isLoadingMore == false)
        #expect(model.loadingMore.isEmpty)
    }

    // MARK: Offline and refresh

    @Test("Refresh errors keep the cache: a failed refresh keeps the rows shown and marks them offline")
    func failedRefreshKeeps() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let model = GoalsModel(api: try Self.api(isOffline: isOffline), cache: cache, now: { Self.fetched })
        await model.load()
        #expect(model.offlineBanner == nil)

        isOffline.withLock { $0 = true }
        await model.load()

        #expect(model.rows.map(\.goal.card.identifier) == ["G93", "G91", "G88"])
        #expect(model.isOffline)
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
        #expect(try await cache.cached(.goals(filter: .open))?.value.goals.map(\.identifier) == ["G93", "G91", "G88"])

        isOffline.withLock { $0 = false }
        await model.load()
        #expect(model.isOffline == false)
        #expect(model.offlineBanner == nil)
        withExtendedLifetime(container) {}
    }

    @Test("offline, each filter's cached first page shows with when it was fetched")
    func offlineShowsCache() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let online = GoalsModel(api: try Self.api(), cache: cache, now: { Self.fetched })
        await online.load()
        await online.select(.noTarget)

        let offline = GoalsModel(api: FixtureAPI(unreachable: [Operations.ListMyGoals.id]).client, cache: cache)
        await offline.load()
        #expect(offline.rows.map(\.goal.card.identifier) == ["G93", "G91", "G88"])
        #expect(offline.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
        #expect(offline.filters.map(offline.count(for:)) == [3, 1, 1])

        await offline.select(.noTarget)
        #expect(offline.rows.map(\.goal.card.identifier) == ["G93"])
        await offline.select(.done)
        #expect(offline.state == .nothingSaved)
        #expect(offline.offlineBanner == nil)
        withExtendedLifetime(container) {}
    }

    @Test("offline with nothing saved says so, rather than loading for ever")
    func nothingSaved() async {
        let model = GoalsModel(api: FixtureAPI(unreachable: [Operations.ListMyGoals.id]).client)

        await model.load()

        #expect(model.state == .nothingSaved)
        #expect(model.offlineBanner == nil)
        #expect(model.count == nil)
    }

    @Test("pull to refresh on the Goals side asks for the chosen filter again")
    func refreshFollowsTheFilter() async throws {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let agents = AgentsModel(api: try Self.api(heard: asked))
        agents.side = .goals
        await agents.refresh()
        await agents.goalList.select(.done)

        await agents.refresh()

        #expect(asked.withLock { $0 } == ["open/1", "done/1", "done/1"])
    }

    @Test("coming back online asks again")
    func reconnectReloads() async throws {
        let connection = ConnectivitySwitch(online: true)
        let renamed = OSAllocatedUnfairLock(initialState: false)
        let renamedBody = try Self.body(.open) { data in
            var goals = try #require(data["goals"] as? [[String: Any]])
            goals[0]["title"] = "Renamed"
            data["goals"] = goals
        }
        let bodies = try Self.stubBodies()
        let api = FixtureAPI(answeringPath: { id, path in
            guard id == Operations.ListMyGoals.id else { return nil }
            return renamed.withLock({ $0 }) ? (200, renamedBody) : bodies[Self.key(of: path)].map { (200, $0) }
        }).client
        let model = GoalsModel(api: api, connectivity: connection.connectivity)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.isListening }
        await model.load()

        connection.set(online: false)
        await waitUntil { model.isOnline == false }
        #expect(model.isOffline)
        renamed.withLock { $0 = true }
        connection.set(online: true)

        await waitUntil { model.rows.first?.goal.card.title == "Renamed" }
        #expect(model.isOffline == false)
    }

    // MARK: The switch

    @Test("the switch's Goals segment counts the open goals, and the banner follows the side")
    func switchCount() async throws {
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let goals = GoalsModel(api: try Self.api(isOffline: isOffline), now: { Self.fetched })
        let agents = AgentsModel(api: FixtureAPI().client, goalList: goals, now: { Self.fetched })
        #expect(agents.count(for: .goals) == nil)

        await agents.load()
        await goals.load()
        #expect(agents.count(for: .goals) == 3)

        isOffline.withLock { $0 = true }
        await goals.load()
        #expect(agents.sideBanner == nil)
        agents.side = .goals
        #expect(agents.sideBanner == OfflineBannerContent(fetchedAt: Self.fetched))
    }

    // MARK: Races and sign-out

    @Test("Single loader: an older answer that lands after a newer one does not replace it")
    func olderAnswerDropped() async throws {
        let gate = RequestGate()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let answers = OSAllocatedUnfairLock(initialState: 0)
        let newer = try Self.body(.open) { data in
            var goals = try #require(data["goals"] as? [[String: Any]])
            goals[0]["title"] = "Newer"
            data["goals"] = goals
        }
        let bodies = try Self.stubBodies()
        // FixtureAPI picks the answer after the hold, so count answers, not
        // calls: the newer load answers first, and the older one, let go
        // afterwards, answers with the stub list.
        let api = FixtureAPI(
            answeringPath: { id, path in
                guard id == Operations.ListMyGoals.id else { return nil }
                let answer = answers.withLock { count in
                    count += 1
                    return count
                }
                return answer == 1 ? (200, newer) : bodies[Self.key(of: path)].map { (200, $0) }
            },
            hold: { id in
                guard id == Operations.ListMyGoals.id else { return }
                let call = calls.withLock { count in
                    count += 1
                    return count
                }
                if call == 1 { await gate.wait() }
            }
        ).client
        let model = GoalsModel(api: api)

        let older = Task { await model.load() }
        await gate.untilHeld()
        await model.load()
        #expect(model.rows.first?.goal.card.title == "Newer")
        gate.open()
        await older.value

        #expect(model.rows.first?.goal.card.title == "Newer")
    }

    @Test("Single loader: an older filter's answer keeps to its filter and leaves the newer counts")
    func otherFilterAnswer() async throws {
        let gate = RequestGate()
        let first = OSAllocatedUnfairLock(initialState: true)
        let done = try Self.body(.done) { data in
            data["filters"] = ["open": 5, "done": 1, "no_target": 2]
        }
        let bodies = try Self.stubBodies().merging(["done/1": done]) { $1 }
        let api = FixtureAPI(
            answeringPath: Self.routed(bodies),
            hold: { id in
                guard id == Operations.ListMyGoals.id else { return }
                // Only the first ask, for Open, is held.
                let isFirst = first.withLock { value in
                    defer { value = false }
                    return value
                }
                if isFirst { await gate.wait() }
            }
        ).client
        let model = GoalsModel(api: api)

        let open = Task { await model.load() }
        await gate.untilHeld()
        await model.select(.done)
        gate.open()
        await open.value

        #expect(model.filter == .done)
        #expect(model.rows.map(\.goal.card.identifier) == ["G80"])
        #expect(model.filters.map(model.count(for:)) == [5, 1, 2])
    }

    @Test("a sign-out drops the goals the router's Agents tab shows and goes back to Open")
    func signOutClears() async throws {
        let router = AppRouter(api: FixtureAPI(answeringPath: Self.routed(try Self.stubBodies())).client)
        await router.refresh()
        #expect(router.agents.goalList.rows.count == 3)
        await router.agents.goalList.select(.done)
        #expect(router.agents.goalList.filter == .done)

        router.follow(.signIn)

        #expect(router.agents.goalList.rows.isEmpty)
        #expect(router.agents.goalList.state == .loading)
        #expect(router.agents.goalList.filter == .open)
        #expect(router.agents.count(for: .goals) == nil)
    }

    @Test("an answer that lands after a sign-out is not shown")
    func answerAfterForgetDropped() async throws {
        let gate = RequestGate()
        let api = FixtureAPI(
            answeringPath: Self.routed(try Self.stubBodies()),
            hold: { id in
                if id == Operations.ListMyGoals.id { await gate.wait() }
            }
        ).client
        let model = GoalsModel(api: api)

        let load = Task { await model.load() }
        await gate.untilHeld()
        model.forget()
        gate.open()
        await load.value

        #expect(model.rows.isEmpty)
        #expect(model.state == .loading)
        #expect(model.count == nil)
    }

    // MARK: Locales

    @Test("every locale reads the filters, the empty state and each row's place in full", arguments: ["de", "en", "es", "fr", "ja", "pt", "zh"])
    func everyLocale(identifier: String) async throws {
        let locale = Locale(identifier: identifier)
        let model = GoalsModel(api: try Self.api())
        await model.load()
        let tidy = try #require(model.rows.first)
        let ship = try #require(model.rows.last)

        let labels = model.filters.map { $0.label.resolved(in: locale) }
        let noTarget = String(tidy.place(in: locale).characters)
        let shipPlace = String(ship.place(in: locale).characters)
        let texts = labels + [
            LocalizedStringResource.goalsFilterLabel.resolved(in: locale),
            LocalizedStringResource.goalsLoading.resolved(in: locale),
            LocalizedStringResource.goalsEmpty.resolved(in: locale),
            noTarget,
            try #require(ship.goal.note(in: locale)),
        ]
        for text in texts {
            #expect(text.isEmpty == false, "\(identifier)")
            #expect(text.contains("%") == false, "\(identifier): \(text)")
            #expect(text.contains("{") == false, "\(identifier): \(text)")
        }
        #expect(Set(labels).count == 3, "\(identifier): \(labels)")
        #expect(noTarget.hasPrefix("Mobile · ") && noTarget.count > "Mobile · ".count, "\(identifier): \(noTarget)")
        #expect(shipPlace == "Mobile · 1.0 launch", "\(identifier): \(shipPlace)")
        if identifier != "en" {
            let english = model.filters.map { $0.label.resolved(in: Self.english) }
            #expect(zip(labels, english).allSatisfy { $0 != $1 }, "\(identifier) reads English: \(labels)")
            #expect(noTarget != "Mobile · No target", "\(identifier) reads English: \(noTarget)")
        }
    }

    // MARK: Fixtures

    /// The key a `listMyGoals` path asks for, its filter and page, such as
    /// "open/1".
    private nonisolated static func key(of path: String) -> String {
        let items = URLComponents(string: path)?.queryItems ?? []
        let filter = items.first { $0.name == "filter" }?.value ?? "open"
        let page = items.first { $0.name == "page" }?.value ?? "1"
        return "\(filter)/\(page)"
    }

    /// Answers `listMyGoals` with the body for its filter and page, and lets
    /// every other operation fall through to its fixture.
    private nonisolated static func routed(
        _ bodies: [String: Data],
        heard: OSAllocatedUnfairLock<[String]>? = nil
    ) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        { id, path in
            guard id == Operations.ListMyGoals.id else { return nil }
            let key = key(of: path)
            heard?.withLock { $0.append(key) }
            return bodies[key].map { (200, $0) }
        }
    }

    /// Each filter's first page of the stub list.
    private static func stubBodies() throws -> [String: Data] {
        var bodies: [String: Data] = [:]
        for filter in Filter.allCases {
            bodies["\(filter.rawValue)/1"] = try FixtureAPI.goalList(filter)
        }
        return bodies
    }

    /// The stub list with a second page of Open: G88 again, which shows once,
    /// and G70.
    private static func pagedBodies() throws -> [String: Data] {
        let first = try body(.open) { $0["next_page"] = 2 }
        let second = try body(.open) { data in
            let goals = try #require(data["goals"] as? [[String: Any]])
            let ship = try #require(goals.last)
            var older = ship
            older["id"] = 4600
            older["identifier"] = "G70"
            data["goals"] = [ship, older]
            data["page"] = 2
        }
        return try stubBodies().merging(["open/1": first, "open/2": second]) { $1 }
    }

    /// A filter's stub body with `edit` applied to its `data`.
    private static func body(_ filter: Filter, edit: (inout [String: Any]) throws -> Void) throws -> Data {
        let base = try FixtureAPI.goalList(filter)
        let root = try JSONSerialization.jsonObject(with: base) as? [String: Any]
        var data = try #require(root?["data"] as? [String: Any])
        try edit(&data)
        return try JSONSerialization.data(withJSONObject: ["data": data])
    }

    /// A client that answers `listMyGoals` from `bodies` (the stub list when
    /// nil), records each filter and page it answers in `heard`, and fails
    /// every request while `isOffline` holds.
    private static func api(
        _ bodies: [String: Data]? = nil,
        heard: OSAllocatedUnfairLock<[String]>? = nil,
        isOffline: OSAllocatedUnfairLock<Bool>? = nil
    ) throws -> some StrideAPI {
        FixtureAPI(
            isOffline: { isOffline?.withLock { $0 } ?? false },
            answeringPath: routed(try bodies ?? stubBodies(), heard: heard)
        ).client
    }
}
