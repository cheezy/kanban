defmodule Kanban.Targets.ProgressPredecessorsTest do
  @moduledoc """
  The lead-time fallback and `:waiting_on` after a target's predecessors
  (W3161), through `Kanban.Targets.list_targets_with_status/2`.

  Every fixture paces at an exact one-day lead from completions on Jul 1, so a
  target with `n` open children estimates `n` days on from its start, and the
  anchor `@now` is midnight UTC on Jul 26.
  """
  use Kanban.DataCase, async: true

  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ForecastsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks

  @now ~U[2026-07-26 00:00:00Z]
  @today ~D[2026-07-26]

  setup do
    user = user_fixture()
    doing = user |> board_fixture() |> column_fixture(%{name: "Doing"})

    %{user: user, scope: Scope.for_user(user), doing: doing}
  end

  describe "the lead-time fallback" do
    test "a target with no predecessors gets exactly the estimate it gets today", ctx do
      target = paced_target(ctx.user, ctx.doing, open: 3)

      assert %{estimated_completion_date: estimate, waiting_on: nil} = summary(ctx, target)
      assert estimate == Date.add(@today, 3)
    end

    test "a dependent without a stored row starts after its predecessor's estimate", ctx do
      dependent = paced_target(ctx.user, ctx.doing, open: 2)
      predecessor = paced_target(ctx.user, ctx.doing, open: 4)
      target_dependency_fixture(dependent, predecessor)

      assert summary(ctx, dependent).estimated_completion_date == Date.add(@today, 6)
    end

    test "the start follows the chain through a predecessor's own predecessor", ctx do
      dependent = paced_target(ctx.user, ctx.doing, open: 1)
      middle = paced_target(ctx.user, ctx.doing, open: 2)
      first = paced_target(ctx.user, ctx.doing, open: 3)
      target_dependency_fixture(dependent, middle)
      target_dependency_fixture(middle, first)

      assert %{estimated_completion_date: estimate, waiting_on: waiting_on} =
               summary(ctx, dependent)

      assert estimate == Date.add(@today, 6)
      assert waiting_on == %{target_id: middle.id, estimate: Date.add(@today, 5)}
    end

    test "a predecessor's fresh stored row is its estimate", ctx do
      dependent = paced_target(ctx.user, ctx.doing, open: 2)
      predecessor = paced_target(ctx.user, ctx.doing, open: 4)
      target_dependency_fixture(dependent, predecessor)
      target_forecast_fixture(predecessor, Date.add(@today, 10))

      assert summary(ctx, dependent).estimated_completion_date == Date.add(@today, 12)
    end

    test "a fresh stored forecast is preferred over the fallback", ctx do
      dependent = paced_target(ctx.user, ctx.doing, open: 2)
      predecessor = paced_target(ctx.user, ctx.doing, open: 4)
      target_dependency_fixture(dependent, predecessor)
      target_forecast_fixture(dependent, Date.add(@today, 3))

      assert %{estimated_completion_date: estimate, waiting_on: waiting_on} =
               summary(ctx, dependent)

      assert estimate == Date.add(@today, 3)
      assert waiting_on == %{target_id: predecessor.id, estimate: Date.add(@today, 4)}
    end

    test "a predecessor with no sample leaves the dependent on its own lead time and is still reported",
         ctx do
      dependent = paced_target(ctx.user, ctx.doing, open: 2)
      quiet = ctx.user |> board_fixture() |> column_fixture(%{name: "Doing"})
      predecessor = paced_target(ctx.user, quiet, open: 4, done: 0)
      target_dependency_fixture(dependent, predecessor)

      assert %{estimated_completion_date: estimate, waiting_on: waiting_on} =
               summary(ctx, dependent)

      assert estimate == Date.add(@today, 2)
      assert waiting_on == %{target_id: predecessor.id, estimate: nil}
    end
  end

  describe "waiting_on" do
    test "waiting_on is the latest incomplete predecessor", ctx do
      dependent = paced_target(ctx.user, ctx.doing, open: 1)
      sooner = paced_target(ctx.user, ctx.doing, open: 2)
      later = paced_target(ctx.user, ctx.doing, open: 5)
      target_dependency_fixture(dependent, sooner)
      target_dependency_fixture(dependent, later)

      assert summary(ctx, dependent).waiting_on ==
               %{target_id: later.id, estimate: Date.add(@today, 5)}
    end

    test "waiting_on is nil with no or only complete predecessors", ctx do
      dependent = paced_target(ctx.user, ctx.doing, open: 2)
      done = paced_target(ctx.user, ctx.doing, open: 0)
      archived = paced_target(ctx.user, ctx.doing, open: 7)
      archive!(archived)
      target_dependency_fixture(dependent, done)
      target_dependency_fixture(dependent, archived)

      assert %{estimated_completion_date: estimate, waiting_on: nil} = summary(ctx, dependent)
      assert estimate == Date.add(@today, 2)
      assert summary(ctx, done).waiting_on == nil
    end

    test "an invisible predecessor still moves the estimate", ctx do
      dependent = paced_target(ctx.user, ctx.doing, open: 2)
      stranger = user_fixture()
      hidden = stranger |> board_fixture() |> column_fixture(%{name: "Doing"})
      predecessor = paced_target(stranger, hidden, open: 3)
      target_dependency_fixture(dependent, predecessor)

      summaries = Targets.list_targets_with_status(ctx.scope, @now)
      refute Enum.any?(summaries, &(&1.target.id == predecessor.id))

      assert %{estimated_completion_date: estimate, waiting_on: waiting_on} =
               summary(ctx, dependent)

      assert estimate == Date.add(@today, 5)
      assert waiting_on == %{target_id: predecessor.id, estimate: Date.add(@today, 3)}
      assert waiting_on |> Map.keys() |> Enum.sort() == [:estimate, :target_id]
    end
  end

  describe "status" do
    test "a pushed estimate turns the status at_risk with no new status", ctx do
      dependent =
        paced_target(ctx.user, ctx.doing, open: 1, done: 9, target_date: Date.add(@today, 2))

      predecessor = paced_target(ctx.user, ctx.doing, open: 3)

      assert summary(ctx, dependent).status == :on_track

      target_dependency_fixture(dependent, predecessor)

      assert %{status: :at_risk, estimated_completion_date: estimate} = summary(ctx, dependent)
      assert estimate == Date.add(@today, 4)
    end
  end

  describe "Progress.progress_of/2" do
    test "gives the progress member_goal_progress/2 gives, from children fetched in bulk", ctx do
      target = paced_target(ctx.user, ctx.doing, open: 2, done: 3)
      {progress, goals} = Targets.Progress.member_goal_progress(nil, target)

      children =
        goals |> Enum.map(& &1.id) |> Targets.Queries.list_goal_children_including_archived()

      assert Targets.Progress.progress_of(goals, children) == progress
      assert [%{goal_complete?: false}] = Targets.Progress.progress_of(goals, %{})
    end
  end

  describe "Progress.predecessor_anchors/4" do
    test "estimates a predecessor from its stored date, else its lead time" do
      now = @now
      dependent = {%DeliveryTarget{id: 1}, [], [], 2}
      stored = {%DeliveryTarget{id: 2}, [], [], 4}
      lead = {%DeliveryTarget{id: 3}, [], [%Kanban.Tasks.Task{column: %{board_id: 9}}], 4}
      edges = [{1, 2, false}, {1, 3, false}]

      anchors =
        Targets.Progress.predecessor_anchors(
          {[dependent], edges, [stored, lead]},
          %{2 => Date.add(@today, 3)},
          %{9 => [86_400.0]},
          now
        )

      assert anchors[1].waiting_on == %{target_id: 3, estimate: Date.add(@today, 4)}
      assert anchors[1].start == Date.add(@today, 4)
    end
  end

  defp summary(ctx, target) do
    ctx.scope
    |> Targets.list_targets_with_status(@now)
    |> Enum.find(&(&1.target.id == target.id))
  end

  # A target with one goal holding `done` children completed on Jul 1 at an
  # exact one-day lead (the board's lead-time sample) and `open` still open.
  defp paced_target(owner, column, opts) do
    attrs = %{target_date: Keyword.get(opts, :target_date, ~D[2026-12-31])}
    target = delivery_target_fixture(owner, attrs)

    from(t in DeliveryTarget, where: t.id == ^target.id)
    |> Repo.update_all(set: [inserted_at: ~N[2026-06-26 00:00:00]])

    goal = task_fixture(column, %{type: :goal})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})

    for _ <- 1..Keyword.get(opts, :done, 3)//1, do: completed_child(column, goal)
    for _ <- 1..Keyword.fetch!(opts, :open)//1, do: task_fixture(column, %{parent_id: goal.id})

    Repo.get!(DeliveryTarget, target.id)
  end

  defp completed_child(column, goal) do
    column
    |> task_fixture(%{parent_id: goal.id})
    |> Ecto.Changeset.change(
      status: :completed,
      completed_at: ~U[2026-07-01 12:00:00Z],
      inserted_at: ~N[2026-06-30 12:00:00]
    )
    |> Repo.update!()
  end

  defp archive!(target) do
    target
    |> Ecto.Changeset.change(archived_at: ~U[2026-07-20 00:00:00.000000Z])
    |> Repo.update!()
  end
end
