defmodule Kanban.Targets.StatusWatermarkTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.Programs.Program
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.StatusWatermark

  @observed ~U[2026-06-09 10:30:45Z]

  describe "transition/2" do
    test "notifies on a move into at_risk or missed, including the first observation" do
      assert StatusWatermark.transition(nil, :at_risk) == :notify
      assert StatusWatermark.transition(nil, :missed) == :notify
      assert StatusWatermark.transition("on_track", :at_risk) == :notify
      assert StatusWatermark.transition("at_risk", :missed) == :notify
      assert StatusWatermark.transition("missed", :at_risk) == :notify
      assert StatusWatermark.transition("complete", :missed) == :notify
    end

    test "does nothing when the status is the one recorded" do
      for status <- [:on_track, :at_risk, :missed, :complete] do
        assert status |> Atom.to_string() |> StatusWatermark.transition(status) == :unchanged
      end
    end

    test "records a move into on_track or complete silently" do
      assert StatusWatermark.transition("at_risk", :on_track) == :record
      assert StatusWatermark.transition("missed", :complete) == :record
      assert StatusWatermark.transition(nil, :on_track) == :record
      assert StatusWatermark.transition(nil, :complete) == :record
    end
  end

  defp judged(status, zone, attrs \\ []) do
    struct!(
      %DeliveryTarget{
        target_date: ~D[2026-07-21],
        last_notified_status: status,
        status_time_zone: zone,
        status_target_date: ~D[2026-07-21]
      },
      attrs
    )
  end

  describe "zone_to_recheck/3" do
    test "is the recorded zone when a status got better in another zone" do
      missed = judged("missed", "Pacific/Auckland")
      at_risk = judged("at_risk", "Pacific/Auckland")

      assert StatusWatermark.zone_to_recheck(missed, :at_risk, "Etc/UTC") == "Pacific/Auckland"
      assert StatusWatermark.zone_to_recheck(missed, :on_track, "Etc/UTC") == "Pacific/Auckland"
      assert StatusWatermark.zone_to_recheck(at_risk, :on_track, "Etc/UTC") == "Pacific/Auckland"
    end

    test "is UTC when no zone was recorded" do
      missed = judged("missed", nil)

      assert StatusWatermark.zone_to_recheck(missed, :at_risk, "Europe/Berlin") == "Etc/UTC"
      assert StatusWatermark.zone_to_recheck(missed, :at_risk, "Etc/UTC") == nil
    end

    test "is nothing when the zone is the same" do
      missed = judged("missed", "Pacific/Auckland")

      assert StatusWatermark.zone_to_recheck(missed, :at_risk, "Pacific/Auckland") == nil
    end

    test "is nothing when the status is the same or worse" do
      at_risk = judged("at_risk", "Pacific/Auckland")

      assert StatusWatermark.zone_to_recheck(at_risk, :at_risk, "Etc/UTC") == nil
      assert StatusWatermark.zone_to_recheck(at_risk, :missed, "Etc/UTC") == nil
    end

    test "is nothing when the target date moved" do
      moved = judged("missed", "Pacific/Auckland", target_date: ~D[2026-08-21])

      assert StatusWatermark.zone_to_recheck(moved, :on_track, "Etc/UTC") == nil
    end

    test "counts a date that was never recorded as the same date" do
      old = judged("missed", nil, status_target_date: nil)

      assert StatusWatermark.zone_to_recheck(old, :at_risk, "America/Vancouver") == "Etc/UTC"
    end

    test "is nothing for a finished target or a first observation" do
      missed = judged("missed", "Pacific/Auckland")
      complete = judged("complete", "Pacific/Auckland")
      unseen = judged(nil, nil)

      assert StatusWatermark.zone_to_recheck(missed, :complete, "Etc/UTC") == nil
      assert StatusWatermark.zone_to_recheck(complete, :on_track, "Etc/UTC") == nil
      assert StatusWatermark.zone_to_recheck(unseen, :on_track, "Pacific/Auckland") == nil
    end

    test "works for a program" do
      program = %Program{
        target_date: ~D[2026-07-21],
        last_notified_status: "missed",
        status_time_zone: "Pacific/Auckland"
      }

      assert StatusWatermark.zone_to_recheck(program, :at_risk, "Etc/UTC") == "Pacific/Auckland"
    end
  end

  describe "still_stands?/2" do
    test "holds for the same or a worse status in the recorded zone" do
      at_risk = judged("at_risk", "Pacific/Auckland")

      assert StatusWatermark.still_stands?(at_risk, :at_risk)
      assert StatusWatermark.still_stands?(at_risk, :missed)
    end

    test "does not hold for a better status in the recorded zone" do
      at_risk = judged("at_risk", nil)
      missed = judged("missed", nil)

      refute StatusWatermark.still_stands?(at_risk, :on_track)
      refute StatusWatermark.still_stands?(missed, :at_risk)
    end
  end

  describe "confirm?/2" do
    test "is true for an alert recorded in another zone" do
      missed = judged("missed", "Pacific/Auckland")
      at_risk = judged("at_risk", nil)

      assert StatusWatermark.confirm?(missed, "Etc/UTC")
      assert StatusWatermark.confirm?(at_risk, "Pacific/Auckland")
    end

    test "is true for an alert recorded for another date, or for none" do
      moved = judged("missed", nil, status_target_date: ~D[2026-07-01])
      unknown = judged("missed", nil, status_target_date: nil)

      assert StatusWatermark.confirm?(moved, "Etc/UTC")
      assert StatusWatermark.confirm?(unknown, "Etc/UTC")
    end

    test "is false when the zone and the date are the recorded ones" do
      missed = judged("missed", "Asia/Tokyo")
      at_risk = judged("at_risk", nil)

      refute StatusWatermark.confirm?(missed, "Asia/Tokyo")
      refute StatusWatermark.confirm?(at_risk, "Etc/UTC")
    end

    test "is false for a status that is not an alert" do
      on_track = judged("on_track", "Asia/Tokyo")
      complete = judged("complete", "Asia/Tokyo")
      unseen = judged(nil, nil)

      refute StatusWatermark.confirm?(on_track, "Etc/UTC")
      refute StatusWatermark.confirm?(complete, "Etc/UTC")
      refute StatusWatermark.confirm?(unseen, "Asia/Tokyo")
    end
  end

  describe "list_active_target_owners/0" do
    test "lists each owner of an active target once, by id" do
      first = user_fixture()
      second = user_fixture()
      delivery_target_fixture(second)
      delivery_target_fixture(first)
      delivery_target_fixture(first)

      ids = Enum.map(Targets.list_active_target_owners(), & &1.id)

      assert ids == Enum.sort([first.id, second.id])
    end

    test "skips owners whose targets are all archived, and targets with no owner" do
      archived_owner = user_fixture()
      target = delivery_target_fixture(archived_owner)

      {:ok, _} =
        target
        |> DeliveryTarget.archive_changeset(%{archived_at: DateTime.utc_now()})
        |> Repo.update()

      {:ok, _ownerless} =
        %DeliveryTarget{}
        |> DeliveryTarget.changeset(%{name: "Nobody's", target_date: ~D[2026-12-31]})
        |> Repo.insert()

      assert Targets.list_active_target_owners() == []
    end
  end

  describe "record_observed_status/3" do
    setup do
      owner = user_fixture()
      %{owner: owner, target: delivery_target_fixture(owner)}
    end

    test "stores the status and when it changed, without touching updated_at", %{target: target} do
      assert {:ok, recorded} = Targets.record_observed_status(target, :at_risk, @observed)

      assert recorded.last_notified_status == "at_risk"
      assert recorded.status_changed_at == @observed
      assert recorded.updated_at == target.updated_at
      assert Repo.get!(DeliveryTarget, target.id).last_notified_status == "at_risk"
    end

    test "truncates the stamp to the second", %{target: target} do
      {:ok, recorded} =
        Targets.record_observed_status(target, :missed, ~U[2026-06-09 10:30:45.123456Z])

      assert recorded.status_changed_at == @observed
    end

    test "stores a local moment in UTC, with its zone and the target date", %{target: target} do
      local = DateTime.shift_zone!(@observed, "Pacific/Auckland")

      {:ok, recorded} = Targets.record_observed_status(target, :missed, local)

      assert recorded.status_changed_at == @observed
      assert recorded.status_time_zone == "Pacific/Auckland"
      assert recorded.status_target_date == target.target_date
    end

    test "keeps the zone out of an inspected target", %{target: target} do
      local = DateTime.shift_zone!(@observed, "Pacific/Auckland")

      {:ok, recorded} = Targets.record_observed_status(target, :missed, local)

      refute inspect(recorded) =~ "Auckland"
    end

    test "is stale when the stored watermark changed underneath", %{target: target} do
      {:ok, _} = Targets.record_observed_status(target, :at_risk, @observed)

      # `target` still carries the nil watermark it was loaded with.
      assert {:error, :stale} = Targets.record_observed_status(target, :missed, @observed)
      assert Repo.get!(DeliveryTarget, target.id).last_notified_status == "at_risk"
    end

    test "rejects an unknown status", %{target: target} do
      assert {:error, %Ecto.Changeset{}} =
               Targets.record_observed_status(target, :late, @observed)

      assert Repo.get!(DeliveryTarget, target.id).last_notified_status == nil
    end

    test "editing the target through the form cannot set the watermark", ctx do
      owner_scope = Scope.for_user(ctx.owner)

      {:ok, updated} =
        Targets.update_target(owner_scope, ctx.target, %{
          "name" => "Renamed",
          "last_notified_status" => "missed",
          "status_changed_at" => DateTime.to_iso8601(@observed),
          "status_time_zone" => "Asia/Tokyo",
          "status_target_date" => "2026-07-21"
        })

      assert updated.name == "Renamed"
      assert updated.last_notified_status == nil
      assert updated.status_changed_at == nil
      assert updated.status_time_zone == nil
      assert updated.status_target_date == nil
    end
  end

  describe "confirm_observed_status/2" do
    setup do
      target = user_fixture() |> delivery_target_fixture()
      {:ok, recorded} = Targets.record_observed_status(target, :missed, @observed)
      %{target: recorded, later: DateTime.shift_zone!(@observed, "Asia/Tokyo")}
    end

    test "stores the zone and the target date, and changes nothing else", ctx do
      moved = %{ctx.target | target_date: ~D[2026-06-01]}

      assert :ok = Targets.confirm_observed_status(moved, ctx.later)

      stored = Repo.get!(DeliveryTarget, ctx.target.id)
      assert stored.status_time_zone == "Asia/Tokyo"
      assert stored.status_target_date == ~D[2026-06-01]
      assert stored.last_notified_status == "missed"
      assert stored.status_changed_at == @observed
      assert stored.updated_at == ctx.target.updated_at
    end

    test "is stale when the stored status changed underneath", ctx do
      {:ok, _} = Targets.record_observed_status(ctx.target, :on_track, @observed)

      assert {:error, :stale} = Targets.confirm_observed_status(ctx.target, ctx.later)
      assert Repo.get!(DeliveryTarget, ctx.target.id).status_time_zone == "Etc/UTC"
    end

    test "emits no status change", ctx do
      attach_telemetry([:kanban, :target, :status_changed])

      assert :ok = Targets.confirm_observed_status(ctx.target, ctx.later)

      refute_received {:telemetry_event, _, _, _}
    end
  end

  describe "target.status_changed telemetry" do
    @status_changed [:kanban, :target, :status_changed]

    setup do
      attach_telemetry(@status_changed)
      %{target: user_fixture() |> delivery_target_fixture()}
    end

    test "a change emits from and to, starting from no status", %{target: target} do
      target_id = target.id

      {:ok, recorded} = Targets.record_observed_status(target, :at_risk, @observed)

      assert_receive {:telemetry_event, @status_changed, %{count: 1},
                      %{target_id: ^target_id, from_status: nil, to_status: :at_risk}}

      {:ok, _} = Targets.record_observed_status(recorded, :on_track, @observed)

      assert_receive {:telemetry_event, @status_changed, %{count: 1},
                      %{target_id: ^target_id, from_status: :at_risk, to_status: :on_track}}
    end

    test "unchanged status emits nothing", %{target: target} do
      {:ok, _} = Targets.record_observed_status(target, :at_risk, @observed)
      assert_receive {:telemetry_event, @status_changed, _, _}

      reloaded = Repo.get!(DeliveryTarget, target.id)
      assert {:ok, _} = Targets.record_observed_status(reloaded, :at_risk, @observed)

      refute_receive {:telemetry_event, @status_changed, _, _}
    end

    test "a stale or invalid write emits nothing", %{target: target} do
      {:ok, _} = Targets.record_observed_status(target, :at_risk, @observed)
      assert_receive {:telemetry_event, @status_changed, _, _}

      assert {:error, :stale} = Targets.record_observed_status(target, :missed, @observed)

      assert {:error, %Ecto.Changeset{}} =
               Targets.record_observed_status(target, :late, @observed)

      refute_receive {:telemetry_event, @status_changed, _, _}
    end
  end
end
