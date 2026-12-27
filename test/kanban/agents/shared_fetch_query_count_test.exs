defmodule Kanban.Agents.SharedFetchQueryCountTest do
  @moduledoc """
  Proves the W1242 optimization: deriving every Agents-view metric from a single
  shared task fetch issues far fewer DB queries than the old path where each
  metric independently re-ran `Agents.fetch_tasks/1`.

  Not async — it attaches a global telemetry handler to the Repo query event.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.BetweenTasks
  alias Kanban.Tasks

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {:ok, _} =
      column
      |> task_fixture()
      |> Tasks.update_task(%{
        created_by_agent: "Claude",
        completed_by_agent: "Claude",
        claimed_at: now,
        completed_at: now,
        status: :completed,
        time_spent_minutes: 30
      })

    {:ok, _} =
      column
      |> task_fixture()
      |> Tasks.update_task(%{created_by_agent: "Codex", claimed_at: now, status: :in_progress})

    %{scope: Scope.for_user(user), board: board}
  end

  # Counts the Repo query telemetry events emitted while `fun` runs, or with `text`
  # those whose SQL holds it.
  defp count_queries(fun, text \\ "") do
    ref = :counters.new(1, [])
    handler_id = "qc-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if metadata.query =~ text, do: :counters.add(ref, 1, 1)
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

  # The pre-W1242 render path: each metric re-fetched the full task set.
  defp keyword_path(scope) do
    Agents.list_agents(scope: scope)
    Agents.header_stats(scope: scope)
    Agents.fleet_health(scope: scope)
  end

  # The W1242 render path: fetch once, derive everything from the shared list.
  defp shared_path(scope) do
    tasks = Agents.fetch_tasks(scope: scope)
    agents = Agents.list_agents_from(tasks)
    Agents.header_stats_from(tasks)
    Agents.fleet_health_from(agents)
  end

  test "the shared-fetch path issues far fewer queries than the per-metric path", %{scope: scope} do
    # Warm up so the parity between the two paths is measured, not first-call noise.
    keyword_path(scope)
    shared_path(scope)

    keyword_queries = count_queries(fn -> keyword_path(scope) end)
    shared_queries = count_queries(fn -> shared_path(scope) end)

    # The old path re-fetches the task set for each of the 3 consumers. Since the
    # W1733 projection each fetch is now a SINGLE joined SELECT (no main-SELECT +
    # 3 preload batches), so the per-metric path issues about one query per
    # consumer — still more than the shared path.
    assert keyword_queries >= 3

    # The new path fetches once (one projected SELECT) and every derivation reuses
    # that in-memory list with no further queries.
    assert shared_queries == 1
    assert shared_queries < keyword_queries
  end

  # W3257: the live sessions between tasks are one query, however many boards
  # and agents they span, owners included; merging them issues none.
  test "Roster build with sessions adds one query", %{scope: scope, board: first} do
    rolled = fn ->
      [scope: scope] |> Agents.fetch_tasks() |> Agents.list_rolled_up_agents_from()
    end

    without = count_queries(rolled)

    second = ai_optimized_board_fixture(scope.user)

    for {board, name} <- [{first, "Claude"}, {second, "Codex"}, {second, "Gemini"}] do
      scope.user |> session_token_fixture(board) |> live_session_fixture(%{agent_name: name})
    end

    with_sessions =
      count_queries(fn ->
        rolled.()
        |> BetweenTasks.merge(BetweenTasks.fetch(scope: scope))
        |> Agents.fleet_health_from()
      end)

    assert with_sessions == without + 1
    assert length(BetweenTasks.fetch(scope: scope)) == 3
  end

  # W3412: the apps' roster reads each held task's step and hook outcome. This is in the
  # SQL of that read (`Kanban.AgentActivity.held_claims/2`) and of no other one here.
  @claims_read "row_number()"

  test "the roster reads the held claims in one query whatever the number of agents",
       %{scope: scope, board: board} do
    column = column_fixture(board, %{name: "Doing"})
    hold = &(column |> task_fixture() |> claim_task_fixture(&1, scope.user))
    overview = fn -> Agents.list_agents_for_app(scope) end

    hold.("Agent 1")
    one = count_queries(overview)
    assert count_queries(overview, @claims_read) == 1

    for n <- 2..5, do: hold.("Agent #{n}")
    assert Enum.count(overview.().agents, &(&1.status == :working)) == 5

    assert count_queries(overview, @claims_read) == 1
    assert count_queries(overview) == one
  end

  test "the apps' Working count does not read the held claims' events",
       %{scope: scope, board: board} do
    column = column_fixture(board, %{name: "Doing"})
    column |> task_fixture() |> claim_task_fixture("Agent 1", scope.user)

    count = fn -> Agents.working_count_for_app(scope) end
    assert count.() == 1
    assert count_queries(count, @claims_read) == 0
  end
end
