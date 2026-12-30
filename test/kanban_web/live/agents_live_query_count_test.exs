defmodule KanbanWeb.AgentsLiveQueryCountTest do
  @moduledoc """
  Regression guard for D120: the heavy board-scoped `/agents` data load
  (`fetch_task_sets/2` — the `Agents.fetch_tasks/1` set and the live claims)
  runs ONLY on the connected mount; since W3183 it builds no delivery rollup. The disconnected
  (static) first render must not issue those reads, so it stays instant and the
  per-load query volume is not doubled by an unconditional load running on both
  the disconnected and connected mount.

  Before the fix, mounting `/agents` ran the full load twice; the static render
  alone issued the two fetch sets and the rollup reads. This test seeds a
  dataset large enough that the old path's query volume is unmistakable, then
  asserts the static render stays below a low ceiling while the connected mount
  still renders the full wall (content preserved).

  Not async — it attaches a global telemetry handler to the Repo query event.
  """
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias Kanban.Columns
  alias Kanban.Tasks

  setup [:register_and_log_in_user]

  # Counts the Repo query telemetry events emitted while `fun` runs.
  defp count_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "d120-qc-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config -> :counters.add(ref, 1, 1) end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler_id)
    end

    :counters.get(ref, 1)
  end

  # The queries of one load of the page, which is closed again: a page left open would
  # reload when the next board is seeded, during the next count.
  defp count_load(conn) do
    count_queries(fn ->
      {:ok, view, _html} = live(conn, ~p"/agents")
      GenServer.stop(view.pid)
    end)
  end

  # A workspace with agent activity across several tasks plus a delivery target
  # with a member goal and a bridged in-progress child — enough that the old
  # unconditional load issued its full fetch_task_sets + DeliveryRollup query
  # volume on the (now deferred) disconnected render.
  defp seed_workspace(user) do
    board = board_fixture(user)
    doing = column_fixture(board, %{name: "Doing"})
    done = column_fixture(board, %{name: "Done"})

    seed_agent_tasks(doing, done)
    seed_target_with_bridged_goal(user, doing)
    :ok
  end

  defp seed_agent_tasks(doing, done) do
    for name <- ~w(Ada Claude Codex Grace) do
      {:ok, _} = doing |> task_fixture() |> Tasks.update_task(%{created_by_agent: name})
    end

    {:ok, _} =
      done
      |> task_fixture()
      |> Tasks.update_task(%{
        completed_by_agent: "Ada",
        status: :completed,
        completed_at: DateTime.utc_now() |> DateTime.truncate(:second)
      })
  end

  defp seed_target_with_bridged_goal(user, doing) do
    target = delivery_target_fixture(user, %{target_date: ~D[2026-07-21]})
    goal = task_fixture(doing, %{type: :goal})
    {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})

    {:ok, _} =
      doing
      |> task_fixture()
      |> Tasks.update_task(%{created_by_agent: "Ada", parent_id: goal.id, status: :in_progress})
  end

  test "the disconnected first render defers the heavy data load", %{conn: conn, user: user} do
    seed_workspace(user)

    # A plain GET renders the LiveView with connected?(socket) == false — the
    # disconnected mount. It runs only the request's auth lookup and the board
    # selector query; the task-set fetches and the delivery rollup are deferred
    # to the connected mount. The pre-D120 load issued those reads here too
    # (~15+ queries), so a ceiling well below that trips if the deferral
    # regresses.
    static_queries = count_queries(fn -> get(conn, ~p"/agents") end)

    assert static_queries <= 6,
           "disconnected /agents render issued #{static_queries} queries — the heavy load " <>
             "should be deferred to the connected mount (expected <= 6)"
  end

  test "the connected mount still renders the full wall", %{conn: conn, user: user} do
    seed_workspace(user)

    {:ok, view, html} = live(conn, ~p"/agents")

    # Content is preserved: the connected mount loads the real data, so every
    # agent still appears. The delivery band left the page in W3183.
    assert has_element?(view, "[data-wall-tile]")
    assert html =~ "Ada"
    assert html =~ "Claude"
    refute html =~ "data-delivery-health-band"
  end

  # D125 root cause 2: an agent_event triggered a full load_agents_data/1 on
  # every message (debounced at @refresh_debounce_ms = 250). A burst of events
  # must coalesce into a SINGLE reload — the maybe_schedule_refresh/1 guard drops
  # every event after the first until the scheduled refresh fires. Counting Repo
  # queries over the settle window proves the burst did not fan out into one
  # reload per event.
  test "a burst of agent events coalesces into a single reload", %{conn: conn, user: user} do
    seed_workspace(user)
    {:ok, view, _html} = live(conn, ~p"/agents")

    one_reload =
      count_queries(fn ->
        send(view.pid, {:agent_event, %{}})
        Process.sleep(400)
        _ = render(view)
      end)

    burst =
      count_queries(fn ->
        for _ <- 1..5, do: send(view.pid, {:agent_event, %{}})
        Process.sleep(400)
        _ = render(view)
      end)

    # A single event reloads once (some queries).
    assert one_reload > 0

    # The 5-event burst debounces to one reload, so its query volume matches a
    # single reload — not ~5x. A small slack tolerates incidental variation; a
    # broken debounce (one reload per event) would be far above this ceiling.
    assert burst <= one_reload + 2,
           "a 5-event burst issued #{burst} queries vs #{one_reload} for one reload — " <>
             "the debounce should coalesce the burst into a single reload"
  end

  # W3170: the live claims are read in ONE query per load, never one per agent
  # or per board, so claims spread over many boards add no queries to a reload.
  # One claim is held before the first count, so the held-claims read (W3270),
  # which runs only when a task is held, is in both counts.
  test "/agents query count stays within its limit with claims on many boards",
       %{conn: conn, user: user} do
    seed_workspace(user)
    user |> board_fixture() |> column_fixture(%{name: "Doing"}) |> claim_new_task("First", user)
    {:ok, view, _html} = live(conn, ~p"/agents")

    reload = fn ->
      count_queries(fn ->
        send(view.pid, :refresh_agents_data)
        _ = render(view)
      end)
    end

    before_claims = reload.()

    for n <- 1..5 do
      user
      |> board_fixture()
      |> column_fixture(%{name: "Doing"})
      |> claim_new_task("Claimer #{n}", user)
    end

    await_own_refresh(view)
    with_claims = reload.()

    assert with_claims == before_claims,
           "a reload issued #{with_claims} queries with claims on five more boards vs " <>
             "#{before_claims} before — the claims read must not grow per board or agent"

    assert has_element?(view, "[data-wall-tile-name]", "Claimer 5")
  end

  defp claim_new_task(doing, name, user),
    do: doing |> task_fixture() |> claim_task_fixture(name, user)

  # A claim makes the page schedule a refresh of its own, 250 ms later. Waits
  # until it has run, so that it cannot land inside a count.
  defp await_own_refresh(view, attempts \\ 100) do
    cond do
      not :sys.get_state(view.pid).socket.assigns.refresh_scheduled? ->
        :ok

      attempts == 0 ->
        flunk("the page's own refresh never ran")

      true ->
        Process.sleep(20)
        await_own_refresh(view, attempts - 1)
    end
  end

  # Counts only the held-events read (Kanban.AgentActivity.held_claims/2): the
  # one tasks-rooted query that joins agent_activity_events.
  defp count_held_claim_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "held-claims-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if held_claim_query?(metadata), do: :counters.add(ref, 1, 1)
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler_id)
    end

    :counters.get(ref, 1)
  end

  # The one query for the failed goals joins the same table, whatever is held (D551).
  defp held_claim_query?(%{source: "tasks", query: query}) when is_binary(query),
    do: query =~ ~s(JOIN "agent_activity_events") and not (query =~ "after_goal_result")

  defp held_claim_query?(_metadata), do: false

  # W3270, W3278 and the held-claims read: the step states and the hook outcomes
  # of every held task come from the one held-events query per load, never one
  # per agent, task or board, and not at all when no task is held.
  test "Loading /agents adds one held-claims query", %{conn: conn, user: user} do
    seed_workspace(user)
    {:ok, view, _html} = live(conn, ~p"/agents")

    reload = fn counter ->
      counter.(fn ->
        send(view.pid, :refresh_agents_data)
        _ = render(view)
      end)
    end

    # The filtered counter sees the read when it runs, so a zero is not vacuous.
    unheld_total = reload.(&count_queries/1)
    assert reload.(&count_held_claim_queries/1) == 0

    user |> board_fixture() |> column_fixture(%{name: "Doing"}) |> claim_new_task("Solo", user)
    await_own_refresh(view)
    assert reload.(&count_held_claim_queries/1) == 1
    assert reload.(&count_queries/1) == unheld_total + 1

    for n <- 1..4 do
      doing = user |> board_fixture() |> column_fixture(%{name: "Doing"})
      claim_new_task(doing, "Agent #{n}", user)
      claim_new_task(doing, "Agent #{n}", user)
    end

    await_own_refresh(view)
    assert reload.(&count_held_claim_queries/1) == 1
    assert reload.(&count_queries/1) == unheld_total + 1
    assert has_element?(view, "[data-wall-tile-name]", "Agent 4")
  end

  # W3278: stored hook outcomes on many held tasks and boards are still read in
  # the one held-claims query, so more events add no query to a reload.
  test "agents_live_query_count_test stays within its budget with outcomes loaded",
       %{conn: conn, user: user} do
    seed_workspace(user)
    first = user |> board_fixture() |> column_fixture(%{name: "Doing"})
    first |> claim_new_task("Solo", user) |> failed_hook_event()
    {:ok, view, _html} = live(conn, ~p"/agents")

    reload = fn counter ->
      counter.(fn ->
        send(view.pid, :refresh_agents_data)
        _ = render(view)
      end)
    end

    before_events = reload.(&count_queries/1)
    assert reload.(&count_held_claim_queries/1) == 1

    for n <- 1..4 do
      doing = user |> board_fixture() |> column_fixture(%{name: "Doing"})
      doing |> claim_new_task("Agent #{n}", user) |> failed_hook_event()
      doing |> claim_new_task("Agent #{n}", user) |> failed_hook_event()
    end

    await_own_refresh(view)
    assert reload.(&count_held_claim_queries/1) == 1
    assert reload.(&count_queries/1) == before_events
    assert has_element?(view, "[data-wall-tile-name]", "Agent 4")
  end

  defp failed_hook_event(task) do
    Kanban.AgentActivityFixtures.activity_event_fixture(task, %{
      step: "after_doing",
      state: "failed",
      source: "live",
      attempt: 1,
      reason: nil,
      reason_code: nil,
      failed_command: "mix test",
      occurred_at: DateTime.add(task.claimed_at, 5, :second)
    })
  end

  # Counts only the goal-target lookup (Kanban.Targets.goal_targets/2): the one
  # tasks-rooted query that joins delivery_targets. The rollup's target reads
  # are rooted at delivery_targets, so they do not match.
  defp count_goal_target_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "w3181-gt-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if goal_target_query?(metadata), do: :counters.add(ref, 1, 1)
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler_id)
    end

    :counters.get(ref, 1)
  end

  defp goal_target_query?(%{source: "tasks", query: query}) when is_binary(query),
    do: query =~ ~s(JOIN "delivery_targets")

  defp goal_target_query?(_metadata), do: false

  # Agents, each holding a task under its own targeted goal, across two boards.
  defp seed_targeted_agents(user, count) do
    for board_n <- 1..2 do
      doing = user |> board_fixture() |> column_fixture(%{name: "Doing"})

      for n <- 1..count do
        target = delivery_target_fixture(user, %{name: "Target #{board_n}-#{n}"})
        goal = task_fixture(doing, %{type: :goal})
        {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})

        {:ok, _} =
          doing
          |> task_fixture()
          |> Tasks.update_task(%{
            created_by_agent: "Agent #{board_n}-#{n}",
            parent_id: goal.id,
            status: :in_progress,
            claimed_at: DateTime.add(DateTime.utc_now(), -60, :second)
          })
      end
    end
  end

  # The target lookups of a load of the wall and of a live refresh of it. The first
  # page is closed again, as in `count_load/1`; a caller that seeds more closes the
  # second.
  defp wall_target_lookups(conn) do
    load =
      count_goal_target_queries(fn ->
        {:ok, view, _html} = live(conn, ~p"/agents")
        GenServer.stop(view.pid)
      end)

    {:ok, view, _html} = live(conn, ~p"/agents")

    refresh =
      count_goal_target_queries(fn ->
        send(view.pid, :refresh_agents_data)
        _ = render(view)
      end)

    {load, refresh, view}
  end

  # W3301 showed no target on the wall and ran none of this lookup. Since W3344
  # each tile names its task's goal and target, so a wall load and refresh run
  # it once for all the tiles.
  test "the wall runs one target lookup on a load", %{conn: conn, user: user} do
    seed_targeted_agents(user, 2)
    assert {1, 1, view} = wall_target_lookups(conn)
    GenServer.stop(view.pid)

    # Three times the tiles still take one lookup.
    seed_targeted_agents(user, 4)
    assert {1, 1, view} = wall_target_lookups(conn)

    tiles = view |> render() |> LazyHTML.from_document()
    assert tiles |> LazyHTML.query("[data-wall-tile-target]") |> Enum.count() == 12
    assert has_element?(view, "[data-wall-tile-target]", "Target 2-4")
  end

  test "the wall runs no target lookup when no task has a goal", %{conn: conn, user: user} do
    doing = user |> board_fixture() |> column_fixture(%{name: "Doing"})
    seed_agent_tasks(doing, column_fixture(Kanban.Repo.preload(doing, :board).board))

    assert {0, 0, view} = wall_target_lookups(conn)
    assert has_element?(view, "[data-wall-tile]")
    refute has_element?(view, "[data-wall-tile-context]")
  end

  # The counts before W3183 removed the delivery rollup, the lookup of the
  # target dependencies flag (gone since W3249) and the reassignable-goal reads.
  @pre_w3183_load 20
  @pre_w3183_refresh 12

  # W3339: the wall's stat cards are worked out from the sets the wall already
  # reads. Both counts were measured at a3fbe8af7, before the cards. A load holds
  # the SideNav's :jira_import flag check on the disconnected and on the connected
  # render (W3056), because config/test.exs turns the FunWithFlags cache off, and
  # both hold the read of the live sessions between tasks (W3257).
  @wall_load_baseline 13
  @wall_refresh_baseline 3

  # D521: a load reads the viewer's boards once more after it subscribed to their
  # topics, however many there are, as a board lost before that is told to nobody. A
  # refresh does not, and neither does a load for a viewer with no board.
  @board_reread 1

  # Counts the reads of the stored events across the viewer's tasks
  # (Kanban.AgentActivity.list_latest/2), the only ones with a lateral join.
  defp count_latest_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "w3341-latest-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if metadata.query =~ "LATERAL" and metadata.query =~ "agent_activity_events",
          do: :counters.add(ref, 1, 1)
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler_id)
    end

    :counters.get(ref, 1)
  end

  # W3341: the Latest activity panel adds its one read of the stored events.
  # W3344: a tile names its goal and target, which adds the one target lookup.
  # W3369: the goals whose after-goal step failed are one more read.
  # W3372: the Up next card reads the tasks in progress and the tasks in Ready.
  test "the wall load runs the panel's query, the target lookup, the failed goals' read and Up next's two",
       %{conn: conn, user: user} do
    seed_workspace(user)

    assert count_latest_queries(fn -> {:ok, _view, _html} = live(conn, ~p"/agents") end) == 1
    {:ok, view, _html} = live(conn, ~p"/agents")
    assert count_latest_queries(fn -> reload(view) end) == 1

    load = count_queries(fn -> {:ok, _view, _html} = live(conn, ~p"/agents") end)
    assert load == @wall_load_baseline + @board_reread + 5
    assert count_queries(fn -> reload(view) end) == @wall_refresh_baseline + 5
  end

  # W3372: one more read names the tasks that the rows shown wait for, however many
  # rows, tasks and boards there are.
  test "Up next costs the same however many tasks and boards it is over",
       %{conn: conn, user: user} do
    none = count_load(conn) + @board_reread

    seed_up_next(user, 1, _waiting = 0)
    assert count_load(conn) == none
    seed_up_next(user, 4, 0)
    assert count_load(conn) == none

    for {boards, waiting} <- [{1, 1}, {2, 5}] do
      for _ <- 1..boards, do: seed_up_next(user, 2, waiting)
      assert {boards, count_load(conn)} == {boards, none + 1}
    end

    {:ok, view, _html} = live(conn, ~p"/agents")
    assert has_element?(view, "#wall-up-next-ready", "11 tasks are ready to start")
    assert has_element?(view, "#wall-up-next-blocked", "16 tasks in Ready cannot start yet")

    # The tick keeps what the load read.
    assert count_queries(fn ->
             send(view.pid, :tick)
             render(view)
           end) == 0
  end

  # An AI optimized board with a task in Doing, `ready` tasks that can start, `waiting`
  # ones that wait for the one in Doing, and one that shares a file with it.
  defp seed_up_next(user, ready, waiting) do
    %{"Ready" => column, "Doing" => doing} = ai_board_columns(user)
    file = %{key_files: [%{file_path: "lib/shared.ex", position: 0}]}
    held = doing |> task_fixture(file) |> change_task(status: :in_progress)

    for _ <- 1..waiting//1,
        do: column |> task_fixture() |> change_task(dependencies: [held.identifier])

    for _ <- 1..ready, do: task_fixture(column)
    task_fixture(column, file)
  end

  defp ai_board_columns(user) do
    user
    |> ai_optimized_board_fixture()
    |> Columns.list_columns()
    |> Map.new(&{&1.name, &1})
  end

  defp change_task(task, changes),
    do: task |> Ecto.Changeset.change(changes) |> Kanban.Repo.update!()

  test "the failed goals cost one read of a load, however many there are and on any board",
       %{conn: conn, user: user} do
    seed_workspace(user)
    {:ok, view, _html} = live(conn, ~p"/agents")

    for {boards, goals} <- [{0, 0}, {1, 1}, {3, 2}] do
      for _ <- 1..boards//1, do: seed_failed_goals(user, goals)

      # The open page reloads for the new boards, which must not land inside the count.
      await_own_refresh(view)
      load = count_load(conn)
      assert {boards, load} == {boards, @wall_load_baseline + @board_reread + 5}

      assert {boards, count_queries(fn -> reload(view) end)} ==
               {boards, @wall_refresh_baseline + 5}
    end

    {:ok, view, _html} = live(conn, ~p"/agents")
    tiles = view |> render() |> LazyHTML.from_document() |> LazyHTML.query("[data-wall-goal]")
    assert Enum.count(tiles) == 7

    # The tick keeps what the load read.
    assert count_queries(fn ->
             send(view.pid, :tick)
             render(view)
           end) == 0
  end

  # Goals an agent finished, whose after-goal step failed.
  defp seed_failed_goals(user, count) do
    done = user |> board_fixture() |> column_fixture(%{name: "Done"})

    for n <- 1..count do
      goal =
        done
        |> task_fixture(%{type: :goal})
        |> Ecto.Changeset.change(after_goal_status: :pending)
        |> Kanban.Repo.update!()

      done
      |> task_fixture(%{parent_id: goal.id})
      |> Ecto.Changeset.change(
        status: :completed,
        completed_at: DateTime.utc_now(:second),
        completed_by_agent: "Finisher #{n}",
        completed_by_id: user.id
      )
      |> Kanban.Repo.update!()

      {:ok, _goal} = Tasks.report_after_goal(goal, %{"exit_code" => 1})
    end
  end

  # W3359: a load with no panel open is held to the numbers above. An open one
  # costs its own reads, and none per tile.
  test "a wall reload with a panel open adds only the panel's own queries",
       %{conn: conn, user: user} do
    seed_workspace(user)
    {:ok, view, _html} = live(conn, ~p"/agents")
    count_reload = fn -> count_queries(fn -> reload(view) end) end
    closed = count_reload.()

    render_click(view, "select_agent", %{"agent" => "Ada", "owner" => "none"})
    assert has_element?(view, "[data-live-agent-panel]", "Ada")
    opened = count_reload.()

    scope = Kanban.Accounts.Scope.for_user(user)
    sets = LiveRoster.fetch(scope)
    identity = :sys.get_state(view.pid).socket.assigns.selected_agent
    panel = count_queries(fn -> {:ok, _} = LivePanel.build(scope, identity, sets: sets) end)

    assert panel > 0
    assert opened == closed + panel

    render_click(view, "clear_agent_filter", %{})
    assert count_reload.() == closed
  end

  defp reload(view) do
    send(view.pid, :refresh_agents_data)
    render(view)
  end

  test "the wall's cards add no query to a load", %{conn: conn, user: user} do
    seed_workspace(user)

    load = count_queries(fn -> {:ok, _view, _html} = live(conn, ~p"/agents") end)
    {:ok, view, _html} = live(conn, ~p"/agents")

    refresh =
      count_queries(fn ->
        send(view.pid, :refresh_agents_data)
        _ = render(view)
      end)

    # The five more are the Latest activity panel's (W3341), the target lookup of
    # the tiles (W3344), the failed goals' (W3369) and Up next's two (W3372).
    assert load <= @wall_load_baseline + @board_reread + 5,
           "loading the wall issued #{load} queries vs #{@wall_load_baseline} before the cards"

    assert refresh <= @wall_refresh_baseline + 5,
           "a live refresh issued #{refresh} queries vs #{@wall_refresh_baseline} before the cards"

    # The cards had tasks to count.
    refute has_element?(
             view,
             "[data-wall-stat=created_today] [data-wall-stat-value]",
             ~r/^\s*0\s*$/
           )

    assert has_element?(view, "[data-wall-stat=created_today] [data-wall-stat-value]")
  end

  # W3360: a wall that shows a task waiting for review reads once where the viewer
  # may decide reviews, whatever the number of tiles and boards. The walls above have
  # no such task, so their numbers did not move.
  test "tasks waiting for review add one query to a load of the wall, not one per tile or board",
       %{conn: conn, user: user} do
    seed_workspace(user)

    none = count_load(conn)

    for {boards, tiles} <- [{1, 1}, {2, 3}] do
      for _ <- 1..boards, do: seed_waiting(user, tiles)
      assert {boards, count_load(conn)} == {boards, none + 1}
    end

    {:ok, view, _html} = live(conn, ~p"/agents")

    links =
      view |> render() |> LazyHTML.from_document() |> LazyHTML.query("[data-wall-action=review]")

    assert Enum.count(links) == 7

    # The tick keeps what the load read.
    assert count_queries(fn ->
             send(view.pid, :tick)
             render(view)
           end) == 0
  end

  defp seed_waiting(user, count) do
    review = user |> board_fixture() |> column_fixture(%{name: "Review"})

    for n <- 1..count do
      {:ok, _} =
        review
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Waiting #{n}", needs_review: true})
    end
  end

  # Counts the queries rooted at delivery_targets: the delivery rollup's target
  # reads (DeliveryRollup.build/2). The goal-target lookup is rooted at tasks,
  # so it does not count.
  defp count_rollup_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "w3183-rollup-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if metadata[:source] == "delivery_targets", do: :counters.add(ref, 1, 1)
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler_id)
    end

    :counters.get(ref, 1)
  end

  test "/agents load runs fewer queries than before and none for the rollup",
       %{conn: conn, user: user} do
    seed_workspace(user)

    # The counter sees the rollup when it runs, so a zero below is not vacuous.
    scope = Kanban.Accounts.Scope.for_user(user)
    assert count_rollup_queries(fn -> Kanban.Targets.DeliveryRollup.build(scope) end) > 0

    {load_rollup, load} =
      {count_rollup_queries(fn -> {:ok, _view, _html} = live(conn, ~p"/agents") end),
       count_queries(fn -> {:ok, _view, _html} = live(conn, ~p"/agents") end)}

    {:ok, view, _html} = live(conn, ~p"/agents")

    refresh_rollup =
      count_rollup_queries(fn ->
        send(view.pid, :refresh_agents_data)
        _ = render(view)
      end)

    refresh =
      count_queries(fn ->
        send(view.pid, :refresh_agents_data)
        _ = render(view)
      end)

    assert load_rollup == 0
    assert refresh_rollup == 0
    assert load < @pre_w3183_load
    assert refresh < @pre_w3183_refresh
  end
end
