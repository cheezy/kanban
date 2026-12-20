defmodule Kanban.Agents.WallLoadTest do
  @moduledoc """
  The wall reads no more than `/agents` does (W3299): its tiles come from the
  roster and the claims `Kanban.Agents.LiveRoster.fetch/2` already reads, so
  the number of queries does not grow with the number of held tasks, and the
  wall's own step adds none.

  Not async: it attaches a global telemetry handler to the Repo query event.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.LiveRoster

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
end
