defmodule Kanban.Notifications.TargetStatusWorkerTest do
  use Kanban.DataCase, async: true
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ForecastsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias Kanban.Forecasts
  alias Kanban.Notifications.Notification
  alias Kanban.Notifications.TargetStatusWorker
  alias Kanban.Programs
  alias Kanban.Programs.Program
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks

  # A target created 2026-06-01 and due 2026-07-21 with one incomplete child
  # reads :on_track on 2026-06-08, :at_risk from 2026-06-09 (the lag passes
  # 0.15) and :missed once its date has passed.
  @created_on ~N[2026-06-01 00:00:00]
  @target_date ~D[2026-07-21]
  @on_track_now ~U[2026-06-08 00:17:00Z]
  @at_risk_now ~U[2026-06-09 00:17:00Z]
  @missed_now ~U[2026-07-22 00:17:00Z]

  setup do
    owner = user_fixture()
    board = board_fixture(owner)
    doing = column_fixture(board, %{name: "Doing"})

    %{owner: owner, board: board, doing: doing}
  end

  defp target_with_open_goal(owner, column, attrs \\ %{}) do
    target =
      delivery_target_fixture(
        owner,
        Enum.into(attrs, %{name: "Q3 launch", target_date: @target_date})
      )

    DeliveryTarget |> where(id: ^target.id) |> Repo.update_all(set: [inserted_at: @created_on])

    goal = task_fixture(column, %{type: :goal})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
    task_fixture(column, %{parent_id: goal.id})

    Repo.get!(DeliveryTarget, target.id)
  end

  defp sweep(now), do: perform_job(TargetStatusWorker, %{"now" => DateTime.to_iso8601(now)})

  defp status_rows do
    Notification
    |> where(event_type: :target_status_changed)
    |> order_by(:id)
    |> Repo.all()
  end

  defp watermark(target), do: Repo.get!(DeliveryTarget, target.id).last_notified_status

  defp set_target_date(target, date) do
    DeliveryTarget |> where(id: ^target.id) |> Repo.update_all(set: [target_date: date])
  end

  describe "cron configuration" do
    test "registers the sweeper hourly, off the top of the hour" do
      plugins = :kanban |> Application.fetch_env!(Oban) |> Keyword.fetch!(:plugins)
      {Oban.Plugins.Cron, opts} = List.keyfind(plugins, Oban.Plugins.Cron, 0)

      assert {"17 * * * *", TargetStatusWorker} in Keyword.fetch!(opts, :crontab)
    end

    test "manual testing mode keeps the cron plugin from running in tests" do
      assert Oban.config().testing == :manual
      assert Oban.config().plugins == []
    end
  end

  describe "perform/1" do
    test "returns :ok when there are no targets" do
      assert :ok = sweep(@missed_now)
      assert status_rows() == []
    end

    test "a target past its date notifies the owner once and records missed", ctx do
      target = target_with_open_goal(ctx.owner, ctx.doing)

      assert :ok = sweep(@missed_now)

      assert [%Notification{} = row] = status_rows()
      assert row.user_id == ctx.owner.id
      assert row.url_path == "/targets/#{target.id}"
      assert row.metadata == %{"status" => "missed", "target_date" => "2026-07-21"}
      assert watermark(target) == "missed"
    end

    test "running the sweep again with no change creates nothing", ctx do
      target_with_open_goal(ctx.owner, ctx.doing)

      sweep(@missed_now)
      sweep(DateTime.add(@missed_now, 3600))

      assert [%Notification{}] = status_rows()
    end

    test "a move into at_risk notifies, and a later move to missed notifies again", ctx do
      target = target_with_open_goal(ctx.owner, ctx.doing)

      sweep(@at_risk_now)
      assert [%Notification{metadata: %{"status" => "at_risk"}}] = status_rows()
      assert watermark(target) == "at_risk"

      sweep(@missed_now)

      assert ["at_risk", "missed"] = Enum.map(status_rows(), & &1.metadata["status"])
      assert watermark(target) == "missed"
    end

    test "a first observation of on_track is recorded without notifying", ctx do
      target = target_with_open_goal(ctx.owner, ctx.doing)

      sweep(@on_track_now)

      assert status_rows() == []
      assert watermark(target) == "on_track"
    end

    test "recovering is silent and a later slip notifies again", ctx do
      target = target_with_open_goal(ctx.owner, ctx.doing)

      sweep(@at_risk_now)
      assert length(status_rows()) == 1

      # The owner moves the date out: on_track again, recorded silently.
      set_target_date(target, ~D[2026-12-31])
      sweep(DateTime.add(@at_risk_now, 86_400))
      assert length(status_rows()) == 1
      assert watermark(target) == "on_track"

      # Then the date is moved into the past: missed, a second notification.
      set_target_date(target, ~D[2026-06-09])
      sweep(DateTime.add(@at_risk_now, 2 * 86_400))

      assert ["at_risk", "missed"] = Enum.map(status_rows(), & &1.metadata["status"])
    end

    test "the recorded status matches list_targets_with_status/2 for the owner", ctx do
      target = target_with_open_goal(ctx.owner, ctx.doing)

      for now <- [@on_track_now, @at_risk_now, @missed_now] do
        sweep(now)

        [summary] =
          ctx.owner
          |> Scope.for_user()
          |> Targets.list_targets_with_status(now)
          |> Enum.filter(&(&1.target.id == target.id))

        assert watermark(target) == Atom.to_string(summary.status)
      end
    end

    test "archived targets are skipped", ctx do
      target = target_with_open_goal(ctx.owner, ctx.doing)

      {:ok, _} =
        target
        |> DeliveryTarget.archive_changeset(%{archived_at: DateTime.utc_now()})
        |> Repo.update()

      assert :ok = sweep(@missed_now)
      assert status_rows() == []
      assert watermark(target) == nil
    end

    test "targets with no owner are skipped", ctx do
      target = target_with_open_goal(ctx.owner, ctx.doing)
      DeliveryTarget |> where(id: ^target.id) |> Repo.update_all(set: [owner_id: nil])

      assert :ok = sweep(@missed_now)
      assert status_rows() == []
      assert watermark(target) == nil
    end

    test "a target another owner can see notifies only its own owner, once", ctx do
      colleague = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, colleague, :modify, ctx.owner)
      # The colleague owns a target too, so the sweep also runs in their scope.
      colleague_board = board_fixture(colleague)
      colleague_doing = column_fixture(colleague_board, %{name: "Doing"})
      target_with_open_goal(colleague, colleague_doing, %{target_date: ~D[2027-12-31]})

      target = target_with_open_goal(ctx.owner, ctx.doing)

      sweep(@missed_now)

      assert [%Notification{user_id: user_id, url_path: url_path}] =
               Enum.filter(status_rows(), &(&1.url_path == "/targets/#{target.id}"))

      assert user_id == ctx.owner.id
      assert url_path == "/targets/#{target.id}"
    end

    test "goals on boards the owner cannot access never feed the status", ctx do
      stranger = user_fixture()
      stranger_board = board_fixture(stranger)
      stranger_doing = column_fixture(stranger_board, %{name: "Doing"})

      # The owner's target, but its only goal is on a board they cannot see.
      target = target_with_open_goal(ctx.owner, stranger_doing)

      assert :ok = sweep(@missed_now)
      assert status_rows() == []
      assert watermark(target) == nil
    end
  end

  describe "perform/1 with a stored forecast (W2982)" do
    test "a stored p50 date after the target date notifies at_risk", ctx do
      target = target_with_open_goal(ctx.owner, ctx.doing)
      target_forecast_fixture(target, Date.add(@target_date, 3))

      sweep(@on_track_now)

      assert [%Notification{metadata: %{"status" => "at_risk"}}] = status_rows()
      assert watermark(target) == "at_risk"
    end

    test "a stored p50 date on the target date records on_track silently", ctx do
      target = target_with_open_goal(ctx.owner, ctx.doing)
      target_forecast_fixture(target, @target_date)

      sweep(@on_track_now)

      assert status_rows() == []
      assert watermark(target) == "on_track"
    end

    test "the first sweep after UTC midnight reads yesterday's row, not a lead-time slip", ctx do
      target = target_with_open_goal(ctx.owner, ctx.doing)

      # A 60-day lead-time sample projects the fallback past the target date.
      ctx.doing
      |> task_fixture()
      |> Ecto.Changeset.change(
        status: :completed,
        completed_at: ~U[2026-06-01 12:00:00Z],
        inserted_at: ~N[2026-04-02 12:00:00]
      )
      |> Repo.update!()

      # The row was last computed yesterday (UTC) and the 00:17 sweep runs
      # before the recompute it fans out.
      yesterday = @on_track_now |> DateTime.to_date() |> Date.add(-1)
      target_forecast_fixture(target, yesterday)

      sweep(@on_track_now)

      assert status_rows() == []
      assert watermark(target) == "on_track"

      # Control: with no stored row the same sweep falls back and notifies.
      Kanban.Forecasts.TargetForecast
      |> where(target_id: ^target.id)
      |> Repo.delete_all()

      sweep(@on_track_now)

      assert [%Notification{metadata: %{"status" => "at_risk"}}] = status_rows()
    end
  end

  describe "perform/1 when an early estimate replaces the lag fallback (D495)" do
    test "a target that was at_risk only through lag and now has an early estimate records the new on_track status and sends no at-risk notification",
         ctx do
      target = target_with_open_goal(ctx.owner, ctx.doing)

      # No estimate yet: the calendar-lag fallback raises at_risk once.
      sweep(@at_risk_now)
      assert [%Notification{metadata: %{"status" => "at_risk"}}] = status_rows()
      assert watermark(target) == "at_risk"

      # A forecast lands well before the date: the forecast now decides.
      target_forecast_fixture(target, Date.add(@target_date, -6))

      sweep(@at_risk_now)
      assert watermark(target) == "on_track"
      assert [%Notification{metadata: %{"status" => "at_risk"}}] = status_rows()

      # A later sweep with nothing changed records and sends nothing more.
      sweep(@at_risk_now)
      assert watermark(target) == "on_track"
      assert length(status_rows()) == 1
    end
  end

  describe "perform/1 for programs" do
    test "a program moving into :at_risk notifies its owner once", ctx do
      program = program_with_open_goal(ctx.owner, ctx.doing)

      assert :ok = sweep(@at_risk_now)
      sweep(DateTime.add(@at_risk_now, 3600))

      assert [%Notification{} = row] = program_rows()
      assert row.user_id == ctx.owner.id
      assert row.url_path == "/programs/#{program.id}"
      assert row.board_id == nil
      assert row.title == "Launch program"
      assert row.metadata == %{"status" => "at_risk", "target_date" => "2026-07-21"}
      assert program_watermark(program) == "at_risk"
    end

    test "a program past its date notifies missed", ctx do
      program = program_with_open_goal(ctx.owner, ctx.doing)

      sweep(@missed_now)

      assert [%Notification{metadata: %{"status" => "missed"}}] = program_rows()
      assert program_watermark(program) == "missed"
    end

    test "a program moving back to :on_track is recorded silently", ctx do
      program = program_with_open_goal(ctx.owner, ctx.doing)

      sweep(@at_risk_now)
      assert length(program_rows()) == 1

      set_program_date(program, ~D[2026-12-31])
      sweep(DateTime.add(@at_risk_now, 86_400))

      assert length(program_rows()) == 1
      assert program_watermark(program) == "on_track"
    end

    test "a first observation of on_track is recorded without notifying", ctx do
      program = program_with_open_goal(ctx.owner, ctx.doing)

      sweep(@on_track_now)

      assert program_rows() == []
      assert program_watermark(program) == "on_track"
    end

    test "an unchanged program status sends nothing on a re-run", ctx do
      program = program_with_open_goal(ctx.owner, ctx.doing)

      sweep(@missed_now)
      sweep(DateTime.add(@missed_now, 3600))
      sweep(DateTime.add(@missed_now, 7200))

      assert [%Notification{}] = program_rows()
      assert program_watermark(program) == "missed"
    end

    test "two overlapping sweeps notify about one program change once", ctx do
      program = program_with_open_goal(ctx.owner, ctx.doing)
      # The copy a second, overlapping sweep read before the first recorded.
      stale = Repo.get!(Program, program.id)

      sweep(@at_risk_now)

      assert {:error, :stale} =
               Programs.record_observed_status(stale, :at_risk, @at_risk_now)

      assert [%Notification{}] = program_rows()
      assert program_watermark(program) == "at_risk"
    end

    test "the recorded status matches list_programs_with_status/2 for the owner", ctx do
      program = program_with_open_goal(ctx.owner, ctx.doing)

      for now <- [@on_track_now, @at_risk_now, @missed_now] do
        sweep(now)

        [summary] =
          ctx.owner
          |> Scope.for_user()
          |> Programs.list_programs_with_status(now)
          |> Enum.filter(&(&1.program.id == program.id))

        assert program_watermark(program) == Atom.to_string(summary.status)
      end
    end

    test "archived programs are not swept", ctx do
      program = program_with_open_goal(ctx.owner, ctx.doing)

      {:ok, _} =
        program
        |> Program.archive_changeset(%{archived_at: DateTime.utc_now()})
        |> Repo.update()

      assert :ok = sweep(@missed_now)
      assert program_rows() == []
      assert program_watermark(program) == nil
    end

    test "archiving records complete, so a slip after unarchiving notifies again", ctx do
      program = program_with_open_goal(ctx.owner, ctx.doing)
      sweep(@at_risk_now)
      assert [_at_risk] = program_rows()

      set_program_goals_status(program, :completed)
      scope = Scope.for_user(ctx.owner)
      assert {:ok, _} = Programs.archive_program(scope, program.id)
      assert program_watermark(program) == "complete"

      set_program_goals_status(program, :open)
      assert {:ok, _} = Programs.unarchive_program(scope, program.id)
      sweep(DateTime.add(@at_risk_now, 3600))

      assert [_, %Notification{metadata: %{"status" => "at_risk"}}] = program_rows()
    end

    test "an emptied program is recorded on_track, so a slip after refilling notifies", ctx do
      program = program_with_open_goal(ctx.owner, ctx.doing)
      [target] = DeliveryTarget |> where(program_id: ^program.id) |> Repo.all()
      sweep(@missed_now)
      assert [_missed] = program_rows()

      DeliveryTarget |> where(id: ^target.id) |> Repo.update_all(set: [program_id: nil])
      sweep(DateTime.add(@missed_now, 3600))
      assert program_watermark(program) == "on_track"
      assert [_missed] = program_rows()

      put_in_program(target, program)
      sweep(DateTime.add(@missed_now, 7200))

      assert [_, %Notification{metadata: %{"status" => "missed"}}] = program_rows()
    end

    test "only the program owner is notified, never member target owners", ctx do
      colleague = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, colleague, :modify, ctx.owner)

      # The colleague owns the member target; the owner owns the program.
      target = target_with_open_goal(colleague, ctx.doing)
      program = program_fixture(ctx.owner, %{name: "Launch program", target_date: @target_date})
      backdate_program(program)
      put_in_program(target, program)

      sweep(@missed_now)

      assert [%Notification{user_id: user_id}] = program_rows()
      assert user_id == ctx.owner.id
    end

    test "another program owner who can see the program never records it", ctx do
      # The colleague owns a program too, so the sweep also runs in their
      # scope, and only they can see the board holding this program's goal.
      colleague = user_fixture()
      program_fixture(colleague)
      colleague_board = board_fixture(colleague)
      colleague_doing = column_fixture(colleague_board, %{name: "Doing"})

      program = program_with_open_goal(ctx.owner, colleague_doing)

      # The owner sees no goal, so the program reads :on_track (no goals yet),
      # never the :missed the hidden goal would give it.
      assert :ok = sweep(@missed_now)
      assert program_rows() == []
      assert program_watermark(program) == "on_track"
    end

    test "goals on boards the owner cannot access never feed the status", ctx do
      stranger = user_fixture()
      stranger_board = board_fixture(stranger)
      stranger_doing = column_fixture(stranger_board, %{name: "Doing"})

      program = program_with_open_goal(ctx.owner, stranger_doing)

      # The owner sees no goal, so the program reads :on_track (no goals yet),
      # never the :missed the hidden goal would give it.
      assert :ok = sweep(@missed_now)
      assert program_rows() == []
      assert program_watermark(program) == "on_track"
    end

    test "a program whose owner turned notifications off is recorded but not delivered",
         ctx do
      {:ok, _} =
        ctx.owner
        |> Scope.for_user()
        |> Kanban.Notifications.update_preference(:program_status_changed, %{
          in_app: false,
          email: false
        })

      program = program_with_open_goal(ctx.owner, ctx.doing)

      sweep(@missed_now)

      assert program_rows() == []
      assert program_watermark(program) == "missed"
    end
  end

  describe "perform/1 forecast fan-out" do
    defp forecast_args do
      [worker: Forecasts.Worker]
      |> all_enqueued()
      |> Enum.map(&{&1.args["kind"], &1.args["id"]})
      |> Enum.sort()
    end

    test "the hourly sweep enqueues a recompute for every active target and program",
         %{owner: owner} do
      first = delivery_target_fixture(owner)
      second = delivery_target_fixture(owner)
      archived_target = delivery_target_fixture(owner)
      program = program_fixture(owner)
      archived_program = program_fixture(owner)

      stamp = [archived_at: DateTime.utc_now(:second)]
      DeliveryTarget |> where(id: ^archived_target.id) |> Repo.update_all(set: stamp)
      Program |> where(id: ^archived_program.id) |> Repo.update_all(set: stamp)

      assert :ok = sweep(@on_track_now)

      assert forecast_args() ==
               Enum.sort([
                 {"target", first.id},
                 {"target", second.id},
                 {"program", program.id}
               ])

      for job <- all_enqueued(worker: Forecasts.Worker) do
        assert job.queue == "forecasts"
        assert job.state == "available"
      end
    end

    test "a subject with a scheduled completion job keeps that one job", %{owner: owner} do
      target = delivery_target_fixture(owner)

      {:ok, _job} =
        %{"kind" => "target", "id" => target.id}
        |> Forecasts.Worker.new(schedule_in: 60)
        |> Oban.insert()

      assert :ok = sweep(@on_track_now)
      assert :ok = sweep(@on_track_now)

      assert [%{state: "scheduled"}] =
               all_enqueued(
                 worker: Forecasts.Worker,
                 args: %{"kind" => "target", "id" => target.id}
               )
    end

    test "the forecasts queue is configured with a depth of five" do
      queues = :kanban |> Application.fetch_env!(Oban) |> Keyword.fetch!(:queues)

      assert Keyword.fetch!(queues, :forecasts) == 5
    end
  end

  defp program_with_open_goal(owner, column) do
    target = target_with_open_goal(owner, column)
    program = program_fixture(owner, %{name: "Launch program", target_date: @target_date})
    backdate_program(program)
    put_in_program(target, program)
    Repo.get!(Program, program.id)
  end

  defp backdate_program(program) do
    Program |> where(id: ^program.id) |> Repo.update_all(set: [inserted_at: @created_on])
  end

  defp put_in_program(target, program) do
    DeliveryTarget |> where(id: ^target.id) |> Repo.update_all(set: [program_id: program.id])
  end

  defp set_program_goals_status(program, status) do
    target_ids = DeliveryTarget |> where(program_id: ^program.id) |> select([t], t.id)

    Kanban.Tasks.Task
    |> where([t], t.target_id in subquery(target_ids))
    |> Repo.update_all(set: [status: status])
  end

  defp set_program_date(program, date) do
    Program |> where(id: ^program.id) |> Repo.update_all(set: [target_date: date])
  end

  defp program_rows do
    Notification
    |> where(event_type: :program_status_changed)
    |> order_by(:id)
    |> Repo.all()
  end

  defp program_watermark(program), do: Repo.get!(Program, program.id).last_notified_status
