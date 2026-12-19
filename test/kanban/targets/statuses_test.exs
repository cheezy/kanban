defmodule Kanban.Targets.StatusesTest do
  @moduledoc """
  `Kanban.Targets.Statuses.for_ids/3` gives the statuses
  `Kanban.Targets.list_targets_with_status/2` does, in a number of queries
  that does not grow with the targets.
  """
  # Not async: the query counter is a global telemetry handler.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Targets
  alias Kanban.Targets.Statuses

  setup do
    user = user_fixture()
    board = board_fixture(user)

    %{
      user: user,
      scope: Scope.for_user(user),
      ready: column_fixture(board, %{name: "Ready"}),
      done: column_fixture(board, %{name: "Done"}),
      now: DateTime.utc_now()
    }
  end

  defp target_with_goal(ctx, days, column, status) do
    target =
      delivery_target_fixture(ctx.user, %{target_date: Date.add(Date.utc_today(), days)})

    goal = task_fixture(column, %{type: :goal})

    task_fixture(column, %{parent_id: goal.id})
    |> Ecto.Changeset.change(status: status)
    |> Repo.update!()

    goal |> Ecto.Changeset.change(target_id: target.id, status: status) |> Repo.update!()
    target
  end

  defp count_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "w3287-statuses-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config -> :counters.add(ref, 1, 1) end,
      nil
    )

    try do
      {fun.(), :counters.get(ref, 1)}
    after
      :telemetry.detach(handler_id)
    end
  end

  test "agrees with list_targets_with_status/2 for every status it can give", ctx do
    complete = target_with_goal(ctx, 10, ctx.done, :completed)
    missed = target_with_goal(ctx, -5, ctx.ready, :open)
    far = target_with_goal(ctx, 300, ctx.ready, :open)

    listed =
      ctx.scope
      |> Targets.list_targets_with_status(ctx.now)
      |> Map.new(&{&1.target.id, &1.status})

    ids = [complete.id, missed.id, far.id]
    assert Statuses.for_ids(ctx.scope, ids ++ ids, ctx.now) == listed

    assert %{listed | far.id => :any} == %{
             complete.id => :complete,
             missed.id => :missed,
             far.id => :any
           }
  end

  test "leaves out archived, missing and unseen targets", ctx do
    archived = target_with_goal(ctx, 10, ctx.ready, :open)

    archived
    |> Ecto.Changeset.change(archived_at: DateTime.utc_now())
    |> Repo.update!()

    seen = target_with_goal(ctx, 10, ctx.ready, :open)
    stranger = Scope.for_user(user_fixture())

    assert ctx.scope |> Statuses.for_ids([archived.id, seen.id, 0], ctx.now) |> Map.keys() ==
             [seen.id]

    assert Statuses.for_ids(stranger, [seen.id], ctx.now) == %{}
  end

  test "reads nothing for no ids or no user", ctx do
    seen = target_with_goal(ctx, 10, ctx.ready, :open)

    for {scope, ids} <- [
          {ctx.scope, []},
          {nil, [seen.id]},
          {%Scope{user: nil}, [seen.id]}
        ] do
      assert count_queries(fn -> Statuses.for_ids(scope, ids, ctx.now) end) == {%{}, 0}
    end
  end

  test "the query count does not grow with the targets", ctx do
    [first | _] = ids = for _ <- 1..3, do: target_with_goal(ctx, 30, ctx.ready, :open).id

    {one, one_count} = count_queries(fn -> Statuses.for_ids(ctx.scope, [first], ctx.now) end)
    {three, three_count} = count_queries(fn -> Statuses.for_ids(ctx.scope, ids, ctx.now) end)

    assert {map_size(one), map_size(three)} == {1, 3}
    assert three_count == one_count
  end
end
