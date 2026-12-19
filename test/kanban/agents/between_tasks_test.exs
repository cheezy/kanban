defmodule Kanban.Agents.BetweenTasksTest do
  @moduledoc """
  Live sessions between tasks on the roster (W3257): `Kanban.Agents.BetweenTasks`
  reads the sessions the viewer can see and merges them onto the rolled-up
  roster, and every count of working agents reads them through
  `Kanban.Agents.working_count_from/1`.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.AgentActivity.Sessions
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.BetweenTasks
  alias Kanban.Agents.Roster
  alias Kanban.Columns

  setup do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    token = session_token_fixture(user, board)

    %{user: user, scope: Scope.for_user(user), board: board, cols: cols, token: token}
  end

  defp rolled_roster(scope) do
    [scope: scope]
    |> Agents.fetch_tasks()
    |> Agents.merge_current_claims(Agents.fetch_current_claims(scope: scope))
    |> Agents.list_rolled_up_agents_from()
  end

  defp roster_with_sessions(scope),
    do: scope |> rolled_roster() |> BetweenTasks.merge(BetweenTasks.fetch(scope: scope))

  defp session(user, attrs) do
    struct!(
      AgentSession,
      Map.merge(
        %{
          owner_id: user.id,
          owner: user,
          agent_name: "Bot",
          activity: "after_goal",
          session_key: session_key(),
          last_signal_at: DateTime.utc_now()
        },
        attrs
      )
    )
  end

  describe "fetch/1" do
    test "reads the live sessions on the viewer's boards", ctx do
      live_session_fixture(ctx.token, %{agent_name: "Bot"})

      assert [%AgentSession{agent_name: "Bot", owner: %{id: owner_id}}] =
               BetweenTasks.fetch(scope: ctx.scope)

      assert owner_id == ctx.user.id
    end

    test "never reads a session on a board the viewer cannot see", ctx do
      stranger = user_fixture()
      theirs = ai_optimized_board_fixture(stranger)
      stranger |> session_token_fixture(theirs) |> live_session_fixture(%{agent_name: "Other"})

      assert BetweenTasks.fetch(scope: ctx.scope) == []
      assert [%{agent_name: "Other"}] = BetweenTasks.fetch(scope: Scope.for_user(stranger))
    end

    test "narrows to one board with :board_id", ctx do
      second = ai_optimized_board_fixture(ctx.user)
      live_session_fixture(ctx.token, %{agent_name: "First"})
      ctx.user |> session_token_fixture(second) |> live_session_fixture(%{agent_name: "Second"})

      assert [%{agent_name: "Second"}] = BetweenTasks.fetch(scope: ctx.scope, board_id: second.id)
      assert length(BetweenTasks.fetch(scope: ctx.scope)) == 2
    end

    test "a scope with no user reads nothing", ctx do
      live_session_fixture(ctx.token)

      assert BetweenTasks.fetch(scope: nil) == []
      assert BetweenTasks.fetch(scope: %Scope{user: nil}) == []
      assert BetweenTasks.fetch([]) == []
    end

    test "Roster ignores a session past the Silent threshold", ctx do
      at = DateTime.utc_now()
      live_session_fixture(ctx.token, %{agent_name: "Bot"}, now: at)
      edge = DateTime.add(at, silent_seconds(), :second)

      assert [_live] = BetweenTasks.fetch(scope: ctx.scope, now: edge)
      assert BetweenTasks.fetch(scope: ctx.scope, now: DateTime.add(edge, 1, :second)) == []

      stale_now = DateTime.add(edge, 1, :second)
      roster = rolled_roster(ctx.scope)

      assert roster
             |> BetweenTasks.merge(BetweenTasks.fetch(scope: ctx.scope, now: stale_now))
             |> Agents.working_count_from() == 0
    end

    test "A claim by the session's token ends Between tasks at once", ctx do
      live_session_fixture(ctx.token, %{agent_name: "Bot"})
      assert [%Agent{between_tasks: [_]}] = roster_with_sessions(ctx.scope)

      {:ok, _ended} = Sessions.end_for_token(ctx.token)

      assert roster_with_sessions(ctx.scope) == []
    end
  end

  describe "merge/2" do
    test "Roster marks an agent with a live session and no claim as between tasks", ctx do
      task_fixture(ctx.cols["Done"], %{created_by_agent: "Bot", created_by_id: ctx.user.id})
      at = DateTime.utc_now()

      [bot] =
        ctx.scope
        |> rolled_roster()
        |> BetweenTasks.merge([session(ctx.user, %{last_signal_at: at})])

      assert bot.name == "Bot"
      assert bot.status == :idle
      assert bot.dormant == false
      assert bot.between_tasks == [%{activity: "after_goal", last_signal_at: at}]
    end

    test "adds an entry for an agent with no tasks, never carrying the session key", ctx do
      [bot] = BetweenTasks.merge([], [session(ctx.user, %{agent_name: "Bot"})])

      assert %Agent{name: "Bot", status: :idle, stuck: false, dormant: false} = bot
      assert bot.owner_key == Integer.to_string(ctx.user.id)
      assert bot.owner == %{id: ctx.user.id, name: ctx.user.name, email: ctx.user.email}
      assert [entry] = bot.between_tasks
      assert Map.keys(entry) |> Enum.sort() == [:activity, :last_signal_at]
      refute inspect(bot) =~ "session_key"
    end

    test "Roster rolls a subagent-named session up to its base name", ctx do
      sessions = [session(ctx.user, %{agent_name: "Bot (stride:task-runner)"})]

      assert [%Agent{name: "Bot", between_tasks: [_]}] = BetweenTasks.merge([], sessions)
    end

    test "a session with no agent name counts under Unknown", ctx do
      assert [%Agent{name: "Unknown", between_tasks: [_]}] =
               BetweenTasks.merge([], [session(ctx.user, %{agent_name: nil})])
    end

    test "Roster keeps an agent with a claim working and lists its other live session as between tasks",
         ctx do
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Bot", ctx.user)

      [bot] = ctx.scope |> rolled_roster() |> BetweenTasks.merge([session(ctx.user, %{})])

      assert bot.status == :working
      assert [_one] = bot.between_tasks
      assert Agents.working_count_from([bot]) == 2
    end

    test "Roster with no sessions is unchanged", ctx do
      task_fixture(ctx.cols["Done"], %{created_by_agent: "Bot", created_by_id: ctx.user.id})
      roster = rolled_roster(ctx.scope)

      assert BetweenTasks.merge(roster, []) == roster
      assert Enum.all?(roster, &(&1.between_tasks == []))
    end

    test "an otherwise dormant agent between tasks is live and counted", ctx do
      dormant = %Agent{name: "Bot", owner_key: Integer.to_string(ctx.user.id), dormant: true}

      [bot] = BetweenTasks.merge([dormant], [session(ctx.user, %{})])

      assert bot.dormant == false
      assert bot.last_active_at
      assert Agents.working_count_from([bot]) == 1
      assert Agents.displayed_roster([bot]) == [bot]
    end

    test "keeps the later of the agent's last activity and the newest signal", ctx do
      owner_key = Integer.to_string(ctx.user.id)

      later =
        NaiveDateTime.utc_now() |> NaiveDateTime.add(3600) |> NaiveDateTime.truncate(:second)

      agent = %Agent{name: "Bot", owner_key: owner_key, status: :idle, last_active_at: later}

      assert [%Agent{last_active_at: ^later}] =
               BetweenTasks.merge([agent], [session(ctx.user, %{})])

      earlier = NaiveDateTime.add(later, -7200)
      session = session(ctx.user, %{})

      signal =
        session.last_signal_at |> DateTime.to_naive() |> NaiveDateTime.truncate(:second)

      assert [%Agent{last_active_at: ^signal}] =
               BetweenTasks.merge([%{agent | last_active_at: earlier}], [session])
    end

    test "lists every session of one agent, newest first", ctx do
      old = DateTime.add(DateTime.utc_now(), -60, :second)
      new = DateTime.utc_now()

      [bot] =
        BetweenTasks.merge([], [
          session(ctx.user, %{last_signal_at: old}),
          session(ctx.user, %{agent_name: "Bot (sub)", last_signal_at: new})
        ])

      assert Enum.map(bot.between_tasks, & &1.last_signal_at) == [new, old]
      assert Agents.working_count_from([bot]) == 2
    end
  end

  describe "working_count_from/1" do
    test "Metrics.working_count_from counts each live session between tasks and each Doing task",
         ctx do
      bob = %Agent{name: "Bob", status: :idle, between_tasks: [%{}, %{}]}
      cid = %Agent{name: "Cid", status: :working, current_tasks: [%{column: :doing}]}
      gone = %Agent{name: "Gone", status: :idle, dormant: true, between_tasks: [%{}]}

      assert Agents.working_count_from([bob, cid, gone]) == 3

      assert Agents.fleet_health_from([bob, cid, gone]) == %{
               working: 3,
               waiting: 0,
               idle: 0,
               stuck: 0,
               silent: 0,
               failed_hook: 0
             }

      assert ctx.scope |> roster_with_sessions() |> Agents.working_count_from() == 0
    end
  end

  describe "Metrics.between_tasks_count_from/1 (W3259)" do
    test "sums the live agents' sessions and leaves out dormant agents" do
      bob = %Agent{name: "Bob", status: :idle, between_tasks: [%{}, %{}]}
      cid = %Agent{name: "Cid", status: :working, between_tasks: [%{}]}
      gone = %Agent{name: "Gone", status: :idle, dormant: true, between_tasks: [%{}]}

      assert Kanban.Agents.Metrics.between_tasks_count_from([bob, cid, gone]) == 3
    end

    test "is 0 for no agents or no sessions" do
      assert Kanban.Agents.Metrics.between_tasks_count_from([]) == 0

      assert Kanban.Agents.Metrics.between_tasks_count_from([
               %Agent{name: "Cid", status: :working}
             ]) == 0
    end
  end

  describe "live_order/2" do
    test "Roster.live_order puts between-tasks agents after working and before waiting" do
      now = DateTime.utc_now()

      working = %Agent{name: "W", owner_key: "none", status: :working}
      waiting = %Agent{name: "A", owner_key: "none", status: :waiting}
      idle = %Agent{name: "I", owner_key: "none", status: :idle}

      older = %Agent{
        name: "B1",
        owner_key: "none",
        status: :idle,
        between_tasks: [%{activity: nil, last_signal_at: DateTime.add(now, -120, :second)}]
      }

      newer = %Agent{
        name: "B2",
        owner_key: "none",
        status: :idle,
        between_tasks: [%{activity: nil, last_signal_at: DateTime.add(now, -5, :second)}]
      }

      assert [idle, waiting, older, newer, working]
             |> Roster.live_order(now)
             |> Enum.map(& &1.name) == ["W", "B2", "B1", "A", "I"]
    end
  end
end
