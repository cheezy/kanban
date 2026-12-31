defmodule Kanban.Notifications.TargetStatusWorker do
  @moduledoc """
  Cron sweeper that tells a delivery target's owner when the target becomes
  at risk or misses its date (`Oban.Plugins.Cron`, hourly at minute 17), and
  a program's owner the same about the program.

  For each owner of an active target it derives the status of their targets
  through `Kanban.Targets.list_targets_with_status/2` under the owner's own
  scope, the same path the boards strip uses, so goals on boards the owner
  cannot see never feed the status. It then compares each status with the
  target's watermark (`Kanban.Targets.StatusWatermark`):

    * a move into `:at_risk` or `:missed` (including the first observation)
      is recorded and the owner is notified;
    * a move into `:on_track` or `:complete` is recorded silently, so a later
      slip notifies again;
    * an unchanged status sends nothing, so re-running a sweep is harmless.

  ## The owner's day

  A status is judged on its owner's day: at the sweep's moment in the time zone
  of their push settings (`user_push_settings.time_zone`), or in UTC when they
  have none or it is not a known zone. The zones are read in one query for all
  owners of a kind, and nothing else is read from the settings
  (`Kanban.Notifications.PushSettingsStore.time_zones/1`). The boards strip and
  the apps use the zone of the browser or the device instead, so a badge can
  differ from the message while someone is away from the zone of their settings.

  A change of zone never sends the same slip twice. A move to a zone where the
  status is already worse, such as one where the day after the target date has
  begun, sends that status at the next sweep like any other. When a status got
  better instead, the watermark was recorded in another zone and the target date
  has not moved, the status is worked out once more in that zone. If the recorded
  alert still holds there, only the zone moved, and the watermark stays until the
  status is the same in the new zone, or until the work or the target date
  changes it. `Kanban.Targets.StatusWatermark` holds the rule.

  ## The estimate and the owners

  The estimate behind each status is the stored forecast's p50 date where one
  is current (`Kanban.Targets.ForecastEstimates`), else the lead-time estimate.
  `Kanban.Forecasts` computes that date over all of a target's or program's
  member goals, including goals on boards the owner cannot see: one forecast
  date per subject for every viewer, by product decision. So hidden goals can
  move the estimate and the at-risk status, while the progress counts stay
  the owner's own. A new or recomputed forecast can itself move a status, and
  a move into `:at_risk` notifies like any other.

  Programs are swept the same way, after targets: each active program's
  owner has their programs' status derived through
  `Kanban.Programs.list_programs_with_status/2` under their own scope,
  compared with the program's own watermark (`Kanban.Programs.StatusWatermark`)
  and notified with `:program_status_changed`. Only the program's owner is
  told, never the owners of its member targets. An active program the owner
  owns but that the list leaves out, because none of its member targets has a
  goal the owner can see, has no goals to measure, so it is observed as
  `:on_track`, the status `Kanban.Targets.Status.derive/4` gives a program
  with no goals. That records silently, so its watermark never stays frozen
  at an old alert and a slip after its targets come back notifies again.

  The watermark is recorded before notifying, with a compare-and-set, so two
  overlapping sweeps notify about a change once. A notification that fails
  after its change was recorded is logged and not retried.

  While paid plans are enforced, an owner without paid access is skipped
  before any status work, and their watermark is left alone, so joining an
  Organization later notifies on the first sweep after.

  After the status work, the sweep enqueues a forecast recompute for every
  active target and program (`Kanban.Forecasts.Worker.enqueue_all_active/0`),
  the backstop that keeps stored forecasts at most about an hour stale. It is
  a bulk insert only, never a recompute, and a failure in it is logged so it
  never fails the sweep. The status above is derived before those recomputes
  run, so it reads the previous hour's forecasts; that lag is accepted.
  """

  # A sweep that fails is simply re-run by the next cron tick.
  use Oban.Worker, queue: :notifications, max_attempts: 1

  alias Kanban.Accounts.Scope
  alias Kanban.Forecasts
  alias Kanban.Notifications.Events
  alias Kanban.Notifications.PushSettingsStore
  alias Kanban.Plans
  alias Kanban.Programs
  alias Kanban.Targets
  alias Kanban.Targets.StatusWatermark
  alias Kanban.Timezone

  require Logger

  @utc "Etc/UTC"

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    now = sweep_time(args)

    notified = sweep(:target, now) + sweep(:program, now)

    log_sweep(notified)
    enqueue_forecasts()
    :ok
  end

  defp enqueue_forecasts do
    Forecasts.Worker.enqueue_all_active()
  rescue
    exception ->
      Logger.warning("forecast sweep enqueue failed: #{inspect(exception.__struct__)}")
      0
  end

  defp sweep(kind, now) do
    owners = list_owners(kind)
    zones = owners |> Enum.map(& &1.id) |> PushSettingsStore.time_zones()

    owners
    |> Enum.map(&sweep_owner(kind, &1, Map.get(zones, &1.id, @utc), now))
    |> Enum.sum()
  end

  defp list_owners(:target), do: Targets.list_active_target_owners()
  defp list_owners(:program), do: Programs.list_active_program_owners()

  # Judged at the sweep's moment on the owner's own clock. Returns how many
  # notifications were sent.
  defp sweep_owner(kind, owner, zone, now) do
    if Plans.user_unlocked?(owner) do
      local_now = Timezone.local_time(now, zone)
      observed = observe_owned(kind, owner, local_now)
      held = held_ids(kind, Scope.for_user(owner), observed, local_now.time_zone, now)

      observed
      |> Enum.reject(fn {record, _status} -> record.id in held end)
      |> Enum.count(&(observe(kind, &1, local_now) == :notified))
    else
      0
    end
  rescue
    exception ->
      Logger.warning(
        "#{kind} status sweep failed for owner #{owner.id}: #{inspect(exception.__struct__)}"
      )

      0
  end

  # One status computation per owner (it is N+1 per target), keeping only the
  # records this owner owns: the scoped list also holds other owners' targets
  # and programs the owner can see.
  defp observe_owned(kind, owner, local_now) do
    owner
    |> Scope.for_user()
    |> list_with_status(kind, local_now)
    |> Enum.map(&{Map.fetch!(&1, kind), &1.status})
    |> Enum.filter(fn {record, _status} -> record.owner_id == owner.id end)
    |> with_unlisted(kind, owner)
  end

  # The owner's active programs the scoped list left out, observed as having
  # no goals (:on_track). Targets need no counterpart: a target with no
  # visible goal is not swept, and its watermark is the targets' concern.
  defp with_unlisted(observed, :program, owner) do
    listed_ids = Enum.map(observed, fn {program, _status} -> program.id end)

    unlisted =
      owner
      |> Programs.list_active_programs_owned_by(listed_ids)
      |> Enum.map(&{&1, :on_track})

    observed ++ unlisted
  end

  defp with_unlisted(observed, :target, _owner), do: observed

  # The ids of the records whose status got better only because the owner's zone
  # is no longer the one their watermark was recorded in. Each sweep loads the
  # list once more for each such zone, for as long as a better status is held,
  # and not at all when no status got better in another zone.
  defp held_ids(kind, scope, observed, zone, now) do
    observed
    |> Enum.group_by(
      fn {record, status} -> StatusWatermark.zone_to_recheck(record, status, zone) end,
      fn {record, _status} -> record end
    )
    |> Map.delete(nil)
    |> Enum.flat_map(fn {recorded_zone, records} ->
      held_in_zone(kind, scope, records, Timezone.local_time(now, recorded_zone))
    end)
  end

  # A program the scoped list leaves out has no goals to measure: :on_track.
  defp held_in_zone(kind, scope, records, recorded_now) do
    statuses =
      scope
      |> list_with_status(kind, recorded_now)
      |> Map.new(&{Map.fetch!(&1, kind).id, &1.status})

    for record <- records,
        StatusWatermark.still_stands?(record, Map.get(statuses, record.id, :on_track)),
        do: record.id
  end

  defp list_with_status(scope, :target, now), do: Targets.list_targets_with_status(scope, now)
  defp list_with_status(scope, :program, now), do: Programs.list_programs_with_status(scope, now)

  # Programs share the targets' transition rules. `local_now` is the sweep's
  # moment in the owner's zone; recording it stores the moment in UTC.
  defp observe(kind, {record, status}, local_now) do
    case StatusWatermark.transition(record.last_notified_status, status) do
      :unchanged -> confirm(kind, record, local_now)
      action -> record(kind, record, status, local_now, action)
    end
  end

  defp confirm(kind, record, local_now) do
    if StatusWatermark.confirm?(record, local_now.time_zone),
      do: confirm_observed_status(kind, record, local_now),
      else: :ok
  end

  defp record(kind, record, status, local_now, action) do
    case record_observed_status(kind, record, status, local_now) do
      {:ok, recorded} when action == :notify ->
        notify(kind, recorded, status)
        :notified

      _recorded_or_stale ->
        :ok
    end
  end

  defp record_observed_status(:target, target, status, local_now),
    do: Targets.record_observed_status(target, status, local_now)

  defp record_observed_status(:program, program, status, local_now),
    do: Programs.record_observed_status(program, status, local_now)

  defp confirm_observed_status(:target, target, local_now),
    do: Targets.confirm_observed_status(target, local_now)

  defp confirm_observed_status(:program, program, local_now),
    do: Programs.confirm_observed_status(program, local_now)

  defp notify(:target, target, status),
    do: Events.target_status_changed(target, status, target.status_changed_at)

  defp notify(:program, program, status),
    do: Events.program_status_changed(program, status, program.status_changed_at)

  # "now" (ISO 8601) is a test seam; cron jobs carry empty args.
  defp sweep_time(%{"now" => iso}) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, datetime, _offset} -> DateTime.truncate(datetime, :second)
      _error -> utc_now()
    end
  end

  defp sweep_time(_args), do: utc_now()

  defp utc_now do
    DateTime.utc_now()
    |> DateTime.truncate(:second)
  end

  defp log_sweep(0), do: :ok
  defp log_sweep(count), do: Logger.info("status sweep: #{count} notification(s)")
end
