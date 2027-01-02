import Foundation
import Testing

@testable import StrideKit

struct LiveUpdateTests {
    @Test("a decisions push reads as the inbox the API returns")
    func decisions() async throws {
        let payload = try FixtureAPI.fixture(named: Operations.ListMyDecisions.id)
        let fetched = try await FixtureAPI().client.listMyDecisions().ok.body.json.data

        #expect(LiveUpdate(topic: .inbox, event: "decisions", payload: payload) == .decisions(fetched))
    }

    @Test("an agents push reads as the agents the API returns")
    func agents() async throws {
        let payload = try FixtureAPI.fixture(named: Operations.ListMyAgents.id)
        let fetched = try await FixtureAPI().client.listMyAgents().ok.body.json.data

        #expect(LiveUpdate(topic: .agents, event: "agents", payload: payload) == .agents(fetched))
    }

    @Test("an unknown signal is read as none this build knows, and the rest of the update is kept")
    func unknownSignal() async throws {
        let fixture = try FixtureAPI.fixture(named: Operations.ListMyAgents.id)
        let fetched = try await FixtureAPI().client.listMyAgents().ok.body.json.data
        let text = try #require(String(data: fixture, encoding: .utf8))
        let payload = Data(text.replacing(#""signal": "active""#, with: #""signal": "a_future_signal""#).utf8)

        let update = LiveUpdate(topic: .agents, event: "agents", payload: payload)
        guard case .agents(let roster) = update else {
            Issue.record("the update was dropped: \(String(describing: update))")
            return
        }

        let task = try #require(roster.agents.first?.currentTasks.first)
        let sent = try #require(fetched.agents.first?.currentTasks.first)
        #expect(sent.signal?.value1 == .active)
        #expect(task.signal != nil)
        #expect(task.signal?.value1 == nil)
        #expect(task.identifier == sent.identifier)
        #expect(task.lastSignalAt == sent.lastSignalAt)
        #expect(roster.agents.first?.currentTasks.dropFirst() == fetched.agents.first?.currentTasks.dropFirst())
        #expect(roster.agents.dropFirst() == fetched.agents.dropFirst())
        #expect(roster.goals == fetched.goals)
        #expect(roster.signalMinutes == fetched.signalMinutes)
    }

    @Test("an unknown step does not drop the update, and is read as it was sent")
    func unknownStep() async throws {
        let fixture = try FixtureAPI.fixture(named: Operations.ListMyAgents.id)
        let fetched = try await FixtureAPI().client.listMyAgents().ok.body.json.data
        let text = try #require(String(data: fixture, encoding: .utf8))
        let payload = Data(text.replacing(#""step": "implementation""#, with: #""step": "a_future_step""#).utf8)

        let update = LiveUpdate(topic: .agents, event: "agents", payload: payload)
        guard case .agents(let roster) = update else {
            Issue.record("the update was dropped: \(String(describing: update))")
            return
        }

        let task = try #require(roster.agents.first?.currentTasks.first)
        let sent = try #require(fetched.agents.first?.currentTasks.first)
        #expect(sent.step == "implementation")
        #expect(task.step == "a_future_step")
        #expect(task.stepStartedAt == sent.stepStartedAt)
        #expect(roster.agents.dropFirst() == fetched.agents.dropFirst())
        #expect(roster.goals == fetched.goals)
    }

    @Test("an update whose tasks lack their id or their board's is kept, with the other one", arguments: ["id", "board_id"])
    func withoutTaskIDs(missing: String) throws {
        let fixture = try FixtureAPI.fixture(named: Operations.ListMyAgents.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var body = try #require(root["data"] as? [String: Any])
        var agents = try #require(body["agents"] as? [[String: Any]])
        var first = try #require(agents.first)
        let held = try #require(first["current_tasks"] as? [[String: Any]])
        first["current_tasks"] = held.map { task in task.filter { $0.key != missing } }
        agents[0] = first
        body["agents"] = agents
        root["data"] = body

        let payload = try JSONSerialization.data(withJSONObject: root)
        let update = LiveUpdate(topic: .agents, event: "agents", payload: payload)
        guard case .agents(let roster) = update else {
            Issue.record("the update was dropped: \(String(describing: update))")
            return
        }

        let tasks = try #require(roster.agents.first?.currentTasks)
        #expect(tasks.map(\.identifier) == ["W2711", "W2709"])
        #expect(tasks.map { $0.id == nil } == [missing == "id", missing == "id"])
        #expect(tasks.map { $0.boardId == nil } == [missing == "board_id", missing == "board_id"])
    }

    @Test("an update from a server without the signals is kept whole, with no signal")
    func withoutSignals() throws {
        let payload = Data("""
            {"data": {"goals": [], "agents": [{
              "name": "Claude", "owner": null, "status": "working", "stuck": false, "dormant": false,
              "last_active_at": null, "idle_until": null, "current_task": {"identifier": "W1", "title": "Add it"},
              "current_tasks": [{"identifier": "W1", "title": "Add it", "column": "doing", "claimed_at": null}],
              "between_tasks": [], "today": 0, "last_7d": 0, "via": []
            }]}}
            """.utf8)

        let update = LiveUpdate(topic: .agents, event: "agents", payload: payload)
        guard case .agents(let roster) = update else {
            Issue.record("the update was dropped: \(String(describing: update))")
            return
        }

        let agent = try #require(roster.agents.first)
        #expect(agent.signal == nil)
        #expect(agent.liveReporting == nil)
        #expect(agent.currentTasks.map(\.identifier) == ["W1"])
        #expect(agent.currentTasks.first?.signal == nil)
        #expect(roster.signalMinutes == nil)
    }

    @Test("an event the topic does not send is ignored")
    func wrongEvent() throws {
        let payload = try FixtureAPI.fixture(named: Operations.ListMyDecisions.id)

        #expect(LiveUpdate(topic: .inbox, event: "agents", payload: payload) == nil)
        #expect(LiveUpdate(topic: .inbox, event: "phx_reply", payload: payload) == nil)
    }

    @Test("a payload of the wrong shape is ignored")
    func wrongShape() throws {
        let agents = try FixtureAPI.fixture(named: Operations.ListMyAgents.id)

        #expect(LiveUpdate(topic: .inbox, event: "decisions", payload: agents) == nil)
        #expect(LiveUpdate(topic: .agents, event: "agents", payload: Data("not json".utf8)) == nil)
        #expect(LiveUpdate(topic: .agents, event: "agents", payload: Data("{}".utf8)) == nil)
    }

    @Test("each topic is the server's channel and event")
    func topics() {
        #expect(LiveTopic.inbox.rawValue == "me:inbox")
        #expect(LiveTopic.inbox.event == "decisions")
        #expect(LiveTopic.agents.rawValue == "me:agents")
        #expect(LiveTopic.agents.event == "agents")
    }

    @Test("connects to the Stride server's socket")
    func endpoint() {
        #expect(PhoenixConnection.endpoint.absoluteString == "https://www.stridelikeaboss.com/api/socket")
    }
}
