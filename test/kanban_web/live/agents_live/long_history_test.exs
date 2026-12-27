defmodule KanbanWeb.AgentsLive.LongHistoryTest do
  @moduledoc """
  `/agents` over a long history while many step events arrive (D526). The test counts the
  updates and the agents worked out, which do not depend on the computer's speed; the
  time limit beside them is generous.
  """
  # Not async: it counts the calls made in any process.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import Kanban.AgentActivityFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import KanbanWeb.AgentsLiveHelpers, only: [count_calls: 2]
  import Phoenix.LiveViewTest

  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.Agents
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentsLive.WallState

  @agents for n <- 1..5, do: "Agent #{n}"
  @finished 5_000
  @events 300
  @time_limit_ms 20_000

  setup :register_and_log_in_user

  # Finished tasks as copies of one, which is much faster than a fixture for each. The
  # newest was finished 5 minutes before `now` and each other 5 minutes before the next.
  defp finish_tasks(column, user, now \\ NaiveDateTime.utc_now(:second)) do
    base = column |> task_fixture() |> Map.take(Task.__schema__(:fields)) |> Map.delete(:id)

    for numbers <- Enum.chunk_every(1..@finished, 500) do
      rows = Enum.map(numbers, &finished(base, &1, NaiveDateTime.add(now, -&1 * 300), user))
      Repo.insert_all(Task, rows)
    end
  end

  defp finished(base, n, at, user) do
    completed_at = DateTime.from_naive!(at, "Etc/UTC")
    agent = Enum.at(@agents, rem(n, 5))

    %{
      base
      | identifier: "X#{n}",
        position: n + 10,
        status: :completed,
        created_by_agent: agent,
        claimed_by_agent: agent,
        completed_by_agent: agent,
        created_by_id: user.id,
        completed_by_id: user.id,
        claimed_at: DateTime.add(completed_at, -600),
        completed_at: completed_at,
        inserted_at: at,
        updated_at: at
    }
  end

  defp claim(agent, board, column, user) do
    task = task_fixture(column)
    {:ok, claimed, _hook} = Tasks.claim_next_task([], user, board.id, task.identifier, agent)
    Repo.preload(claimed, :column)
  end

  defp payload(task, n, user) do
    attrs = %{
      step: Enum.at(~w(explorer planner implementation), rem(n, 3)),
      state: Enum.at(~w(started finished), rem(n, 2)),
      occurred_at: DateTime.add(task.claimed_at, n),
      reason: nil,
      reason_code: nil
    }

    task |> activity_event_fixture(attrs, user) |> ActivityPayload.build(task)
  end

  defp events_held(view) do
    claims = :sys.get_state(view.pid).socket.assigns.task_sets.claims
    claims |> Enum.map(fn {_id, claim} -> length(claim.events) end) |> Enum.sum()
  end

  # The page's own timer applies the events, so this waits for it.
  defp await_events(view, expected, deadline) do
    cond do
      events_held(view) == expected ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("applied #{events_held(view)} of #{expected} events in #{@time_limit_ms} ms")

      true ->
        Process.sleep(20)
        await_events(view, expected, deadline)
    end
  end

  @tag timeout: 120_000
  test "Agents page: 300 events over 5,000 finished tasks are all applied within the time limit",
       %{conn: conn, user: user} do
    board = ai_optimized_board_fixture(user)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    finish_tasks(cols["Done"], user)
    tasks = for agent <- @agents, do: claim(agent, board, cols["Ready"], user)

    {:ok, view, _html} = live(conn, ~p"/agents")
    assert length(:sys.get_state(view.pid).socket.assigns.task_sets.tasks) >= 1_000
    payloads = for n <- 1..@events, do: tasks |> Enum.at(rem(n, 5)) |> payload(n, user)

    updates = {WallState, :apply_payloads, 2}
    derived = {Agents, :list_rolled_up_agents_from, 4}

    {:ok, calls} =
      count_calls([updates, derived], fn ->
        deadline = System.monotonic_time(:millisecond) + @time_limit_ms
        Enum.each(payloads, &Broadcaster.broadcast_agent_activity/1)
        await_events(view, @events, deadline)
      end)

    # Far fewer updates than events, and the agents worked out once in each, and at most
    # twice more by a tick within the time limit.
    assert calls[updates] in 1..div(@events, 10)
    assert calls[derived] <= calls[updates] + 2
  end

  # What a new load of the page shows: today's four counts, the tasks finished today, how
  # many agents are idle and the line of the older ones. And how many queries it took.
  defp shown(conn) do
    {{:ok, view, _html}, queries} = count_queries(fn -> live(conn, ~p"/agents") end)
    page = view |> render() |> LazyHTML.from_document()
    selectors = ["[data-wall-today] dd", "[data-wall-idle] h2", "#wall-idle-older-toggle"]

    rows =
      page |> LazyHTML.query("[data-finished-task]") |> LazyHTML.attribute("data-finished-task")

    {Enum.flat_map(selectors, &texts(page, &1)), rows, queries}
  end

  defp texts(page, selector) do
    for node <- LazyHTML.query(page, selector),
        do: node |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp count_queries(fun) do
    counter = :counters.new(1, [])
    id = "d527-queries-#{System.unique_integer([:positive])}"
    count = fn _event, _measurements, _metadata, _config -> :counters.add(counter, 1, 1) end
    :telemetry.attach(id, [:kanban, :repo, :query], count, nil)

    try do
      result = fun.()
      {result, :counters.get(counter, 1)}
    after
      :telemetry.detach(id)
    end
  end

  defp finish(column, agent, user, days_ago) do
    at = :second |> DateTime.utc_now() |> DateTime.add(-days_ago, :day)

    column
    |> task_fixture()
    |> Ecto.Changeset.change(
      status: :completed,
      inserted_at: DateTime.to_naive(at),
      completed_at: at,
      completed_by_agent: agent,
      completed_by_id: user.id
    )
    |> Repo.update!()
  end

  @tag timeout: 120_000
  test "Agents page: finished counts are the same before and after 5,000 other tasks are updated",
       %{conn: conn, user: user} do
    board = ai_optimized_board_fixture(user)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    today = for agent <- ["Early", "Early", "Late"], do: finish(cols["Done"], agent, user, 0)
    older = finish(cols["Done"], "Older", user, 10)
    kept = Enum.map([older | today], & &1.id)

    long_ago = :second |> NaiveDateTime.utc_now() |> NaiveDateTime.add(-60, :day)
    finish_tasks(cols["Done"], user, long_ago)
    others = from(t in Task, where: t.id not in ^kept)
    completed_at = DateTime.from_naive!(long_ago, "Etc/UTC")
    Repo.update_all(others, set: [inserted_at: long_ago, completed_at: completed_at])

    {texts, rows, queries} = shown(conn)
    # Created, claimed, completed and approved today.
    assert texts == ["3", "0", "3", "0", "Idle · 2", "Show 1 not seen in 24 hours"]
    assert Enum.sort(rows) == today |> Enum.map(& &1.identifier) |> Enum.sort()

    # As a bulk archive does.
    later = :second |> NaiveDateTime.utc_now() |> NaiveDateTime.add(60)
    archived = [updated_at: later, archived_at: DateTime.utc_now(:second)]
    assert {count, _} = Repo.update_all(others, set: archived)
    assert count > @finished

    assert shown(conn) == {texts, rows, queries}
  end
end