end

defmodule Kanban.Notifications.TargetStatusWorkerPlanTest do
  # async: false - these tests switch the global :plans_enforced application
  # env on through Kanban.PlansHelpers.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Notifications.Notification
  alias Kanban.Notifications.TargetStatusWorker
  alias Kanban.Programs.Program
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks

  @target_date ~D[2026-07-21]
  @at_risk_now ~U[2026-06-09 00:17:00Z]

  setup :enforce_plans

  defp at_risk_program(owner) do
    board = board_fixture(owner)
    doing = column_fixture(board, %{name: "Doing"})
    target = delivery_target_fixture(owner, %{name: "Q3 launch", target_date: @target_date})
    program = program_fixture(owner, %{target_date: @target_date})

    DeliveryTarget
    |> where(id: ^target.id)
    |> Repo.update_all(set: [inserted_at: ~N[2026-06-01 00:00:00], program_id: program.id])

    Program
    |> where(id: ^program.id)
    |> Repo.update_all(set: [inserted_at: ~U[2026-06-01 00:00:00.000000Z]])

    goal = task_fixture(doing, %{type: :goal})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
    task_fixture(doing, %{parent_id: goal.id})
    program
  end

  defp sweep, do: perform_job(TargetStatusWorker, %{"now" => DateTime.to_iso8601(@at_risk_now)})

  defp program_rows,
    do: Notification |> where(event_type: :program_status_changed) |> Repo.all()

  test "owners without paid access are skipped" do
    owner = user_fixture()
    program = at_risk_program(owner)

    assert :ok = sweep()

    assert program_rows() == []
    assert Repo.get!(Program, program.id).last_notified_status == nil

    organization_member_fixture(organization_fixture(), owner)
    assert :ok = sweep()

    assert [%Notification{user_id: user_id}] = program_rows()
    assert user_id == owner.id
  end
end
