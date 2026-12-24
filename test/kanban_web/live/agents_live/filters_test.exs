defmodule KanbanWeb.AgentsLive.FiltersTest do
  @moduledoc """
  The status filter of `/agents` and the roster worked out again on each tick
  (W3297), without a page.
  """
  # Not async: the query counter is a global telemetry handler.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Metrics
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentsLive.Filters

  @zone "Etc/UTC"

  defp agent(name, fields), do: struct!(%Agent{name: name, status: :working}, fields)

  # One agent in each status, and one that reports nothing in none of them.
  defp agents do
    [
      agent("active", signal: :active),
      agent("quiet", signal: :quiet),
      agent("silent", signal: :silent),
      agent("failed", signal: :failed),
      agent("between", status: :idle, between_tasks: [%{activity: "after_goal"}]),
      agent("waiting", status: :waiting),
      agent("idle", status: :idle),
      agent("unlit", signal: nil)
    ]
  end

  defp names(agents), do: Enum.map(agents, & &1.name)

  describe "parse_status/1" do
    test "Filters.parse_status accepts only Active, Quiet, Silent, Failed hook, Between tasks, Waiting and Idle" do
      accepted = ~w(active quiet silent failed_hook between_tasks waiting idle)

      assert Enum.map(accepted, &Filters.parse_status/1) ==
               [:active, :quiet, :silent, :failed_hook, :between_tasks, :waiting, :idle]

      assert Filters.statuses() == Enum.map(accepted, &Filters.parse_status/1)
    end

    test "ignores a name that is not a status, also one that is an atom" do
      for value <- ["working", "failed", "stuck", "nil", "Active", " active", "active ", ""] do
        assert Filters.parse_status(value) == nil, "accepted #{inspect(value)}"
      end
    end

    test "ignores a value that is not a string" do
      for value <- [nil, :active, 1, ["active"], %{"active" => "active"}] do
        assert Filters.parse_status(value) == nil, "accepted #{inspect(value)}"
      end
    end

    test "creates no atom for an unknown value" do
      value = "status_#{System.unique_integer([:positive])}_unknown"

      assert Filters.parse_status(value) == nil
      assert_raise ArgumentError, fn -> String.to_existing_atom(value) end
    end
  end

  describe "parse_view/1" do
    test "Filters.parse_view maps wall to :wall and anything else to :roster" do
      assert Filters.parse_view("wall") == :wall
      assert Filters.parse_view("roster") == :roster
    end

    test "gives the roster for any other value, a non-string and a near miss included" do
      for value <- [
            "",
            "WALL",
            "Wall",
            " wall",
            "wall ",
            "walls",
            "nonsense",
            nil,
            :wall,
            1,
            ["wall"],
            %{}
          ] do
        assert Filters.parse_view(value) == :roster, "accepted #{inspect(value)}"
      end
    end

    test "creates no atom for an unknown value" do
      value = "view_#{System.unique_integer([:positive])}_unknown"

      assert Filters.parse_view(value) == :roster
      assert_raise ArgumentError, fn -> String.to_existing_atom(value) end
    end
  end

  describe "query/3" do
    test "names only what is chosen" do
      assert Filters.query(nil, nil, :roster) == []
      assert Filters.query(7, nil, :roster) == [board_id: 7]
      assert Filters.query(nil, :quiet, :roster) == [status: :quiet]
      assert Filters.query(nil, nil, :wall) == [view: :wall]
    end

    test "keeps the board and the status with the wall, in one order" do
      assert Filters.query(7, :failed_hook, :wall) == [
               board_id: 7,
               status: :failed_hook,
               view: :wall
             ]
    end

    test "gives the roster for a view that is not the wall" do
      assert Filters.query(7, :idle, :bogus) == [board_id: 7, status: :idle]
    end
  end

  describe "filter_agents/2" do
    test "Filters.filter_agents keeps only agents in the chosen status" do
      kept = Map.new(Filters.statuses(), &{&1, names(Filters.filter_agents(agents(), &1))})

      assert kept == %{
               active: ["active"],
               quiet: ["quiet"],
               silent: ["silent"],
               failed_hook: ["failed"],
               between_tasks: ["between"],
               waiting: ["waiting"],
               idle: ["idle"]
             }
    end

    test "Filters.filter_agents with no status returns every agent" do
      assert Filters.filter_agents(agents(), nil) == agents()
    end

    test "keeps the order of the agents" do
      agents = for name <- ~w(c a b), do: agent(name, signal: :quiet)

      assert names(Filters.filter_agents(agents, :quiet)) == ~w(c a b)
    end

    test "keeps an agent in each status that fits it" do
      both = agent("both", signal: :silent, status: :waiting, between_tasks: [%{}])

      for status <- [:silent, :waiting, :between_tasks] do
        assert Filters.filter_agents([both], status) == [both]
      end

      assert Filters.filter_agents([both], :idle) == []
    end

    test "returns no agent of an empty roster" do
      for status <- [nil | Filters.statuses()],
          do: assert(Filters.filter_agents([], status) == [])
    end

    test "counts as many agents as the header does under the same name" do
      health = Metrics.fleet_health_from(agents())

      for {status, count} <- [silent: :silent, failed_hook: :failed_hook] do
        assert length(Filters.filter_agents(agents(), status)) == health[count]
      end

      assert Filters.filter_agents(agents(), :idle) == Enum.filter(agents(), &Metrics.idle?/1)
    end
  end

  describe "fold_idle/2" do
    @now ~U[2026-12-23 12:00:00Z]

    # An agent last active `seconds` before @now.
    defp last_active(name, seconds, fields \\ [status: :idle]) do
      at = @now |> DateTime.to_naive() |> NaiveDateTime.add(-seconds)
      agent(name, [last_active_at: at] ++ fields)
    end

    defp fold(agents, now \\ @now) do
      {shown, older} = Filters.fold_idle(agents, now)
      {names(shown), names(older)}
    end

    # Edge case: exactly 24 hours since the last activity.
    test "An idle agent active exactly 24 hours ago is kept and one second older is folded" do
      agents = [last_active("kept", 86_400), last_active("folded", 86_401)]

      assert fold(agents) == {["kept"], ["folded"]}
      # A fraction of a second past the limit is not yet a second older.
      assert fold(agents, DateTime.add(@now, 900, :millisecond)) == {["kept"], ["folded"]}
      assert fold(agents, DateTime.add(@now, 1)) == {[], ["kept", "folded"]}
    end

    # Edge case: no last activity time.
    test "An idle agent with no last activity time is folded, not shown as recent" do
      assert fold([agent("never", status: :idle), last_active("recent", 60)]) ==
               {["recent"], ["never"]}
    end

    test "keeps an agent that holds a task or has a session between tasks, however old" do
      month = 30 * 86_400

      agents = [
        last_active("waiting", month, status: :waiting),
        last_active("working", month, status: :working),
        last_active("between", month, status: :idle, between_tasks: [%{}]),
        agent("undated", status: :waiting)
      ]

      assert fold(agents) == {names(agents), []}
    end

    test "keeps the order of both lists, and splits no agent into none" do
      agents =
        for {name, hours} <- [c: 1, z: 50, a: 2, y: 30], do: last_active(name, hours * 3600)

      assert fold(agents) == {[:c, :a], [:z, :y]}
      assert fold([]) == {[], []}
    end

    test "follows the configured limit" do
      original = Application.get_env(:kanban, Agents)
      on_exit(fn -> Application.put_env(:kanban, Agents, original) end)
      Application.put_env(:kanban, Agents, idle_hours: 2)

      assert fold([last_active("kept", 7200), last_active("folded", 7201)]) ==
               {["kept"], ["folded"]}
    end
  end

  describe "filter_tiles/2" do
    test "Between tasks keeps the sessions only, in their order" do
      tiles = [%{kind: :task, id: 1}, %{kind: :session, id: 2}, %{kind: :session, id: 3}]

      assert Filters.filter_tiles(tiles, :between_tasks) == tl(tiles)
      assert Filters.filter_tiles([hd(tiles)], :between_tasks) == []
    end

    test "every other status, and none, keeps every tile" do
      tiles = [%{kind: :task, id: 1}, %{kind: :session, id: 2}]

      for status <- [nil | Filters.statuses() -- [:between_tasks]] do
        assert Filters.filter_tiles(tiles, status) == tiles
      end
    end
  end

  describe "unmatched_status/2" do
    test "names the status when it hides every agent" do
      assert Filters.unmatched_status([agent("a", signal: :active)], :silent) == :silent
    end

    test "is nil when an agent is in the status" do
      assert Filters.unmatched_status([agent("a", signal: :active)], :active) == nil
    end

    test "is nil without a status" do
      assert Filters.unmatched_status(agents(), nil) == nil
    end

    test "is nil for an empty roster, which has a line of its own" do
      assert Filters.unmatched_status([], :active) == nil
    end
  end

  describe "recompute_signals/2" do
    setup do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
      %{owner: owner, board: board, ready: ready}
    end

    defp claim(ctx, name, signal_seconds_ago) do
      task = task_fixture(ctx.ready)
      {:ok, task, _} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier, name)
      at = signal_seconds_ago && DateTime.add(DateTime.utc_now(), -signal_seconds_ago)
      # Claimed before any of its signals: an older signal gives no light.
      claimed = :second |> DateTime.utc_now() |> DateTime.add(-3, :hour)

      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(set: [claimed_at: claimed, last_signal_at: at])

      task
    end

    defp sets(ctx), do: ctx.owner |> Scope.for_user() |> LiveRoster.fetch()

    # The sets as they look `seconds` later, with nothing new in them.
    defp later(sets, seconds) do
      age = fn tasks ->
        Enum.map(tasks, fn
          %{last_signal_at: %DateTime{} = at} = task ->
            %{task | last_signal_at: DateTime.add(at, -seconds)}

          task ->
            task
        end)
      end

      %{sets | tasks: age.(sets.tasks), roster_tasks: age.(sets.roster_tasks)}
    end

    defp signals(sets),
      do: sets |> Filters.recompute_signals(@zone) |> Map.new(&{&1.name, &1.signal})

    defp count_queries(fun) do
      ref = :counters.new(1, [])
      id = "w3297-filters-#{System.unique_integer([:positive])}"
      count = fn _event, _measurements, _metadata, _config -> :counters.add(ref, 1, 1) end
      :telemetry.attach(id, [:kanban, :repo, :query], count, nil)

      try do
        {fun.(), :counters.get(ref, 1)}
      after
        :telemetry.detach(id)
      end
    end

    test "Filters.recompute_signals turns Active into Quiet as time passes without a query",
         ctx do
      claim(ctx, "Runner", 0)
      sets = sets(ctx)

      assert signals(sets) == %{"Runner" => :active}
      assert count_queries(fn -> signals(later(sets, 121)) end) == {%{"Runner" => :quiet}, 0}
    end

    test "keeps Active just before 2 minutes and Quiet just before 30", ctx do
      claim(ctx, "Runner", 0)
      sets = sets(ctx)

      assert signals(later(sets, 110)) == %{"Runner" => :active}
      assert signals(later(sets, 30 * 60 - 10)) == %{"Runner" => :quiet}
      assert signals(later(sets, 30 * 60 + 1)) == %{"Runner" => :silent}
    end

    test "gives an agent that reports nothing no light, however long it takes", ctx do
      claim(ctx, "Runner", nil)

      assert signals(later(sets(ctx), 3600)) == %{"Runner" => nil}
    end

    test "moves each agent by its own last signal", ctx do
      claim(ctx, "One", 0)
      claim(ctx, "Two", 100)

      assert signals(later(sets(ctx), 60)) == %{"One" => :active, "Two" => :quiet}
    end

    test "gives the agents of a load, in the live order", ctx do
      claim(ctx, "One", 0)
      claim(ctx, "Two", 600)
      sets = sets(ctx)

      assert Filters.recompute_signals(sets, @zone) ==
               sets |> LiveRoster.agents(@zone) |> Agents.live_order(DateTime.utc_now())
    end

    test "drops a session between tasks once it is Silent, without a query", ctx do
      claim(ctx, "Runner", 0)

      ctx.owner
      |> session_token_fixture(ctx.board)
      |> live_session_fixture(%{agent_name: "Codex"})

      sets = sets(ctx)
      between = &(&1 |> Filters.recompute_signals(@zone) |> Filters.filter_agents(:between_tasks))
      assert names(between.(sets)) == ["Codex"]

      # As the sets look `seconds` later, for the sessions.
      aged = fn seconds ->
        update_in(sets.sessions, fn sessions ->
          Enum.map(sessions, &%{&1 | last_signal_at: DateTime.add(&1.last_signal_at, -seconds)})
        end)
      end

      [young, silent] = [aged.(silent_seconds() - 10), aged.(silent_seconds() + 1)]
      assert names(between.(young)) == ["Codex"]
      assert count_queries(fn -> between.(silent) end) == {[], 0}
    end

    test "gives no agents for the sets of a load that read nothing" do
      assert Filters.recompute_signals(LiveRoster.empty(), @zone) == []
    end

    test "recompute_agent/4 moves only the agent of the identity, and nobody for one not there",
         ctx do
      claim(ctx, "One", 0)
      claim(ctx, "Two", 0)
      sets = sets(ctx)
      agents = Filters.recompute_signals(sets, @zone)
      identity = agents |> Enum.find(&(&1.name == "One")) |> Filters.identity()

      moved = Filters.recompute_agent(agents, later(sets, 600), identity, @zone)
      assert Map.new(moved, &{&1.name, &1.signal}) == %{"One" => :quiet, "Two" => :active}
      assert moved == Agents.live_order(moved, DateTime.utc_now())

      assert Filters.recompute_agent(agents, later(sets, 600), {"One", "nobody"}, @zone) == agents
    end
  end
end
