defmodule Kanban.Targets.DependenciesTest do
  @moduledoc """
  Tests for `Kanban.Targets.Dependencies` through the `Kanban.Targets` API:
  who may add and remove an edge, every refusal, the 20-predecessor cap, the
  single-query closures and the telemetry. The concurrent-add case is in
  `Kanban.Targets.DependenciesRaceTest` below, because it needs committed rows.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias Kanban.Boards.BoardUser
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.TargetDependency
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    other_user = user_fixture()

    %{
      user: user,
      scope: Scope.for_user(user),
      other_user: other_user,
      other_scope: Scope.for_user(other_user)
    }
  end

  defp target(%{user: user}), do: delivery_target_fixture(user)

  defp edges do
    TargetDependency
    |> select([d], {d.dependent_id, d.predecessor_id})
    |> Repo.all()
    |> Enum.sort()
  end

  defp archive!(target) do
    target
    |> DeliveryTarget.archive_changeset(%{archived_at: DateTime.utc_now()})
    |> Repo.update!()
  end

  # A target owned by `other_user` with one goal on a board `user` can read,
  # so `user` may view it but not edit it. Returns the target and the board.
  defp shared_target(%{other_user: owner, other_scope: owner_scope, user: viewer}) do
    target = delivery_target_fixture(owner)
    board = board_fixture(owner)
    goal = task_fixture(column_fixture(board), %{type: :goal})
    assert {:ok, _} = Targets.assign_goal(owner_scope, goal, target)
    assert {:ok, _} = Boards.add_user_to_board(board, viewer, :read_only, owner)
    {target, board}
  end

  # Counts the Repo queries this process runs while `fun` executes.
  defp count_queries(fun) do
    test_pid = self()
    ref = :counters.new(1, [])
    handler_id = "target-dependencies-test-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config ->
        if self() == test_pid, do: :counters.add(ref, 1, 1)
      end,
      nil
    )

    try do
      result = fun.()
      {result, :counters.get(ref, 1)}
    after
      :telemetry.detach(handler_id)
    end
  end

  describe "add_dependency/3" do
    test "add_dependency stores an edge for the owner", %{scope: scope} = ctx do
      [a, b] = [target(ctx), target(ctx)]

      assert {:ok, %TargetDependency{dependent_id: dependent_id, predecessor_id: predecessor_id}} =
               Targets.add_dependency(scope, a, b.id)

      assert {dependent_id, predecessor_id} == {a.id, b.id}
      assert edges() == [{a.id, b.id}]
    end

    test "accepts a predecessor id given as a string", %{scope: scope} = ctx do
      [a, b] = [target(ctx), target(ctx)]

      assert {:ok, _} = Targets.add_dependency(scope, a, Integer.to_string(b.id))
      assert {:error, :not_found} = Targets.add_dependency(scope, a, "not-an-id")
    end

    test "add_dependency refuses a non-owner",
         %{other_scope: other_scope, other_user: other_user} = ctx do
      a = target(ctx)
      # The non-owner can view this predecessor, so only the owner check refuses.
      b = delivery_target_fixture(other_user)

      assert {:error, :not_found} = Targets.add_dependency(other_scope, a, b.id)
      assert {:error, :not_found} = Targets.add_dependency(nil, a, b.id)
      assert edges() == []
    end

    test "add_dependency refuses a predecessor the owner cannot view",
         %{scope: scope, other_user: other_user} = ctx do
      a = target(ctx)
      hidden = delivery_target_fixture(other_user)

      assert {:error, :not_found} = Targets.add_dependency(scope, a, hidden.id)
      assert {:error, :not_found} = Targets.add_dependency(scope, a, 999_999_999)
      assert edges() == []
    end

    test "accepts a predecessor the owner can view but does not own", %{scope: scope} = ctx do
      a = target(ctx)
      {shared, _board} = shared_target(ctx)

      assert {:ok, _} = Targets.add_dependency(scope, a, shared.id)
      assert edges() == [{a.id, shared.id}]
    end

    test "add_dependency refuses a self dependency", %{scope: scope} = ctx do
      a = target(ctx)

      assert {:error, :self_dependency} = Targets.add_dependency(scope, a, a.id)
      assert edges() == []
    end

    test "add_dependency refuses a direct two-target cycle", %{scope: scope} = ctx do
      [a, b] = [target(ctx), target(ctx)]
      assert {:ok, _} = Targets.add_dependency(scope, a, b.id)

      assert {:error, :cycle} = Targets.add_dependency(scope, b, a.id)
      assert edges() == [{a.id, b.id}]
    end

    test "add_dependency refuses a three-target cycle through a chain", %{scope: scope} = ctx do
      [a, b, c] = [target(ctx), target(ctx), target(ctx)]
      assert {:ok, _} = Targets.add_dependency(scope, a, b.id)
      assert {:ok, _} = Targets.add_dependency(scope, b, c.id)
      before = edges()

      assert {:error, :cycle} = Targets.add_dependency(scope, c, a.id)
      assert edges() == before
    end

    test "a diamond is not a cycle", %{scope: scope} = ctx do
      [a, b, c, d] = for _ <- 1..4, do: target(ctx)

      for {dependent, predecessor} <- [{a, b}, {a, c}, {b, d}, {c, d}] do
        assert {:ok, _} = Targets.add_dependency(scope, dependent, predecessor.id)
      end

      assert length(edges()) == 4
    end

    test "add_dependency refuses a duplicate edge", %{scope: scope} = ctx do
      [a, b] = [target(ctx), target(ctx)]
      assert {:ok, _} = Targets.add_dependency(scope, a, b.id)

      assert {:error, :already_depends} = Targets.add_dependency(scope, a, b.id)
      assert edges() == [{a.id, b.id}]
    end

    test "add_dependency refuses archived targets", %{scope: scope} = ctx do
      [a, b, c] = [target(ctx), target(ctx), target(ctx)]
      archived_dependent = archive!(a)
      archived_predecessor = archive!(c)

      assert {:error, :archived} = Targets.add_dependency(scope, archived_dependent, b.id)
      assert {:error, :archived} = Targets.add_dependency(scope, b, archived_predecessor.id)
      assert edges() == []
    end

    test "refuses a predecessor archived after the caller loaded it", %{scope: scope} = ctx do
      [a, b] = [target(ctx), target(ctx)]
      # The picker loaded `b` while it was active; it is archived before the add.
      _archived = archive!(b)

      assert {:error, :archived} = Targets.add_dependency(scope, a, b.id)
      assert edges() == []
    end

    test "add_dependency refuses the 21st predecessor and accepts the 20th",
         %{scope: scope} = ctx do
      a = target(ctx)
      for _ <- 1..19, do: target_dependency_fixture(a, target(ctx))

      assert {:ok, _} = Targets.add_dependency(scope, a, target(ctx).id)
      assert length(edges()) == 20

      assert {:error, :too_many_dependencies} =
               Targets.add_dependency(scope, a, target(ctx).id)

      assert length(edges()) == 20
    end
  end

  describe "remove_dependency/3" do
    test "remove_dependency deletes the edge and refuses a non-owner",
         %{scope: scope, other_scope: other_scope} = ctx do
      [a, b] = [target(ctx), target(ctx)]
      target_dependency_fixture(a, b)

      assert {:error, :not_found} = Targets.remove_dependency(other_scope, a, b.id)
      assert edges() == [{a.id, b.id}]

      assert {:ok, %TargetDependency{dependent_id: dependent_id, predecessor_id: predecessor_id}} =
               Targets.remove_dependency(scope, a, b.id)

      assert {dependent_id, predecessor_id} == {a.id, b.id}
      assert edges() == []
    end

    test "returns :not_found for a missing edge", %{scope: scope} = ctx do
      [a, b] = [target(ctx), target(ctx)]

      assert {:error, :not_found} = Targets.remove_dependency(scope, a, b.id)
      assert {:error, :not_found} = Targets.remove_dependency(scope, a, "nope")
    end

    test "removes an edge from an archived dependent", %{scope: scope} = ctx do
      [a, b] = [target(ctx), target(ctx)]
      target_dependency_fixture(a, b)

      assert {:ok, _} = Targets.remove_dependency(scope, archive!(a), b.id)
      assert edges() == []
    end
  end

  describe "list_predecessors/2 and list_dependents/2" do
    test "list_predecessors returns nothing for a target with no edges",
         %{scope: scope} = ctx do
      a = target(ctx)

      assert Targets.list_predecessors(scope, a) == []
      assert Targets.list_dependents(scope, a) == []
    end

    test "list the direct neighbours on each side", %{scope: scope} = ctx do
      [a, b, c] = [target(ctx), target(ctx), target(ctx)]
      target_dependency_fixture(a, b)
      target_dependency_fixture(b, c)

      assert [%DeliveryTarget{id: predecessor_id}] = Targets.list_predecessors(scope, b)
      assert [%DeliveryTarget{id: dependent_id}] = Targets.list_dependents(scope, b)
      assert {predecessor_id, dependent_id} == {c.id, a.id}
    end

    test "return nothing to a scope that cannot view the target",
         %{other_scope: other_scope, other_user: other_user} = ctx do
      # `other_user` owns the neighbours, so only the check on the listed
      # target itself hides them.
      [a, d] = [target(ctx), target(ctx)]
      [b, c] = [delivery_target_fixture(other_user), delivery_target_fixture(other_user)]
      target_dependency_fixture(a, b)
      target_dependency_fixture(c, d)

      assert Targets.list_predecessors(other_scope, a) == []
      assert Targets.list_dependents(other_scope, d) == []
    end

    test "an edge survives losing access to the predecessor, but is no longer listed",
         %{scope: scope, user: user} = ctx do
      a = target(ctx)
      {shared, board} = shared_target(ctx)
      assert {:ok, _} = Targets.add_dependency(scope, a, shared.id)
      assert [%DeliveryTarget{}] = Targets.list_predecessors(scope, a)

      BoardUser
      |> where([bu], bu.board_id == ^board.id and bu.user_id == ^user.id)
      |> Repo.delete_all()

      assert edges() == [{a.id, shared.id}]
      assert Targets.predecessor_closure([a.id]) == [shared.id]
      assert Targets.list_predecessors(scope, a) == []
    end
  end

  describe "list_available_predecessors/2" do
    test "lists viewable active targets, minus itself, archived ones and existing predecessors",
         %{scope: scope} = ctx do
      [a, existing, free, archived] = [target(ctx), target(ctx), target(ctx), target(ctx)]
      archive!(archived)
      target_dependency_fixture(a, existing)
      {shared, _board} = shared_target(ctx)

      ids = scope |> Targets.list_available_predecessors(a) |> Enum.map(& &1.id) |> Enum.sort()

      assert ids == Enum.sort([free.id, shared.id])
    end

    test "keeps a target that would close a cycle, which the add refuses",
         %{scope: scope} = ctx do
      [a, b] = [target(ctx), target(ctx)]
      target_dependency_fixture(b, a)

      assert [%DeliveryTarget{id: id}] = Targets.list_available_predecessors(scope, a)
      assert id == b.id
      assert {:error, :cycle} = Targets.add_dependency(scope, a, b.id)
    end

    test "returns nothing to a scope that does not own the target",
         %{other_scope: other_scope} = ctx do
      a = target(ctx)
      _other = delivery_target_fixture(ctx.other_user)

      assert Targets.list_available_predecessors(other_scope, a) == []
      assert Targets.list_available_predecessors(nil, a) == []
    end
  end

  describe "dependency_overview/3" do
    @now ~U[2026-12-10 12:00:00Z]

    # A target owned by `user` with one goal holding one open task on `column`,
    # so its summary has remaining work and a stored forecast sets its estimate.
    defp target_with_work(%{user: user, scope: scope}, column, attrs) do
      goal = task_fixture(column, %{type: :goal})
      task_fixture(column, %{parent_id: goal.id})
      target = delivery_target_fixture(user, attrs)
      assert {:ok, _} = Targets.assign_goal(scope, goal, target)
      target
    end

    setup %{user: user} do
      %{column: user |> board_fixture() |> column_fixture()}
    end

    test "is empty for a target with no edges", %{scope: scope} = ctx do
      a = target(ctx)

      assert Targets.dependency_overview(scope, a, @now) == %{
               predecessors: [],
               dependents: [],
               hidden_predecessors: 0,
               hidden_dependents: 0,
               late_predecessors: []
             }
    end

    test "summarizes the visible neighbours on each side with status and estimate",
         %{scope: scope, column: column} = ctx do
      a = target_with_work(ctx, column, %{target_date: ~D[2027-01-31]})
      b = target_with_work(ctx, column, %{target_date: ~D[2027-06-30]})
      c = target(ctx)
      target_dependency_fixture(a, b)
      target_dependency_fixture(c, a)
      Kanban.ForecastsFixtures.target_forecast_fixture(b, ~D[2027-03-01])

      overview = Targets.dependency_overview(scope, a, @now)

      assert [%{target: %{id: b_id}, status: status, estimated_completion_date: estimate}] =
               overview.predecessors

      assert {b_id, estimate} == {b.id, ~D[2027-03-01]}
      assert status in [:on_track, :at_risk, :missed, :complete]
      assert [%{target: %{id: c_id}}] = overview.dependents
      assert c_id == c.id
    end

    test "lists a predecessor estimated after the target date as late",
         %{scope: scope, column: column} = ctx do
      a = target_with_work(ctx, column, %{target_date: ~D[2027-01-31]})
      late = target_with_work(ctx, column, %{target_date: ~D[2027-06-30]})
      on_time = target_with_work(ctx, column, %{target_date: ~D[2027-06-30]})
      target_dependency_fixture(a, late)
      target_dependency_fixture(a, on_time)
      Kanban.ForecastsFixtures.target_forecast_fixture(late, ~D[2027-03-01])
      Kanban.ForecastsFixtures.target_forecast_fixture(on_time, ~D[2027-01-31])

      assert [%{target: %{id: late_id}}] =
               Targets.dependency_overview(scope, a, @now).late_predecessors

      assert late_id == late.id
    end

    test "never lists an archived predecessor as late", %{scope: scope, column: column} = ctx do
      a = target_with_work(ctx, column, %{target_date: ~D[2027-01-31]})
      late = target_with_work(ctx, column, %{target_date: ~D[2027-06-30]})
      target_dependency_fixture(a, late)
      Kanban.ForecastsFixtures.target_forecast_fixture(late, ~D[2027-03-01])
      archive!(late)

      overview = Targets.dependency_overview(scope, a, @now)

      assert [_archived] = overview.predecessors
      assert overview.late_predecessors == []
    end

    # `a`, due before its predecessor `late` is estimated to finish.
    defp due_before_predecessor(ctx, column) do
      a = target_with_work(ctx, column, %{target_date: ~D[2027-01-31]})
      late = target_with_work(ctx, column, %{target_date: ~D[2027-06-30]})
      target_dependency_fixture(a, late)
      Kanban.ForecastsFixtures.target_forecast_fixture(late, ~D[2027-03-01])
      a
    end

    test "a complete target has no late predecessors, and has them again once reopened",
         %{scope: scope, column: column} = ctx do
      a = due_before_predecessor(ctx, column)
      goal = Repo.get_by!(Task, target_id: a.id)
      status = goal.status

      goal
      |> Ecto.Changeset.change(status: :completed, completed_at: DateTime.utc_now(:second))
      |> Repo.update!()

      overview = Targets.dependency_overview(scope, a, @now)
      assert [_late] = overview.predecessors
      assert overview.late_predecessors == []

      Task
      |> Repo.get!(goal.id)
      |> Ecto.Changeset.change(status: status, completed_at: nil)
      |> Repo.update!()

      assert [_late] = Targets.dependency_overview(scope, a, @now).late_predecessors
    end

    test "an archived target has no late predecessors", %{scope: scope, column: column} = ctx do
      a = due_before_predecessor(ctx, column)
      assert [_late] = Targets.dependency_overview(scope, a, @now).late_predecessors

      overview = Targets.dependency_overview(scope, archive!(a), @now)

      assert [_late] = overview.predecessors
      assert overview.late_predecessors == []
    end

    test "counts the neighbours the scope cannot view without naming them",
         %{scope: scope, other_user: other_user} = ctx do
      a = target(ctx)

      [hidden_predecessor, hidden_dependent] = [
        delivery_target_fixture(other_user),
        delivery_target_fixture(other_user)
      ]

      visible = target(ctx)
      target_dependency_fixture(a, hidden_predecessor)
      target_dependency_fixture(a, visible)
      target_dependency_fixture(hidden_dependent, a)

      overview = Targets.dependency_overview(scope, a, @now)

      assert Enum.map(overview.predecessors, & &1.target.id) == [visible.id]
      assert overview.dependents == []
      assert {overview.hidden_predecessors, overview.hidden_dependents} == {1, 1}
    end

    test "is empty for a scope that cannot view the target",
         %{other_scope: other_scope} = ctx do
      [a, b] = [target(ctx), target(ctx)]
      target_dependency_fixture(a, b)

      overview = Targets.dependency_overview(other_scope, a, @now)

      assert {overview.predecessors, overview.hidden_predecessors} == {[], 0}
    end
  end

  describe "max_predecessors/0" do
    test "is the 20-predecessor cap" do
      assert Targets.max_predecessors() == 20
    end
  end

  describe "predecessor_closure/1 and dependent_closure/1" do
    test "predecessor_closure returns every ancestor of a diamond once in one query", ctx do
      [a, b, c, d] = for _ <- 1..4, do: target(ctx)
      for {x, y} <- [{a, b}, {a, c}, {b, d}, {c, d}], do: target_dependency_fixture(x, y)

      assert {ids, 1} = count_queries(fn -> Targets.predecessor_closure([a.id]) end)
      assert ids == Enum.sort([b.id, c.id, d.id])
    end

    test "dependent_closure returns every descendant in one query", ctx do
      chain = for _ <- 1..30, do: target(ctx)

      chain
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.each(fn [dependent, predecessor] ->
        target_dependency_fixture(dependent, predecessor)
      end)

      [head | _] = chain
      tail = List.last(chain)
      others = chain |> Enum.drop(-1) |> Enum.map(& &1.id) |> Enum.sort()

      assert {^others, 1} = count_queries(fn -> Targets.dependent_closure([tail.id]) end)

      assert {ancestors, 1} = count_queries(fn -> Targets.predecessor_closure([head.id]) end)
      assert length(ancestors) == 29
    end

    test "predecessor_edges returns every edge of a diamond once, with archive flags, in one query",
         ctx do
      [a, b, c, d] = for _ <- 1..4, do: target(ctx)
      for {x, y} <- [{a, b}, {a, c}, {b, d}, {c, d}], do: target_dependency_fixture(x, y)
      archive!(c)

      assert {edges, 1} = count_queries(fn -> Targets.predecessor_edges([a.id]) end)

      assert Enum.sort(edges) ==
               Enum.sort([
                 {a.id, b.id, false},
                 {a.id, c.id, true},
                 {b.id, d.id, false},
                 {c.id, d.id, false}
               ])

      assert edges |> Enum.flat_map(fn {_, p, _} -> [p] end) |> Enum.uniq() |> Enum.sort() ==
               Targets.predecessor_closure([a.id])
    end

    test "predecessor_edges ends on a stored cycle and runs no query for no seeds", ctx do
      [a, b] = [target(ctx), target(ctx)]
      target_dependency_fixture(a, b)
      target_dependency_fixture(b, a)

      assert [a.id] |> Targets.predecessor_edges() |> Enum.sort() ==
               Enum.sort([{a.id, b.id, false}, {b.id, a.id, false}])

      assert {[], 0} = count_queries(fn -> Targets.predecessor_edges([]) end)
    end

    test "an empty seed list runs no query" do
      assert {[], 0} = count_queries(fn -> Targets.predecessor_closure([]) end)
      assert {[], 0} = count_queries(fn -> Targets.dependent_closure([]) end)
    end

    test "a seed is included only when another seed reaches it", ctx do
      [a, b, c] = [target(ctx), target(ctx), target(ctx)]
      target_dependency_fixture(a, b)
      target_dependency_fixture(b, c)

      assert Targets.predecessor_closure([a.id, b.id]) == Enum.sort([b.id, c.id])
      assert Targets.dependent_closure([c.id]) == Enum.sort([a.id, b.id])
    end
  end

  describe "deleting a target" do
    test "deleting a target removes its edges in both directions", ctx do
      [x, t, y] = [target(ctx), target(ctx), target(ctx)]
      target_dependency_fixture(x, t)
      target_dependency_fixture(t, y)
      target_dependency_fixture(x, y)

      Repo.delete!(t)

      assert edges() == [{x.id, y.id}]
    end
  end

  describe "telemetry" do
    @added [:kanban, :target, :dependency_added]
    @removed [:kanban, :target, :dependency_removed]

    test "dependency_added and dependency_removed emit through the catalog with ids only",
         %{scope: scope, user: user} = ctx do
      attach_telemetry([@added, @removed])
      [a, b] = [target(ctx), target(ctx)]

      assert {:ok, _} = Targets.add_dependency(scope, a, b.id)
      assert_received {:telemetry_event, @added, %{count: 1}, added}
      assert added == %{target_id: a.id, predecessor_id: b.id, actor_user_id: user.id}

      assert {:ok, _} = Targets.remove_dependency(scope, a, b.id)
      assert_received {:telemetry_event, @removed, %{count: 1}, removed}
      assert removed == %{target_id: a.id, predecessor_id: b.id, actor_user_id: user.id}

      names = Enum.map(Kanban.Telemetry.Catalog.events(), & &1.name)
      assert @added in names
      assert @removed in names
    end

    test "a refused add and a missing edge emit nothing", %{scope: scope} = ctx do
      attach_telemetry([@added, @removed])
      [a, b] = [target(ctx), target(ctx)]
      target_dependency_fixture(a, b)

      assert {:error, :cycle} = Targets.add_dependency(scope, b, a.id)
      assert {:error, :not_found} = Targets.remove_dependency(scope, b, a.id)

      refute_received {:telemetry_event, @added, _, _}
      refute_received {:telemetry_event, @removed, _, _}
    end
  end
end

defmodule Kanban.Targets.DependenciesRaceTest do
  @moduledoc """
  Shows that two concurrent dependency adds that would together close a cycle
  leave exactly one edge, using real, separate Postgres sessions. A second
  session takes the dependency lock and adds B -> C on a pair disjoint from
  the one being added; meanwhile `add_dependency/3` for C -> A (with A -> B
  already committed) waits on the lock, then sees B -> C and is refused.

  The test sandbox never commits, so a second session cannot see sandboxed
  rows. This module therefore checks out unsandboxed connections and commits
  its fixtures for real, which is why it is not async; `on_exit` deletes them
  by this test's unique names.
  """
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.Dependencies
  alias Kanban.Targets.TargetDependency

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    uniq = System.unique_integer([:positive])
    # Registered before the first insert, so a setup that fails part-way
    # still deletes whatever it committed.
    on_exit(fn -> delete_committed(uniq) end)
    user = Repo.insert!(%User{email: "target-dep-race-#{uniq}@example.com"})

    [a, b, c] =
      for suffix <- ["a", "b", "c"] do
        Repo.insert!(%DeliveryTarget{
          name: "Target dep race #{uniq} #{suffix}",
          target_date: ~D[2027-01-01],
          owner_id: user.id
        })
      end

    Repo.insert!(%TargetDependency{dependent_id: a.id, predecessor_id: b.id})

    %{user: user, a: a, b: b, c: c}
  end

  test "two concurrent add_dependency calls that would together form a cycle leave exactly one edge",
       ctx do
    holder = hold_lock_and_add(ctx.b.id, ctx.c.id)

    adder =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        Repo.checkout(fn ->
          Repo.query!("SET lock_timeout = '5s'")
          result = Targets.add_dependency(Scope.for_user(ctx.user), ctx.c, ctx.a.id)
          Repo.query!("RESET lock_timeout")
          result
        end)
      end)

    await_lock_waiters(1)
    send(holder.pid, :proceed)
    assert Task.await(holder) == :inserted

    assert Task.await(adder) == {:error, :cycle}

    ids = [ctx.a.id, ctx.b.id, ctx.c.id]

    edges =
      TargetDependency
      |> where([d], d.dependent_id in ^ids)
      |> select([d], {d.dependent_id, d.predecessor_id})
      |> Repo.all()
      |> Enum.sort()

    assert edges == Enum.sort([{ctx.a.id, ctx.b.id}, {ctx.b.id, ctx.c.id}])
  end

  # A second session that takes the dependency advisory lock, holds it until
  # told to proceed, then inserts `dependent_id -> predecessor_id` and commits.
  defp hold_lock_and_add(dependent_id, predecessor_id) do
    test_pid = self()
    conn = second_session()

    holder =
      Task.async(fn ->
        {:ok, result} =
          Postgrex.transaction(conn, fn c ->
            Postgrex.query!(c, "SET LOCAL lock_timeout = '5s'", [])

            Postgrex.query!(c, "SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
              Dependencies.lock_key()
            ])

            send(test_pid, :holding)

            receive do
              :proceed ->
                Postgrex.query!(
                  c,
                  "INSERT INTO target_dependencies " <>
                    "(dependent_id, predecessor_id, inserted_at, updated_at) " <>
                    "VALUES ($1, $2, now(), now())",
                  [dependent_id, predecessor_id]
                )

                :inserted
            end
          end)

        result
      end)

    assert_receive :holding, 5_000
    holder
  end

  defp await_lock_waiters(expected, attempts \\ 500)

  defp await_lock_waiters(expected, 0),
    do: flunk("expected #{expected} sessions waiting on a lock, saw #{lock_waiters()}")

  defp await_lock_waiters(expected, attempts) do
    if lock_waiters() == expected do
      :ok
    else
      Process.sleep(10)
      await_lock_waiters(expected, attempts - 1)
    end
  end

  defp lock_waiters do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity " <>
          "WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    count
  end

  # A raw connection outside the sandbox, so its advisory lock really contends
  # with the add's. Linked to the test process, so it closes with the test.
  defp second_session do
    config = Keyword.drop(Repo.config(), [:pool, :pool_size, :ownership_timeout])
    {:ok, conn} = Postgrex.start_link(config)
    conn
  end

  # on_exit runs in its own process, which needs its own connection. Every
  # fixture is found by this test's unique names; edges cascade with targets.
  defp delete_committed(uniq) do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    from(dt in DeliveryTarget, where: like(dt.name, ^"Target dep race #{uniq} %"))
    |> Repo.delete_all()

    from(u in User, where: u.email == ^"target-dep-race-#{uniq}@example.com")
    |> Repo.delete_all()
  end
end
