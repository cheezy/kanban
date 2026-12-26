defmodule Kanban.Agents.WallLoadTest do
  @moduledoc """
  The wall reads no more than `/agents` does (W3299): its tiles come from the
  roster and the claims `Kanban.Agents.LiveRoster.fetch/2` already reads, so
  the number of queries does not grow with the number of held tasks, and the
  wall's own step adds none.

  Not async: it attaches a global telemetry handler to the Repo query event.
  """
  use Kanban.DataCase, async: false

  import Ecto.Query, only: [from: 2, where: 3]
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.ShownTasks
  alias Kanban.Tasks.Archiving
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = board_fixture(user)

    %{
      user: user,
      scope: Scope.for_user(user),
      doing: column_fixture(board, %{name: "Doing"}),
      review: column_fixture(board, %{name: "Review"})
    }
  end

  defp count_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "wall-qc-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config -> :counters.add(ref, 1, 1) end,
      nil
    )

    try do
      result = fun.()
      {result, :counters.get(ref, 1)}
    after
      :telemetry.detach(handler_id)
    end
  end

  defp hold(column, agent_name, user, count) do
    for _ <- 1..count do
      column |> task_fixture() |> claim_task_fixture(agent_name, user)
    end
  end

  # The wall's whole read: the shared fetch, the roster and the tiles.
  defp wall(scope) do
    sets = LiveRoster.fetch(scope)
    agents = LiveRoster.agents(sets, "Etc/UTC")
    now = DateTime.utc_now()

    {Agents.wall_tiles(agents, now, sets.claims), agents, sets, now}
  end

  test "one held task gives one tile with an eight-segment strip", ctx do
    [task] = hold(ctx.doing, "Runner", ctx.user, 1)

    assert {[tile], _agents, _sets, _now} = wall(ctx.scope)

    assert %{id: id, name: "Runner", column: :doing, identifier: identifier} = tile
    assert id == task.id
    assert identifier == task.identifier
    assert length(tile.steps) == 8
    assert hd(tile.steps) == %{name: "claim", status: :done}
  end

  test "the queries do not grow with the number of held tasks", ctx do
    hold(ctx.doing, "Runner", ctx.user, 1)
    {{one, _, _, _}, queries_for_one} = count_queries(fn -> wall(ctx.scope) end)

    hold(ctx.doing, "Runner", ctx.user, 3)
    hold(ctx.review, "Writer", ctx.user, 2)
    {{six, _, _, _}, queries_for_six} = count_queries(fn -> wall(ctx.scope) end)

    assert length(one) == 1
    assert length(six) == 6
    assert queries_for_six == queries_for_one
  end

  test "building the tiles issues no query", ctx do
    hold(ctx.doing, "Runner", ctx.user, 2)
    hold(ctx.review, "Writer", ctx.user, 2)

    {_tiles, agents, sets, now} = wall(ctx.scope)

    assert {tiles, 0} = count_queries(fn -> Agents.wall_tiles(agents, now, sets.claims) end)
    assert length(tiles) == 4
  end

  test "an agent holding a Doing and a Review task gets two tiles", ctx do
    hold(ctx.doing, "Runner", ctx.user, 1)
    hold(ctx.review, "Runner", ctx.user, 1)

    assert {[first, second], _, _, _} = wall(ctx.scope)

    assert {first.name, second.name} == {"Runner", "Runner"}
    assert Enum.sort([first.column, second.column]) == [:doing, :review]
    assert first.column == :doing
  end

  test "tiles exclude tasks on boards the viewer cannot access", ctx do
    hold(ctx.doing, "Runner", ctx.user, 1)

    other = user_fixture()
    other_board = board_fixture(other)
    other_column = column_fixture(other_board, %{name: "Doing"})
    hold(other_column, "Stranger", other, 2)

    assert {tiles, _, _, _} = wall(ctx.scope)
    assert Enum.map(tiles, & &1.name) == ["Runner"]

    assert {other_tiles, _, _, _} = wall(Scope.for_user(other))
    assert Enum.map(other_tiles, & &1.name) == ["Stranger", "Stranger"]
  end

  test "a viewer with no boards gets no tiles", _ctx do
    assert {[], _, _, _} = wall(Scope.for_user(user_fixture()))
  end

  test "a subagent's claim is a tile of its parent, with via naming the subagent", ctx do
    ctx.doing |> task_fixture() |> claim_task_fixture("Parent (runner)", ctx.user)
    ctx.doing |> task_fixture() |> claim_task_fixture("Parent", ctx.user)

    assert {tiles, _, _, _} = wall(ctx.scope)

    assert tiles |> Enum.map(&{&1.name, &1.via}) |> Enum.sort() ==
             [{"Parent", nil}, {"Parent", "runner"}]
  end

  # D527: what the page must always show is loaded however many other tasks were
  # updated later. `fill/2` makes the tasks that take up the limit: old ones no rule
  # asks for, updated a moment ago.
  describe "a full limit" do
    setup ctx do
      board = Kanban.Repo.get!(Kanban.Boards.Board, ctx.doing.board_id)
      %{board: board, done: column_fixture(board, %{name: "Done"})}
    end

    defp ago(amount, unit), do: DateTime.utc_now(:second) |> DateTime.add(-amount, unit)

    # A task made and last updated 60 days ago, never completed, with `changes` over that.
    defp old_task(column, changes) do
      old = naive_ago(60, :day)
      task = task_fixture(column)

      from(t in Task, where: t.id == ^task.id)
      |> Repo.update_all(
        set: Keyword.merge([completed_at: nil, inserted_at: old, updated_at: old], changes)
      )

      task.id
    end

    # Many of them at once: one a minute, 60 days ago.
    defp old_tasks(column, count) do
      rows =
        for n <- 1..count do
          at = naive_ago(60 * 24 * 60 + n, :minute)
          %{title: "Old #{n}", position: n, column_id: column.id, inserted_at: at, updated_at: at}
        end

      Repo.insert_all("tasks", rows)
    end

    defp fill(column, count) do
      for _ <- 1..count, do: old_task(column, updated_at: NaiveDateTime.utc_now(:second))
    end

    defp finished(ctx, at, changes \\ []) do
      times = [status: :completed, completed_at: at, updated_at: DateTime.to_naive(at)]
      old_task(ctx.done, Keyword.merge(times, changes))
    end

    defp by_agent(name, user), do: [completed_by_agent: name, completed_by_id: user.id]

    defp ids(scope, opts \\ []) do
      [scope: scope, max_tasks: 2] |> Keyword.merge(opts) |> Agents.fetch_tasks() |> ids_of()
    end

    defp sorted_ids(scope, opts \\ []), do: scope |> ids(opts) |> Enum.sort()

    defp ids_of(tasks), do: Enum.map(tasks, & &1.id)

    defp naive_ago(amount, unit), do: amount |> ago(unit) |> DateTime.to_naive()

    test "queries: a task finished today is loaded when the limit is filled by later updates",
         ctx do
      id = finished(ctx, ago(1, :minute))
      others = fill(ctx.done, 3)

      assert sorted_ids(ctx.scope) == Enum.sort([id | Enum.take(others, -2)])
    end

    test "queries: a held task is loaded when the limit is filled", ctx do
      claim = [claimed_by_agent: "Runner", assigned_to_id: ctx.user.id, claimed_at: ago(40, :day)]
      claimed = old_task(ctx.doing, claim)
      in_review = old_task(ctx.review, claim)
      # Held by its creator, as no agent claimed it.
      unclaimed = old_task(ctx.doing, created_by_agent: "Writer", created_by_id: ctx.user.id)

      not_held = [
        old_task(ctx.doing, []),
        old_task(ctx.doing, claim ++ [archived_at: ago(30, :day)])
      ]

      others = fill(ctx.done, 2)

      loaded = ids(ctx.scope)
      assert Enum.sort(loaded) == Enum.sort([claimed, in_review, unclaimed | others])
      refute Enum.any?(not_held, &(&1 in loaded))
    end

    test "queries: an idle agent's latest task is loaded when the limit is filled", ctx do
      _earlier = finished(ctx, ago(12, :day), by_agent("Idler", ctx.user))
      latest = finished(ctx, ago(10, :day), by_agent("Idler", ctx.user))
      created = [created_by_agent: "Planner", created_by_id: ctx.user.id]
      planned = old_task(ctx.done, created ++ [inserted_at: naive_ago(9, :day)])
      _dormant = finished(ctx, ago(15, :day), by_agent("Gone", ctx.user))
      others = fill(ctx.done, 2)

      assert sorted_ids(ctx.scope) == Enum.sort([latest, planned | others])

      agents = Agents.list_agents(scope: ctx.scope, max_tasks: 2)
      assert agents |> Enum.map(&{&1.name, &1.dormant}) == [{"Planner", false}, {"Idler", false}]
    end

    test "queries: an agent's latest task is the one the roster takes its last activity from",
         ctx do
      latest = ago(9, :day)

      for {field, n} <- Enum.with_index([:completed_at, :claimed_at, :reviewed_at]) do
        name = "Agent #{n}"
        id = finished(ctx, ago(13, :day), by_agent(name, ctx.user) ++ [{field, latest}])
        # Made after it, so the id alone would pick this one.
        _earlier = finished(ctx, ago(10, :day), by_agent(name, ctx.user))
        assert {field, id in ids(ctx.scope)} == {field, true}
      end

      for {field, n} <- Enum.with_index([:last_signal_at, :returned_to_doing_at], 3) do
        name = "Agent #{n}"
        at = %{latest | microsecond: {0, 6}}
        id = finished(ctx, ago(13, :day), by_agent(name, ctx.user) ++ [{field, at}])
        _earlier = finished(ctx, ago(10, :day), by_agent(name, ctx.user))
        assert {field, id in ids(ctx.scope)} == {field, true}
      end

      fill(ctx.done, 2)
      agents = Agents.list_agents(scope: ctx.scope, max_tasks: 2)
      expected = DateTime.to_naive(latest)

      assert length(agents) == 5
      assert Enum.all?(agents, &(NaiveDateTime.compare(&1.last_active_at, expected) == :eq))
    end

    test "queries: an agent's latest task is loaded for each person and each board", ctx do
      other_user = user_fixture()
      other_done = ctx.user |> board_fixture() |> column_fixture(%{name: "Done"})
      at = ago(10, :day)

      mine = finished(ctx, at, by_agent("Same", ctx.user))
      theirs = finished(ctx, ago(11, :day), by_agent("Same", other_user))
      elsewhere = finished(%{done: other_done}, ago(12, :day), by_agent("Same", ctx.user))
      others = fill(ctx.done, 2)

      assert sorted_ids(ctx.scope) == Enum.sort([mine, theirs, elsewhere | others])
    end

    test "an agent that finished a same-named agent's task today stays when the limit is filled",
         ctx do
      planner = user_fixture()
      _own = finished(ctx, ago(9, :day), by_agent("Same", ctx.user))
      planned = [created_by_agent: "Same", created_by_id: planner.id]
      finished(ctx, ago(1, :hour), by_agent("Same", ctx.user) ++ planned)
      fill(ctx.done, 2)

      agents = Agents.list_agents(scope: ctx.scope, max_tasks: 2)

      assert agents |> Enum.map(& &1.owner_key) |> Enum.sort() ==
               Enum.sort(for u <- [ctx.user, planner], do: Integer.to_string(u.id))
    end

    test "an agent stays when only its older completed work is outside the limit", ctx do
      finished(ctx, ago(15, :day), by_agent("Planner", ctx.user))
      created = [created_by_agent: "Planner", created_by_id: ctx.user.id]
      old_task(ctx.done, created ++ [inserted_at: naive_ago(2, :hour)])
      fill(ctx.done, 2)

      assert [%{name: "Planner", dormant: false}] =
               Agents.list_agents(scope: ctx.scope, max_tasks: 2)
    end

    test "queries: exactly the limit loads each row once", ctx do
      rows = [finished(ctx, ago(1, :minute)), finished(ctx, ago(20, :day)) | fill(ctx.done, 1)]

      assert sorted_ids(ctx.scope, max_tasks: 3) == Enum.sort(rows)
    end

    test "queries: a row found by both rules appears once", ctx do
      now = ago(1, :minute)
      naive = DateTime.to_naive(now)
      names = by_agent("Runner", ctx.user)

      # Finished, created, claimed and approved today, held, its agent's latest task on
      # both sides, and among the last updated.
      every_rule =
        names ++
          [created_by_agent: "Runner", created_by_id: ctx.user.id, claimed_by_agent: "Runner"] ++
          [completed_at: now, claimed_at: now, reviewed_at: now, review_status: :approved] ++
          [inserted_at: naive, updated_at: naive]

      id = old_task(ctx.review, every_rule)

      assert ids(ctx.scope) == [id]
    end

    test "queries: a bulk archive does not push out today's work", ctx do
      today = finished(ctx, ago(1, :minute))
      for _ <- 1..4, do: finished(ctx, ago(40, :day))

      assert {:ok, 4} = Archiving.bulk_archive_completed_tasks_older_than(ctx.board.id)

      loaded = Agents.fetch_tasks(scope: ctx.scope, max_tasks: 2)
      assert today in ids_of(loaded)
      # The archived tasks still fill the history, and no more of them than its limit.
      assert Enum.count(loaded, & &1.archived_at) == 2
    end

    test "queries: no finished tasks gives an empty list", ctx do
      assert ids(ctx.scope) == []

      others = fill(ctx.done, 2)
      assert sorted_ids(ctx.scope) == Enum.sort(others)

      tasks = Agents.fetch_tasks(scope: ctx.scope, max_tasks: 2)
      assert Agents.finished_today(tasks, "Etc/UTC") == []
    end

    test "queries: what was created, claimed or approved today is loaded", ctx do
      recent = ago(25, :hour)

      today = [
        old_task(ctx.done, inserted_at: DateTime.to_naive(recent)),
        old_task(ctx.done, claimed_at: recent),
        old_task(ctx.done, reviewed_at: recent, review_status: :approved)
      ]

      _sent_back = old_task(ctx.done, reviewed_at: recent, review_status: :changes_requested)
      _earlier = old_task(ctx.done, claimed_at: ago(27, :hour))
      others = fill(ctx.done, 2)

      assert sorted_ids(ctx.scope) == Enum.sort(today ++ others)
    end

    test "queries: the last 7 days of finished tasks are loaded in every time zone", ctx do
      in_window = finished(ctx, 8 |> ago(:day) |> DateTime.add(1, :minute))
      _before = finished(ctx, 8 |> ago(:day) |> DateTime.add(-1, :minute))
      others = fill(ctx.done, 2)

      assert sorted_ids(ctx.scope) == Enum.sort([in_window | others])
    end

    test "queries: each rule keeps its newest rows up to its own limit", ctx do
      claim = [claimed_by_agent: "Runner", assigned_to_id: ctx.user.id]
      writer = [created_by_agent: "Writer"]

      [_, finished] = for n <- [2, 1], do: finished(ctx, ago(n, :minute))
      _held = old_task(ctx.doing, claim ++ [updated_at: naive_ago(9, :minute)])
      held = old_task(ctx.doing, claim ++ [updated_at: naive_ago(8, :minute)])
      # An unclaimed task never takes the place of a claimed one.
      _unclaimed = old_task(ctx.doing, writer ++ [updated_at: naive_ago(7, :minute)])
      [_, created] = for n <- [6, 5], do: old_task(ctx.done, inserted_at: naive_ago(n, :minute))

      [_, idle] =
        for {name, n} <- [{"A", 11}, {"B", 10}],
            do: finished(ctx, ago(n, :day), by_agent(name, ctx.user))

      [other] = fill(ctx.done, 1)

      loaded = ids(ctx.scope, max_tasks: 1, max_per_rule: 1)
      assert Enum.sort(loaded) == Enum.sort([finished, held, created, idle, other])
    end

    test "queries: tasks on a board the viewer cannot see are not loaded and use up no limit",
         ctx do
      stranger = user_fixture()
      foreign_board = board_fixture(stranger)
      foreign = %{done: column_fixture(foreign_board, %{name: "Done"})}
      foreign_doing = column_fixture(foreign_board, %{name: "Doing"})
      claim = [claimed_by_agent: "Runner", claimed_at: ago(1, :second)]

      mine = [
        finished(ctx, ago(2, :hour), by_agent("Runner", ctx.user)),
        old_task(ctx.doing, claimed_by_agent: "Runner", claimed_at: ago(3, :hour))
      ]

      hidden = [
        finished(foreign, ago(1, :second), by_agent("Runner", stranger)),
        old_task(foreign_doing, claim ++ [inserted_at: naive_ago(1, :second)])
        | fill(foreign.done, 2)
      ]

      opts = [max_tasks: 1, max_per_rule: 1]
      assert sorted_ids(ctx.scope, opts) == Enum.sort(mine)
      assert ids(ctx.scope, opts ++ [board_id: foreign_board.id]) == []
      assert sorted_ids(ctx.scope, opts ++ [board_id: ctx.board.id]) == Enum.sort(mine)
      refute ctx.scope |> ids() |> Enum.any?(&(&1 in hidden))
    end

    test "queries: the rows come last updated first, whichever rule found them", ctx do
      finished = finished(ctx, ago(3, :hour))
      held = old_task(ctx.doing, claimed_by_agent: "Runner")
      [older, newer] = fill(ctx.done, 2)

      assert ids(ctx.scope) == [newer, older, finished, held]
    end

    test "an agent whose held task is outside the limit is not idle", ctx do
      identity = [created_by_agent: "Runner", created_by_id: ctx.user.id]
      claim = [claimed_by_agent: "Runner", assigned_to_id: ctx.user.id]
      old_task(ctx.doing, identity ++ claim ++ [claimed_at: ago(2, :hour)])
      fill(ctx.done, 2)

      assert [%{name: "Runner", status: :working}] =
               Agents.list_agents(scope: ctx.scope, max_tasks: 2)
    end

    # The index and the rules hold the same expression in two places. Were they to
    # differ, every load would read the whole table with no other sign of it.
    #
    # The column holds hundreds of old tasks and the planner knows it, as on a real
    # board. On an empty table this index and the smaller one on `column_id` cost about
    # the same, and what other tests left behind decides between them. ANALYZE keeps its
    # lock on `tasks` until this test ends; it stops no read or write, and no other test
    # runs beside this module (`async: false`).
    test "the rules over the last touched time read their index", ctx do
      old_tasks(ctx.done, 500)
      Repo.query!("ANALYZE tasks")

      visible =
        from(t in Task, as: :task, join: c in assoc(t, :column), as: :column)
        |> where([t], t.column_id == ^ctx.done.id)

      Repo.query!("SET LOCAL enable_seqscan = off")
      plan = Repo.explain(:all, ShownTasks.ids(visible, []))

      # Today's counts, and each side of the latest tasks.
      assert length(Regex.scan(~r/Index Cond: .*GREATEST\(/, plan)) == 3
    end

    test "the load is one query however many tasks there are", ctx do
      load = fn -> count_queries(fn -> Agents.fetch_tasks(scope: ctx.scope, max_tasks: 2) end) end
      assert {[], 1} = load.()

      finished(ctx, ago(1, :minute), by_agent("Runner", ctx.user))
      hold(ctx.doing, "Runner", ctx.user, 3)
      fill(ctx.done, 4)

      assert {[_ | _], 1} = load.()
    end
  end
end
