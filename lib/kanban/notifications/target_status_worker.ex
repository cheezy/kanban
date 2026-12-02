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
    * an unchanged status does nothing, so re-running a sweep is harmless.

  The estimate behind each status is the stored forecast's p85 date where one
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

  Status is derived against UTC: no user timezone is stored, while the boards
  strip uses the viewer's browser timezone. When the owner's local day differs
  from the UTC day, a notification can arrive some hours before or after the
  badge they see changes.
  """

  # A sweep that fails is simply re-run by the next cron tick.
  use Oban.Worker, queue: :notifications, max_attempts: 1

  alias Kanban.Accounts.Scope
  alias Kanban.Forecasts
  alias Kanban.Notifications.Events
  alias Kanban.Plans
  alias Kanban.Programs
  alias Kanban.Targets
  alias Kanban.Targets.StatusWatermark

  require Logger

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
    kind
    |> list_owners()
    |> Enum.map(&sweep_owner(kind, &1, now))
    |> Enum.sum()
  end

  defp list_owners(:target), do: Targets.list_active_target_owners()
  defp list_owners(:program), do: Programs.list_active_program_owners()

  # One status computation per owner (it is N+1 per target), keeping only the
  # records this owner owns: the scoped list also holds other owners' targets
  # and programs the owner can see. Returns how many notifications were sent.
  defp sweep_owner(kind, owner, now) do
    if Plans.user_unlocked?(owner) do
      owner
      |> Scope.for_user()
      |> list_with_status(kind, now)
      |> Enum.map(&{Map.fetch!(&1, kind), &1.status})
      |> Enum.filter(fn {record, _status} -> record.owner_id == owner.id end)
      |> with_unlisted(kind, owner)
      |> Enum.count(&(observe(kind, &1, now) == :notified))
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

  defp list_with_status(scope, :target, now), do: Targets.list_targets_with_status(scope, now)
  defp list_with_status(scope, :program, now), do: Programs.list_programs_with_status(scope, now)

  # Programs share the targets' transition rules.
  defp observe(kind, {record, status}, now) do
    case StatusWatermark.transition(record.last_notified_status, status) do
      :unchanged -> :ok
      action -> record(kind, record, status, now, action)
    end
  end

  defp record(kind, record, status, now, action) do
    case record_observed_status(kind, record, status, now) do
      {:ok, recorded} when action == :notify ->
        notify(kind, recorded, status)
        :notified

      _recorded_or_stale ->
        :ok
    end
  end

  defp record_observed_status(:target, target, status, now),
    do: Targets.record_observed_status(target, status, now)

  defp record_observed_status(:program, program, status, now),
    do: Programs.record_observed_status(program, status, now)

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
