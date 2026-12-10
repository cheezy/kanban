defmodule Kanban.Programs.ProgressTest do
  @moduledoc """
  Tests for pooled program progress (`Kanban.Programs.Progress`, through
  `Kanban.Programs.list_programs_with_status/2` and `get_program_progress/3`).

  A program's numbers are the pooled numbers of all its member targets'
  goals. The estimate tests pin whole-day lead times on separate boards so the
  pooled median differs from every member target's own estimate.

  Not async: the query-count tests attach a global telemetry handler to the
  Repo query event, so concurrent tests' queries would pollute the count.
  """
  use Kanban.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Forecasts.ProgramForecast
  alias Kanban.Programs
  alias Kanban.Programs.AppPrograms
  alias Kanban.Programs.Progress
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.Estimation

  @now ~U[2026-07-07 00:00:00Z]
  @day 86_400

  setup do
    user = user_fixture()
    column = user |> board_fixture() |> column_fixture()
    second_column = user |> board_fixture() |> column_fixture()
    other_column = user_fixture() |> board_fixture() |> column_fixture()

    %{
      user: user,
      scope: Scope.for_user(user),
      column: column,
      second_column: second_column,
      other_column: other_column
    }
  end

  describe "pooled counts" do
    test "completed and total sum every member target's child tasks", ctx do
      program = program_fixture(ctx.user)

      member(ctx.user, program, ctx.column, [goal_children(2, 1)])
      member(ctx.user, program, ctx.second_column, [goal_children(3, 3), goal_children(1, 0)])

      assert [summary] = Programs.list_programs_with_status(ctx.scope, @now)
      assert summary.program.id == program.id
      assert {summary.completed, summary.total} == {4, 6}
      assert summary.percentage == 67
    end

    test "goals on boards the viewer cannot see never feed the program's counts", ctx do
      program = program_fixture(ctx.user)
      target = member(ctx.user, program, ctx.column, [goal_children(1, 1)])
      hidden_goal(ctx.other_column, target, 5)

      assert %{summary: summary} = Programs.get_program_progress(ctx.scope, program, @now)
      assert {summary.completed, summary.total} == {1, 1}
    end

    test "an archived member target still counts toward the program", ctx do
      program = program_fixture(ctx.user)
      member(ctx.user, program, ctx.column, [goal_children(2, 1)])

      archived = member(ctx.user, program, ctx.second_column, [goal_children(2, 2)])

      archived
      |> DeliveryTarget.archive_changeset(%{archived_at: DateTime.utc_now()})
      |> Repo.update!()

      assert %{summary: summary, targets: rows} =
               Programs.get_program_progress(ctx.scope, program, @now)

      assert {summary.completed, summary.total} == {3, 4}
      assert archived.id in Enum.map(rows, & &1.target.id)
    end
  end

  describe "target count" do
    test "each listed program carries the number of its member targets", ctx do
      program = program_fixture(ctx.user)
      member(ctx.user, program, ctx.column, [goal_children(1, 0)])
      member(ctx.user, program, ctx.second_column, [goal_children(1, 1)])

      assert [%{target_count: 2}] = Programs.list_programs_with_status(ctx.scope, @now)
    end

    test "an archived member target still counts", ctx do
      program = program_fixture(ctx.user)
      member(ctx.user, program, ctx.column, [goal_children(1, 0)])
      archived = member(ctx.user, program, ctx.second_column, [goal_children(1, 1)])

      archived
      |> DeliveryTarget.archive_changeset(%{archived_at: DateTime.utc_now()})
      |> Repo.update!()

      assert [%{target_count: 2}] = Programs.list_programs_with_status(ctx.scope, @now)
    end

    test "a member target the viewer cannot see is not counted", ctx do
      program = program_fixture(ctx.user)
      member(ctx.user, program, ctx.column, [goal_children(1, 0)])
      member(ctx.user, program, ctx.other_column, [goal_children(1, 0)])

      assert [%{target_count: 1}] = Programs.list_programs_with_status(ctx.scope, @now)
    end
  end

  describe "pooled estimate" do
    test "the estimate uses all remaining tasks times the median lead time pooled over the member targets' boards",
         ctx do
      program = program_fixture(ctx.user, %{target_date: ~D[2026-12-31]})
      one = member(ctx.user, program, ctx.column, [goal_children(1, 0)])
      two = member(ctx.user, program, ctx.second_column, [goal_children(2, 0)])

      completed_with_lead(ctx.column, 1)
      completed_with_lead(ctx.second_column, 5)
      completed_with_lead(ctx.second_column, 6)

      assert %{summary: summary, targets: rows} =
               Programs.get_program_progress(ctx.scope, program, @now)

      # 3 remaining x median(1, 5, 6) = 15 days.
      pooled = Estimation.estimated_completion_date([@day, 5 * @day, 6 * @day], 3, @now)
      assert pooled == ~D[2026-07-22]
      assert summary.estimated_completion_date == pooled

      # Each member is still paced by its own boards only, so neither member's
      # estimate (the latest is 2 x 5.5 = 11 days) is the program's.
      estimates = Map.new(rows, &{&1.target.id, &1.estimated_completion_date})
      assert estimates == %{one.id => ~D[2026-07-08], two.id => ~D[2026-07-18]}
    end

    test "an estimate after the program's target_date reads :at_risk", ctx do
      program = program_fixture(ctx.user, %{target_date: ~D[2026-07-10]})
      member(ctx.user, program, ctx.column, [goal_children(2, 0)])
      completed_with_lead(ctx.column, 3)

      assert [summary] = Programs.list_programs_with_status(ctx.scope, @now)
      assert summary.estimated_completion_date == ~D[2026-07-13]
      assert summary.status == :at_risk

      # The member target's later date is not slipped, so the risk is the
      # program's own.
      assert [%{status: :on_track}] = Targets.list_targets_with_status(ctx.scope, @now)
    end

    test "a program whose member targets lag but whose forecast is early derives :on_track",
         ctx do
      # Created Jun 1, due Jul 31, read Jul 7: 36 of 60 days elapsed (0.6)
      # against 1 of 10 pooled children done (0.1) is a 0.5 lag. The estimate,
      # 9 remaining x a 1-day lead = Jul 16, lands before the date, so the
      # forecast decides and the program is on track (D495).
      program = lagging_program(ctx.user, ctx.column)
      completed_with_lead(ctx.column, 1)

      assert [summary] = Programs.list_programs_with_status(ctx.scope, @now)
      assert summary.estimated_completion_date == ~D[2026-07-16]
      assert summary.status == :on_track

      assert %{summary: %{status: :on_track}} =
               Programs.get_program_progress(ctx.scope, program, @now)

      # The iOS /api/me/programs JSON carries the same status as the web.
      assert program_status_via_app(ctx.scope, program) == "on_track"
    end

    test "the same lagging program with no estimate keeps the lag fallback", ctx do
      program = lagging_program(ctx.user, ctx.column)

      assert [summary] = Programs.list_programs_with_status(ctx.scope, @now)
      assert summary.estimated_completion_date == nil
      assert summary.status == :at_risk

      assert %{summary: %{status: :at_risk}} =
               Programs.get_program_progress(ctx.scope, program, @now)

      assert program_status_via_app(ctx.scope, program) == "at_risk"
    end

    test "no estimate when there is no historical lead-time sample", ctx do
      program = program_fixture(ctx.user)
      member(ctx.user, program, ctx.column, [goal_children(2, 0)])

      assert [summary] = Programs.list_programs_with_status(ctx.scope, @now)
      assert summary.estimated_completion_date == nil
      assert summary.status == :on_track
    end

    test "a program estimate ignores completions older than the lead-time window", ctx do
      program = program_fixture(ctx.user)
      member(ctx.user, program, ctx.column, [goal_children(1, 0)])
      member(ctx.user, program, ctx.second_column, [goal_children(1, 0)])

      # Inside the 90-day window before @now: the only sample that paces.
      completed_with_lead(ctx.column, 2)
      # One second before the window opens, with a lead that would dominate the
      # median if it were sampled.
      ctx.second_column
      |> task_fixture()
      |> Ecto.Changeset.change(
        status: :completed,
        completed_at: DateTime.add(@now, -90 * @day - 1, :second),
        inserted_at: ~N[2026-01-01 00:00:00]
      )
      |> Repo.update!()

      assert %{summary: summary, targets: rows} =
               Programs.get_program_progress(ctx.scope, program, @now)

      # 2 remaining x the in-window 2-day lead only.
      assert summary.estimated_completion_date ==
               Estimation.estimated_completion_date([2 * @day], 2, @now)

      # The member paced only by the out-of-window completion has no estimate.
      estimates = MapSet.new(rows, & &1.estimated_completion_date)
      assert estimates == MapSet.new([nil, ~D[2026-07-09]])
    end

    test "the fallback takes the later of pool and dependent member", ctx do
      # Every board has a 1-day lead. Pooled, two tasks land on Jul 9; the
      # member waiting on an outside predecessor with ten open tasks cannot
      # start until that predecessor's Jul 17.
      program = program_fixture(ctx.user, %{target_date: ~D[2026-07-12]})
      one = member(ctx.user, program, ctx.column, [goal_children(1, 0)])
      two = member(ctx.user, program, ctx.second_column, [goal_children(1, 0)])
      third_column = ctx.user |> board_fixture() |> column_fixture()
      outside = member_outside(ctx.user, third_column, 10)
      target_dependency_fixture(two, outside)

      for column <- [ctx.column, ctx.second_column, third_column],
          do: completed_with_lead(column, 1)

      assert %{summary: summary, targets: rows} =
               Programs.get_program_progress(ctx.scope, program, @now)

      pooled = Estimation.estimated_completion_date([@day], 2, @now)
      assert pooled == ~D[2026-07-09]

      by_id = Map.new(rows, &{&1.target.id, &1})
      assert by_id[two.id].waiting_on.target_id == outside.id
      assert by_id[one.id].waiting_on == nil
      assert Date.after?(by_id[two.id].estimated_completion_date, pooled)

      assert summary.estimated_completion_date == by_id[two.id].estimated_completion_date
      # Status.derive/4 reads the later date: past the Jul 12 target date.
      assert summary.status == :at_risk
      refute Map.has_key?(summary, :waiting_on)

      # The list path gives the same summary.
      assert [listed] = Programs.list_programs_with_status(ctx.scope, @now)
      assert listed.estimated_completion_date == summary.estimated_completion_date
    end

    test "a waiting member that finishes before the pool keeps the pooled fallback", ctx do
      program = program_fixture(ctx.user)
      one = member(ctx.user, program, ctx.column, [goal_children(1, 0)])
      member(ctx.user, program, ctx.second_column, [goal_children(8, 0)])
      third_column = ctx.user |> board_fixture() |> column_fixture()
      target_dependency_fixture(one, member_outside(ctx.user, third_column, 1))

      for column <- [ctx.column, ctx.second_column, third_column],
          do: completed_with_lead(column, 1)

      assert %{summary: summary, targets: rows} =
               Programs.get_program_progress(ctx.scope, program, @now)

      pooled = Estimation.estimated_completion_date([@day], 9, @now)
      waiting = Enum.find(rows, &(&1.target.id == one.id))
      assert waiting.waiting_on != nil
      assert Date.before?(waiting.estimated_completion_date, pooled)
      assert summary.estimated_completion_date == pooled
    end

    test "a stored program date is kept whatever its members wait on", ctx do
      program = program_fixture(ctx.user)
      member(ctx.user, program, ctx.column, [goal_children(1, 0)])
      two = member(ctx.user, program, ctx.second_column, [goal_children(1, 0)])
      third_column = ctx.user |> board_fixture() |> column_fixture()
      target_dependency_fixture(two, member_outside(ctx.user, third_column, 10))

      # Every board has a lead, so the waiting member's own date is Jul 17.
      for column <- [ctx.column, ctx.second_column, third_column],
          do: completed_with_lead(column, 1)

      Repo.insert!(%ProgramForecast{
        program_id: program.id,
        p50_date: ~D[2026-07-10],
        remaining: 2,
        sample_days: 90,
        trials: 1_000,
        outcome: "forecast",
        computed_at: DateTime.add(@now, 0, :microsecond)
      })

      assert [summary] = Programs.list_programs_with_status(ctx.scope, @now)
      assert summary.estimated_completion_date == ~D[2026-07-10]
    end

    test "no estimate when nothing remains", ctx do
      program = program_fixture(ctx.user)
      member(ctx.user, program, ctx.column, [goal_children(2, 2)])
      completed_with_lead(ctx.column, 3)

      assert [summary] = Programs.list_programs_with_status(ctx.scope, @now)
      assert summary.estimated_completion_date == nil
    end
  end

  describe "boundaries" do
    test "a program with one member target matches that target's progress and estimate", ctx do
      # The same target_date as the member, so the same status rules apply.
      program = program_fixture(ctx.user)
      target = member(ctx.user, program, ctx.column, [goal_children(3, 1), goal_children(0, 0)])
      completed_with_lead(ctx.column, 2)

      assert %{summary: summary, targets: [row]} =
               Programs.get_program_progress(ctx.scope, program, @now)

      assert [target_summary] = Targets.list_targets_with_status(ctx.scope, @now)
      assert target_summary.target.id == target.id
      assert row == target_summary

      # A program has no predecessors of its own, so only the target's
      # summary carries :waiting_on (W3161).
      assert Map.delete(summary, :program) == Map.drop(target_summary, [:target, :waiting_on])
      assert target_summary.waiting_on == nil
      refute Map.has_key?(summary, :waiting_on)
      assert summary.estimated_completion_date == ~D[2026-07-11]
    end

    test "a program with no member targets is :on_track, 0/0 and has no estimate", ctx do
      program = program_fixture(ctx.user)

      assert %{summary: summary, targets: []} =
               Programs.get_program_progress(ctx.scope, program, @now)

      assert summary.program.id == program.id
      assert summary.status == :on_track
      assert {summary.completed, summary.total, summary.percentage} == {0, 0, 0}
      assert summary.estimated_completion_date == nil
    end

    test "now is the injected viewer-local instant, as for targets", ctx do
      program = program_fixture(ctx.user, %{target_date: ~D[2026-07-07]})
      member(ctx.user, program, ctx.column, [goal_children(2, 0)])

      utc = ~U[2026-07-07 20:00:00Z]
      auckland = DateTime.shift_zone!(utc, "Pacific/Auckland")

      assert [%{status: :on_track}] = Programs.list_programs_with_status(ctx.scope, utc)
      assert [%{status: :missed}] = Programs.list_programs_with_status(ctx.scope, auckland)
    end
  end

  describe "get_program_progress/3 by id" do
    test "returns the progress for a visible program and :not_found otherwise", ctx do
      program = program_fixture(ctx.user)
      member(ctx.user, program, ctx.column, [goal_children(1, 1)])

      assert %{summary: %{completed: 1}} =
               Programs.get_program_progress(ctx.scope, to_string(program.id), @now)

      outsider = Scope.for_user(user_fixture())
      assert {:error, :not_found} = Programs.get_program_progress(outsider, program.id, @now)
    end
  end

  describe "lead-time sample batching" do
    test "list_programs_with_status issues one lead-time sample query for the whole list", ctx do
      for column <- [ctx.column, ctx.second_column, ctx.column] do
        program = program_fixture(ctx.user)
        member(ctx.user, program, column, [goal_children(2, 0)])
      end

      assert count_matching(
               fn -> Programs.list_programs_with_status(ctx.scope, @now) end,
               "EXTRACT(EPOCH"
             ) == 1
    end

    test "a list with nothing to estimate issues no lead-time sample query", ctx do
      program = program_fixture(ctx.user)
      member(ctx.user, program, ctx.column, [goal_children(2, 2)])

      assert count_matching(
               fn -> Programs.list_programs_with_status(ctx.scope, @now) end,
               "EXTRACT(EPOCH"
             ) == 0
    end
  end

  describe "derive_program_status/4" do
    test "is :complete only when every pooled member goal is complete", ctx do
      program = program_fixture(ctx.user)
      target = member(ctx.user, program, ctx.column, [goal_children(1, 1, :completed)])

      assert Progress.derive_program_status(ctx.scope, program, [target], ~D[2026-07-07]) ==
               :complete

      open = member(ctx.user, program, ctx.second_column, [goal_children(1, 0)])

      refute Progress.derive_program_status(ctx.scope, program, [target, open], ~D[2026-07-07]) ==
               :complete
    end
  end

  describe "pooled_paced/3" do
    test "pools every member target's goals and paces the pooled remaining work", ctx do
      program = program_fixture(ctx.user)
      first = member(ctx.user, program, ctx.column, [goal_children(2, 1)])
      second = member(ctx.user, program, ctx.second_column, [goal_children(3, 0)])

      assert {^program, progress, goals, 4} =
               Progress.pooled_paced(ctx.scope, program, [first, second])

      assert length(progress) == 2
      assert goals |> Enum.map(& &1.target_id) |> Enum.sort() == Enum.sort([first.id, second.id])

      done = member(ctx.user, program, ctx.column, [goal_children(1, 1, :completed)])

      assert {^program, _progress, _goals, nil} =
               Progress.pooled_paced(ctx.scope, program, [done])

      assert {^program, [], [], nil} = Progress.pooled_paced(ctx.scope, program, [])
    end
  end

  # A goal spec: `total` children, `completed` of them completed, and the
  # goal's own status.
  defp goal_children(total, completed, status \\ :in_progress),
    do: {total, completed, status}

  # A target owned by `owner`, in `program`, with one goal per spec on
  # `column`.
  defp member(owner, program, column, goal_specs) do
    target = delivery_target_fixture(owner)

    for {total, completed, status} <- goal_specs do
      goal = goal_on(column, target, status)

      for n <- 1..total//1 do
        child = task_fixture(column, %{parent_id: goal.id})
        if n <= completed, do: complete!(child)
      end
    end

    target |> Ecto.Changeset.change(program_id: program.id) |> Repo.update!()
  end

  # A target outside any program with one goal of `open` open children (or,
  # with none, a goal whose one child is complete) on `column`.
  defp member_outside(owner, column, open) do
    target = delivery_target_fixture(owner)
    goal = goal_on(column, target, :in_progress)
    for _ <- 1..open//1, do: task_fixture(column, %{parent_id: goal.id})
    if open == 0, do: column |> task_fixture(%{parent_id: goal.id}) |> complete!()
    target
  end

  # A goal of `target` with `children` open children on a board the test
  # scope cannot see.
  defp hidden_goal(column, target, children) do
    goal = goal_on(column, target, :in_progress)
    for _ <- 1..children, do: task_fixture(column, %{parent_id: goal.id})
  end

  defp goal_on(column, target, status) do
    column
    |> task_fixture(%{type: :goal})
    |> Ecto.Changeset.change(target_id: target.id, status: status)
    |> Repo.update!()
  end

  # A completed child with no completed_at, so it never joins the lead-time
  # sample the estimate tests pin.
  defp complete!(task) do
    task |> Ecto.Changeset.change(status: :completed) |> Repo.update!()
  end

  # A completed historical (non-child) task with an exact lead time of `days`.
  defp completed_with_lead(column, days) do
    column
    |> task_fixture()
    |> Ecto.Changeset.change(
      status: :completed,
      completed_at: ~U[2026-07-01 12:00:00Z],
      inserted_at: NaiveDateTime.add(~N[2026-07-01 12:00:00], -days * @day)
    )
    |> Repo.update!()
  end

  # A program created Jun 1 and due Jul 31 whose one member target holds a
  # goal with 1 of 10 children done (the completed one has no completed_at, so
  # it never joins the lead-time sample).
  # The program's status as the app reads it: the AppPrograms row rendered
  # through the /api/me/programs JSON and round-tripped through Jason.
  defp program_status_via_app(scope, program) do
    %{programs: AppPrograms.list(scope, now: @now)}
    |> KanbanWeb.API.Me.ProgramJSON.index()
    |> Jason.encode!()
    |> Jason.decode!()
    |> get_in(["data", "programs"])
    |> Enum.find(&(&1["id"] == program.id))
    |> Map.fetch!("status")
  end

  defp lagging_program(owner, column) do
    program = program_fixture(owner, %{target_date: ~D[2026-07-31]})

    from(p in Kanban.Programs.Program, where: p.id == ^program.id)
    |> Repo.update_all(set: [inserted_at: ~U[2026-06-01 00:00:00.000000Z]])

    member(owner, program, column, [goal_children(10, 1)])
    Repo.get!(Kanban.Programs.Program, program.id)
  end

  defp count_matching(fun, fragment) do
    ref = :counters.new(1, [])
    handler_id = "program-progress-qc-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if String.contains?(metadata[:query] || "", fragment), do: :counters.add(ref, 1, 1)
      end,
      nil
    )

    try do
      fun.()
      :counters.get(ref, 1)
    after
      :telemetry.detach(handler_id)
    end
  end
end
