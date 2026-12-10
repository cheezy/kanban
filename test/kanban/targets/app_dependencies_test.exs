defmodule Kanban.Targets.AppDependenciesTest do
  @moduledoc """
  Tests for `Kanban.Targets.AppDependencies` (W3165): the visible direct
  predecessors and hidden count of the app's target rows, and the risk's
  `waiting_on`.

  Not async: the query-count test attaches a global telemetry handler to the
  Repo query event, so concurrent tests' queries would pollute the count.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Targets.AppDependencies
  alias Kanban.Tasks

  setup do
    user = user_fixture()
    column = user |> board_fixture() |> column_fixture(%{name: "Doing"})
    %{scope: Scope.for_user(user), user: user, column: column, now: DateTime.utc_now()}
  end

  defp goal_on_target(column, target) do
    goal = task_fixture(column, %{type: :goal})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
    task_fixture(column, %{parent_id: goal.id})
    goal
  end

  # A target the scoped user cannot see, with a member goal on its owner's board.
  defp hidden_target(name) do
    stranger = user_fixture()
    column = stranger |> board_fixture() |> column_fixture(%{name: "Doing"})
    target = delivery_target_fixture(stranger, %{name: name})
    goal_on_target(column, target)
    target
  end

  describe "empty/0" do
    test "has no predecessor and a zero count" do
      assert AppDependencies.empty() == %{depends_on: [], hidden_dependency_count: 0}
    end
  end

  describe "for_targets/4" do
    test "returns an empty map for no ids, with no query", ctx do
      assert AppDependencies.for_targets(ctx.scope, [], ctx.now) == %{}
    end

    test "gives a target with no predecessor the empty entry", ctx do
      target = delivery_target_fixture(ctx.user)

      assert AppDependencies.for_targets(ctx.scope, [target.id], ctx.now) == %{
               target.id => AppDependencies.empty()
             }
    end

    test "lists visible predecessors in date, name, id order and only counts hidden ones",
         ctx do
      target = delivery_target_fixture(ctx.user)
      later = delivery_target_fixture(ctx.user, %{name: "A later", target_date: ~D[2030-06-01]})
      sooner = delivery_target_fixture(ctx.user, %{name: "Z sooner", target_date: ~D[2030-01-01]})
      goal_on_target(ctx.column, later)
      hidden = hidden_target("Secret")

      for predecessor <- [later, sooner, hidden],
          do: target_dependency_fixture(target, predecessor)

      entry =
        ctx.scope |> AppDependencies.for_targets([target.id], ctx.now) |> Map.fetch!(target.id)

      assert entry.hidden_dependency_count == 1
      assert Enum.map(entry.depends_on, & &1.target.id) == [sooner.id, later.id]

      for dependency <- entry.depends_on do
        assert dependency.status in [:on_track, :at_risk, :missed, :complete]
        assert Map.has_key?(dependency, :estimated_completion_date)
      end

      refute inspect(entry) =~ "Secret"
    end

    test "prefers a known summary over summarizing the predecessor again", ctx do
      target = delivery_target_fixture(ctx.user)
      predecessor = delivery_target_fixture(ctx.user)
      target_dependency_fixture(target, predecessor)

      known = %{
        predecessor.id => %{
          target: predecessor,
          status: :missed,
          estimated_completion_date: ~D[2031-01-01]
        }
      }

      assert %{depends_on: [dependency]} =
               ctx.scope
               |> AppDependencies.for_targets([target.id], ctx.now, known)
               |> Map.fetch!(target.id)

      assert %{status: :missed, estimated_completion_date: ~D[2031-01-01]} = dependency
      assert dependency.target.id == predecessor.id
    end

    test "a scope with no user sees no predecessor, only the count", ctx do
      target = delivery_target_fixture(ctx.user)
      predecessor = delivery_target_fixture(ctx.user)
      target_dependency_fixture(target, predecessor)

      assert %{depends_on: [], hidden_dependency_count: 1} =
               nil |> AppDependencies.for_targets([target.id], ctx.now) |> Map.fetch!(target.id)
    end

    test "the query count does not grow with the number of dependents", ctx do
      predecessor = delivery_target_fixture(ctx.user)
      goal_on_target(ctx.column, predecessor)

      dependents =
        for _ <- 1..3 do
          dependent = delivery_target_fixture(ctx.user)
          target_dependency_fixture(dependent, predecessor)
          dependent.id
        end

      one =
        count_queries(fn ->
          AppDependencies.for_targets(ctx.scope, Enum.take(dependents, 1), ctx.now)
        end)

      three = count_queries(fn -> AppDependencies.for_targets(ctx.scope, dependents, ctx.now) end)

      assert three == one
    end
  end

  describe "waiting_on/2" do
    setup do
      visible = %{id: 7, name: "Platform"}
      entry = %{depends_on: [%{target: visible, status: :on_track}], hidden_dependency_count: 1}
      %{entry: entry}
    end

    test "is nil when nothing waits", %{entry: entry} do
      assert AppDependencies.waiting_on(nil, entry) == nil
    end

    test "names a visible predecessor", %{entry: entry} do
      assert AppDependencies.waiting_on(%{target_id: 7, estimate: ~D[2030-01-01]}, entry) ==
               %{target_id: 7, name: "Platform", estimate: ~D[2030-01-01]}
    end

    test "waiting_on has null name for an invisible predecessor", %{entry: entry} do
      assert AppDependencies.waiting_on(%{target_id: 99, estimate: nil}, entry) ==
               %{target_id: nil, name: nil, estimate: nil}

      assert AppDependencies.waiting_on(
               %{target_id: 99, estimate: ~D[2030-01-01]},
               AppDependencies.empty()
             ) == %{target_id: nil, name: nil, estimate: ~D[2030-01-01]}
    end
  end

  describe "resolve_waiting_on/2 (W3164)" do
    defp waiting(target, predecessor_id, estimate) do
      %{target: target, waiting_on: %{target_id: predecessor_id, estimate: estimate}}
    end

    test "names a visible predecessor, keyed by the dependent", ctx do
      dependent = delivery_target_fixture(ctx.user)
      predecessor = delivery_target_fixture(ctx.user, %{name: "Platform"})

      assert AppDependencies.resolve_waiting_on(ctx.scope, [
               waiting(dependent, predecessor.id, ~D[2030-01-01])
             ]) == %{
               dependent.id => %{
                 target_id: predecessor.id,
                 name: "Platform",
                 estimate: ~D[2030-01-01]
               }
             }
    end

    test "never names a predecessor the viewer cannot see", ctx do
      dependent = delivery_target_fixture(ctx.user)
      hidden = hidden_target("Secret Project")

      assert AppDependencies.resolve_waiting_on(ctx.scope, [
               waiting(dependent, hidden.id, ~D[2030-01-01])
             ]) == %{dependent.id => %{target_id: nil, name: nil, estimate: ~D[2030-01-01]}}

      assert AppDependencies.resolve_waiting_on(nil, [
               waiting(dependent, hidden.id, ~D[2030-01-01])
             ]) == %{dependent.id => %{target_id: nil, name: nil, estimate: ~D[2030-01-01]}}
    end

    test "leaves out a summary with nothing waiting or no estimate, with no query", ctx do
      dependent = delivery_target_fixture(ctx.user)
      predecessor = delivery_target_fixture(ctx.user)

      summaries = [
        %{target: dependent, waiting_on: nil},
        waiting(dependent, predecessor.id, nil),
        %{target: dependent}
      ]

      assert count_queries(fn ->
               assert AppDependencies.resolve_waiting_on(ctx.scope, summaries) == %{}
             end) == 0
    end

    test "resolves a whole list in a fixed number of queries", ctx do
      predecessor = delivery_target_fixture(ctx.user, %{name: "Platform"})
      dependents = for _ <- 1..3, do: delivery_target_fixture(ctx.user)
      summaries = Enum.map(dependents, &waiting(&1, predecessor.id, ~D[2030-01-01]))

      assert count_queries(fn -> AppDependencies.resolve_waiting_on(ctx.scope, summaries) end) <=
               2
    end
  end

  defp count_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "w3165-app-deps-qc-#{System.unique_integer([:positive])}"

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
end
