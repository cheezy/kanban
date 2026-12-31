defmodule Kanban.Notifications.TargetStatusWorkerTimeZoneTest do
  @moduledoc """
  The status sweep judges each owner's targets and programs on that owner's day
  (W3453). Every test sweeps a target and the program it is in, both due on the
  same date, and checks the two together as `%{target: ..., program: ...}`.
  """
  use Kanban.DataCase, async: true
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ForecastsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Forecasts.ProgramForecast
  alias Kanban.Forecasts.TargetForecast
  alias Kanban.Notifications.Notification
  alias Kanban.Notifications.PushSettings
  alias Kanban.Notifications.TargetStatusWorker
  alias Kanban.Programs.Program
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks

  # Created 2026-06-01 00:00 UTC and due 2026-07-21 with no goal done, a target
  # is on track until the lag passes 0.15. In UTC and east of it that is on
  # 2026-06-09. West of UTC it was created on 2026-05-31, so it is a day sooner.
  @created_on ~N[2026-06-01 00:00:00]
  @target_date ~D[2026-07-21]

  @auckland "Pacific/Auckland"
  @berlin "Europe/Berlin"
  @new_york "America/New_York"
  @tokyo "Asia/Tokyo"
  @vancouver "America/Vancouver"

  # 2026-07-22 starts in Auckland at 12:00 UTC on the 21st, and in Vancouver at
  # 07:00 UTC on the 22nd.
  @missed_in_auckland ~U[2026-07-21 12:17:00Z]
  @missed_in_vancouver ~U[2026-07-22 07:17:00Z]

  setup do
    %{owner: user_fixture()}
  end

  defp due(owner, date \\ @target_date) do
    column = owner |> board_fixture() |> column_fixture(%{name: "Doing"})
    target = delivery_target_fixture(owner, %{name: "Q3 launch", target_date: date})
    program = program_fixture(owner, %{name: "Launch program", target_date: date})
    goal = task_fixture(column, %{type: :goal})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
    task_fixture(column, %{parent_id: goal.id})

    set(target, inserted_at: @created_on, program_id: program.id)
    set(program, inserted_at: @created_on)

    %{target: target, program: program, goal: goal}
  end

  defp set(%schema{id: id}, changes) do
    schema |> where(id: ^id) |> Repo.update_all(set: changes)
  end

  defp set_both(due, changes) do
    set(due.target, changes)
    set(due.program, changes)
  end

  # Straight into the table, past the changeset that refuses an unknown zone.
  defp put_zone(owner, zone) do
    Repo.insert!(%PushSettings{user_id: owner.id, time_zone: zone},
      on_conflict: {:replace, [:time_zone]},
      conflict_target: :user_id
    )
  end

  defp sweep(now) do
    :ok = perform_job(TargetStatusWorker, %{"now" => DateTime.to_iso8601(now)})
  end

  # The statuses the owner was told, oldest first.
  defp told(due) do
    %{
      target: told_at("/targets/#{due.target.id}"),
      program: told_at("/programs/#{due.program.id}")
    }
  end

  defp told_at(url_path) do
    Notification
    |> where(url_path: ^url_path)
    |> order_by(:id)
    |> Repo.all()
    |> Enum.map(& &1.metadata["status"])
  end

  defp both(value), do: %{target: value, program: value}

  defp recorded(due, field) do
    %{
      target: DeliveryTarget |> Repo.get!(due.target.id) |> Map.fetch!(field),
      program: Program |> Repo.get!(due.program.id) |> Map.fetch!(field)
    }
  end

  describe "the owner's day" do
    test "an owner in Auckland gets the change on their own day", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)

      sweep(@missed_in_auckland)

      assert told(due) == both(["missed"])
    end

    test "an owner in Vancouver does not get it a day early", ctx do
      put_zone(ctx.owner, @vancouver)
      due = due(ctx.owner)

      sweep(~U[2026-07-22 00:17:00Z])
      assert told(due) == both(["at_risk"])

      sweep(@missed_in_vancouver)
      assert told(due) == both(["at_risk", "missed"])
    end

    test "one minute before midnight is still the old day", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)

      sweep(~U[2026-07-21 11:59:00Z])

      assert told(due) == both(["at_risk"])
    end

    test "one minute after midnight is the new day", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)

      sweep(~U[2026-07-21 12:01:00Z])

      assert told(due) == both(["missed"])
    end

    test "midnight itself is the new day", ctx do
      put_zone(ctx.owner, @vancouver)
      due = due(ctx.owner)

      sweep(~U[2026-07-22 07:00:00Z])

      assert told(due) == both(["missed"])
    end

    test "one minute before midnight west of UTC is still the old day", ctx do
      put_zone(ctx.owner, @vancouver)
      due = due(ctx.owner)

      sweep(~U[2026-07-22 06:59:00Z])

      assert told(due) == both(["at_risk"])
    end

    test "two owners in different zones in one run each get their own answer", ctx do
      put_zone(ctx.owner, @auckland)
      auckland = due(ctx.owner)
      other = user_fixture()
      put_zone(other, @vancouver)
      vancouver = due(other)

      sweep(@missed_in_auckland)

      assert told(auckland) == both(["missed"])
      assert told(vancouver) == both(["at_risk"])
    end

    test "the change is stored in UTC with the zone and the date it was judged by", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)

      sweep(@missed_in_auckland)

      assert recorded(due, :status_changed_at) == both(@missed_in_auckland)
      assert recorded(due, :status_time_zone) == both(@auckland)
      assert recorded(due, :status_target_date) == both(@target_date)
    end

    test "the message is keyed by the UTC moment of the change", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)
      moment = DateTime.to_unix(@missed_in_auckland)

      sweep(@missed_in_auckland)

      keys = Notification |> order_by(:dedupe_key) |> select([n], n.dedupe_key) |> Repo.all()

      assert keys == [
               "program_status:#{due.program.id}:missed:#{moment}",
               "target_status:#{due.target.id}:missed:#{moment}"
             ]
    end
  end

  describe "the nights the clocks change" do
    # Auckland goes from UTC+12 to UTC+13 at 14:00 UTC on 2026-09-26.
    test "the spring change keeps the right day", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner, ~D[2026-09-27])

      sweep(~U[2026-09-27 10:59:00Z])
      assert told(due) == both(["at_risk"])

      sweep(~U[2026-09-27 11:01:00Z])
      assert told(due) == both(["at_risk", "missed"])
    end

    # Berlin goes from UTC+2 to UTC+1 at 01:00 UTC on 2026-10-25.
    test "the autumn change keeps the right day", ctx do
      put_zone(ctx.owner, @berlin)
      due = due(ctx.owner, ~D[2026-10-25])

      sweep(~U[2026-10-25 22:59:00Z])
      assert told(due) == both(["at_risk"])

      sweep(~U[2026-10-25 23:01:00Z])
      assert told(due) == both(["at_risk", "missed"])
    end

    # New York goes from UTC-4 to UTC-5 at 06:00 UTC on 2026-11-01.
    test "the autumn change west of UTC keeps the right day", ctx do
      put_zone(ctx.owner, @new_york)
      due = due(ctx.owner, ~D[2026-11-01])

      sweep(~U[2026-11-02 04:59:00Z])
      assert told(due) == both(["at_risk"])

      sweep(~U[2026-11-02 05:01:00Z])
      assert told(due) == both(["at_risk", "missed"])
    end
  end

  describe "an owner without a usable zone" do
    test "no stored zone uses UTC", ctx do
      due = due(ctx.owner)

      sweep(~U[2026-07-21 23:59:00Z])
      assert told(due) == both(["at_risk"])

      sweep(~U[2026-07-22 00:01:00Z])
      assert told(due) == both(["at_risk", "missed"])
      assert recorded(due, :status_time_zone) == both("Etc/UTC")
    end

    test "push settings with an empty zone use UTC", ctx do
      put_zone(ctx.owner, nil)
      due = due(ctx.owner)

      sweep(~U[2026-07-21 23:59:00Z])
      assert told(due) == both(["at_risk"])

      sweep(~U[2026-07-22 00:01:00Z])
      assert told(due) == both(["at_risk", "missed"])
    end

    test "an unknown zone falls back to UTC", ctx do
      put_zone(ctx.owner, "Mars/Olympus")
      due = due(ctx.owner)

      sweep(~U[2026-07-21 23:59:00Z])
      assert told(due) == both(["at_risk"])

      sweep(~U[2026-07-22 00:01:00Z])
      assert told(due) == both(["at_risk", "missed"])
      assert recorded(due, :status_time_zone) == both("Etc/UTC")
    end

    test "a blank zone name falls back to UTC", ctx do
      put_zone(ctx.owner, "")
      due = due(ctx.owner)

      sweep(~U[2026-07-22 00:01:00Z])

      assert told(due) == both(["missed"])
      assert recorded(due, :status_time_zone) == both("Etc/UTC")
    end

    test "the other owners are still handled after an unknown zone", ctx do
      put_zone(ctx.owner, "Mars/Olympus")
      mars = due(ctx.owner)
      other = user_fixture()
      put_zone(other, @auckland)
      auckland = due(other)

      sweep(@missed_in_auckland)

      assert told(mars) == both(["at_risk"])
      assert told(auckland) == both(["missed"])
    end

    test "the other owners are still handled", ctx do
      put_zone(ctx.owner, @tokyo)
      failing = due(ctx.owner)
      # A status the task schema cannot load, so reading this owner's goal raises.
      Repo.query!("UPDATE tasks SET status = 'lost' WHERE id = $1", [failing.goal.id])

      other = user_fixture()
      put_zone(other, @auckland)
      auckland = due(other)

      log = capture_log(fn -> sweep(@missed_in_auckland) end)

      assert told(failing) == both([])
      assert told(auckland) == both(["missed"])
      assert log =~ "target status sweep failed for owner #{ctx.owner.id}"
      refute log =~ @tokyo
    end
  end

  describe "reading the zones" do
    defp zone_queries do
      receive do
        {:telemetry_event, _event, _measurements, %{source: "user_push_settings", query: query}} ->
          [query | zone_queries()]

        {:telemetry_event, _event, _measurements, _metadata} ->
          zone_queries()
      after
        0 -> []
      end
    end

    # On track, so no message is sent and the sweep is the only reader.
    defp sweep_for_owners(count) do
      for _ <- 1..count do
        owner = user_fixture()
        put_zone(owner, @auckland)
        due(owner)
      end

      attach_telemetry([:kanban, :repo, :query])
      sweep(~U[2026-06-05 00:17:00Z])
      zone_queries()
    end

    test "one owner takes one query for targets and one for programs" do
      assert length(sweep_for_owners(1)) == 2
    end

    test "many owners take no more queries than one" do
      assert length(sweep_for_owners(5)) == 2
    end

    test "only the zone is read from the settings" do
      [query | _] = sweep_for_owners(1)

      assert query =~ ~r/^SELECT \w+\."user_id", \w+\."time_zone" FROM/
    end
  end

  describe "a change of zone sends nothing twice" do
    test "going west after a miss, when the date is today again", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)
      sweep(@missed_in_auckland)

      put_zone(ctx.owner, @vancouver)
      sweep(~U[2026-07-21 13:17:00Z])
      assert told(due) == both(["missed"])
      assert recorded(due, :last_notified_status) == both("missed")
      assert recorded(due, :status_time_zone) == both(@auckland)

      sweep(@missed_in_vancouver)
      assert told(due) == both(["missed"])
      assert recorded(due, :status_time_zone) == both(@vancouver)
      assert recorded(due, :status_changed_at) == both(@missed_in_auckland)
    end

    test "the first run after a miss recorded before zones were used", ctx do
      due = due(ctx.owner)
      sweep(~U[2026-07-22 00:17:00Z])
      set_both(due, status_time_zone: nil, status_target_date: nil)

      put_zone(ctx.owner, @vancouver)
      sweep(~U[2026-07-22 01:17:00Z])
      sweep(@missed_in_vancouver)

      assert told(due) == both(["missed"])
      assert recorded(due, :status_time_zone) == both(@vancouver)
      assert recorded(due, :status_target_date) == both(@target_date)
    end

    test "going west after at_risk, when it is on track there until tomorrow", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)
      sweep(~U[2026-06-08 12:17:00Z])
      assert told(due) == both(["at_risk"])

      put_zone(ctx.owner, @berlin)
      sweep(~U[2026-06-08 13:17:00Z])
      assert recorded(due, :last_notified_status) == both("at_risk")

      sweep(~U[2026-06-08 22:17:00Z])
      assert told(due) == both(["at_risk"])
      assert recorded(due, :status_time_zone) == both(@berlin)
    end

    test "going east after at_risk, when the target started a day later there", ctx do
      put_zone(ctx.owner, @new_york)
      due = due(ctx.owner)
      sweep(~U[2026-06-08 04:17:00Z])
      assert told(due) == both(["at_risk"])

      put_zone(ctx.owner, @auckland)
      sweep(~U[2026-06-08 05:17:00Z])
      assert recorded(due, :last_notified_status) == both("at_risk")

      sweep(~U[2026-06-08 12:17:00Z])
      assert told(due) == both(["at_risk"])
    end

    test "several changes of zone in a row", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)
      sweep(@missed_in_auckland)

      put_zone(ctx.owner, @vancouver)
      sweep(~U[2026-07-21 13:17:00Z])
      put_zone(ctx.owner, @tokyo)
      sweep(~U[2026-07-21 14:17:00Z])
      sweep(~U[2026-07-21 15:17:00Z])
      put_zone(ctx.owner, @vancouver)
      sweep(~U[2026-07-21 16:17:00Z])
      sweep(@missed_in_vancouver)

      assert told(due) == both(["missed"])
    end

    test "after the date moved and was still missed", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner, ~D[2026-07-18])
      sweep(~U[2026-07-20 12:17:00Z])
      set_both(due, target_date: ~D[2026-07-20])
      sweep(~U[2026-07-20 13:17:00Z])
      assert recorded(due, :status_target_date) == both(~D[2026-07-20])

      put_zone(ctx.owner, @vancouver)
      sweep(~U[2026-07-20 14:17:00Z])

      assert told(due) == both(["missed"])
    end

    test "a zone that was taken away again", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)
      sweep(@missed_in_auckland)

      put_zone(ctx.owner, nil)
      sweep(~U[2026-07-21 13:17:00Z])
      sweep(~U[2026-07-22 00:17:00Z])

      assert told(due) == both(["missed"])
    end
  end

  describe "a real change after a change of zone" do
    test "a worse status is told at once", ctx do
      put_zone(ctx.owner, @vancouver)
      due = due(ctx.owner)
      sweep(~U[2026-07-21 11:17:00Z])

      put_zone(ctx.owner, @auckland)
      sweep(@missed_in_auckland)

      assert told(due) == both(["at_risk", "missed"])
    end

    test "a new target date is a new promise, so its slip is told", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner, ~D[2026-07-19])
      sweep(~U[2026-07-20 12:17:00Z])

      # Already missed in Auckland, where it is the 21st, and due today in
      # Vancouver, where the owner is now.
      put_zone(ctx.owner, @vancouver)
      set_both(due, target_date: ~D[2026-07-20])
      sweep(~U[2026-07-20 13:17:00Z])
      assert told(due) == both(["missed", "at_risk"])

      sweep(~U[2026-07-21 07:17:00Z])
      assert told(due) == both(["missed", "at_risk", "missed"])
    end

    test "finished work is recorded, so reopening it is told", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)
      sweep(@missed_in_auckland)

      put_zone(ctx.owner, @vancouver)
      set(due.goal, status: :completed)
      sweep(~U[2026-07-21 13:17:00Z])
      assert recorded(due, :last_notified_status) == both("complete")
      assert told(due) == both(["missed"])

      set(due.goal, status: :open)
      sweep(@missed_in_vancouver)
      assert told(due) == both(["missed", "missed"])
    end

    test "a better forecast is recorded, so a later slip is told", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)
      sweep(~U[2026-06-08 12:17:00Z])
      assert told(due) == both(["at_risk"])

      put_zone(ctx.owner, @berlin)
      target_forecast_fixture(due.target, ~D[2026-07-01])
      program_forecast_fixture(due.program, ~D[2026-07-01])
      sweep(~U[2026-06-08 13:17:00Z])
      assert recorded(due, :last_notified_status) == both("on_track")

      Repo.delete_all(TargetForecast)
      Repo.delete_all(ProgramForecast)
      sweep(~U[2026-06-08 22:17:00Z])
      assert told(due) == both(["at_risk", "at_risk"])
    end

    test "one held target does not hold the owner's next one", ctx do
      put_zone(ctx.owner, @auckland)
      held = due(ctx.owner)
      sweep(@missed_in_auckland)

      put_zone(ctx.owner, @vancouver)
      late = due(ctx.owner, ~D[2026-07-19])
      sweep(~U[2026-07-21 13:17:00Z])

      assert told(held) == both(["missed"])
      assert recorded(held, :last_notified_status) == both("missed")
      assert told(late) == both(["missed"])
    end

    test "a program emptied after a change of zone is recorded on track", ctx do
      put_zone(ctx.owner, @auckland)
      due = due(ctx.owner)
      sweep(@missed_in_auckland)

      put_zone(ctx.owner, @vancouver)
      set(due.target, program_id: nil)
      sweep(~U[2026-07-21 13:17:00Z])

      assert recorded(due, :last_notified_status).program == "on_track"
      assert told(due).program == ["missed"]
    end
  end
end
