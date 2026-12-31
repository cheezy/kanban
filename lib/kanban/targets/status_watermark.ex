defmodule Kanban.Targets.StatusWatermark do
  @moduledoc """
  The target-status sweeper's watermark: the last delivery status
  `Kanban.Notifications.TargetStatusWorker` observed for each target, so a
  change is noticed (and its owner notified) once.

  The watermark is not a status source. Every read path keeps deriving a
  target's status with `Kanban.Targets.list_targets_with_status/2`; only the
  sweeper reads `last_notified_status`.

  ## When the owner's time zone changes

  A status is worked out in its owner's time zone, so a change of zone alone can
  lift one: a target missed in Auckland is not missed yet in Vancouver, where it
  is still the day before. It would then slip again hours later, and the owner
  would be told twice about one slip. So the watermark also holds the zone
  (`status_time_zone`, empty for UTC) and the target date (`status_target_date`)
  its status was worked out with:

    * `zone_to_recheck/3` names the zone to work the status out in once more,
      when a status got better, the zone is another one and the target date is
      the same;
    * `still_stands?/2` says whether the recorded alert still holds there. If it
      does, only the zone moved, and the sweeper leaves the watermark alone. If
      it does not, the work changed, and the new status is recorded;
    * `confirm?/2` and `confirm_observed_status/2` move an alert to the owner's
      zone and the current target date once the status is the same there.

  A target date that moved is a new promise, so a status that changes with it is
  always recorded. The rule can only fire after a change of zone: with the zone
  unchanged there is nothing to recheck.

  Exposed through the `Kanban.Targets` facade via `defdelegate` for
  `list_active_target_owners/0`, `record_observed_status/3` and
  `confirm_observed_status/2`.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.User
  alias Kanban.Programs.Program
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.Status
  alias Kanban.Targets.TargetTelemetry

  @alert_statuses [:at_risk, :missed]

  # How bad each stored status is. A complete target is finished in every time
  # zone, so a move into or out of :complete is never a change of zone.
  @severity %{"on_track" => 0, "at_risk" => 1, "missed" => 2}

  @utc "Etc/UTC"

  @doc """
  Decides what the sweeper does when a target's derived status is `current`
  and its watermark is `previous`:

    * `:unchanged` — the status is the one already recorded;
    * `:notify` — the status moved into `:at_risk` or `:missed`, including
      the first observation and a move between those two;
    * `:record` — any other move (into `:on_track` or `:complete`), recorded
      silently so a later slip notifies again. A first observation of a
      healthy target is recorded silently too, so existing targets do not all
      notify on the first run.
  """
  @spec transition(String.t() | nil, Status.status()) :: :unchanged | :notify | :record
  def transition(previous, current) when is_atom(current) do
    cond do
      Atom.to_string(current) == previous -> :unchanged
      current in @alert_statuses -> :notify
      true -> :record
    end
  end

  @doc """
  The time zone to work `record`'s status out in once more, before the better
  status `current`, worked out in `zone`, is believed. It is the zone the recorded
  status was worked out in. Returns `nil` when there is nothing to recheck: the
  status is no better, the zone is the same, or the target date moved.
  """
  @spec zone_to_recheck(DeliveryTarget.t() | Program.t(), Status.status(), String.t()) ::
          String.t() | nil
  def zone_to_recheck(record, current, zone) do
    recorded_in = recorded_zone(record)

    if recorded_in != zone and same_target_date?(record) and better?(current, record),
      do: recorded_in,
      else: nil
  end

  @doc """
  Whether the status recorded on `record` still holds, given `status`, its
  status now in the zone `zone_to_recheck/3` returned. A worse one counts too.
  """
  @spec still_stands?(DeliveryTarget.t() | Program.t(), Status.status()) :: boolean()
  def still_stands?(record, status), do: not better?(status, record)

  @doc """
  Whether an unchanged status still has to be confirmed with
  `confirm_observed_status/2`: it is an alert, recorded in another zone than
  `zone` or for another target date.
  """
  @spec confirm?(DeliveryTarget.t() | Program.t(), String.t()) :: boolean()
  def confirm?(record, zone) do
    record.last_notified_status in Enum.map(@alert_statuses, &Atom.to_string/1) and
      (recorded_zone(record) != zone or record.status_target_date != record.target_date)
  end

  @doc """
  The four watermark fields for `status`, worked out for `record` at
  `observed_at`, a moment in its owner's time zone. The moment itself is given in
  UTC, so no local time reaches the database or a message.
  """
  @spec watermark(DeliveryTarget.t() | Program.t(), Status.status(), DateTime.t()) :: map()
  def watermark(record, status, %DateTime{} = observed_at) do
    %{
      last_notified_status: Atom.to_string(status),
      status_changed_at: observed_at |> DateTime.shift_zone!(@utc) |> DateTime.truncate(:second),
      status_time_zone: observed_at.time_zone,
      status_target_date: record.target_date
    }
  end

  defp better?(status, record) do
    with {:ok, now} <- Map.fetch(@severity, Atom.to_string(status)),
         {:ok, recorded} <- Map.fetch(@severity, record.last_notified_status) do
      now < recorded
    else
      :error -> false
    end
  end

  defp recorded_zone(record), do: record.status_time_zone || @utc

  # An alert recorded before the date was stored counts as the same date.
  defp same_target_date?(%{status_target_date: nil}), do: true
  defp same_target_date?(record), do: record.status_target_date == record.target_date

  @doc """
  Returns the owners of every active (unarchived) delivery target, ordered
  by id. Reads across all users without a scope, so it is for the sweeper
  only.
  """
  @spec list_active_target_owners() :: [User.t()]
  def list_active_target_owners do
    owner_ids =
      from dt in DeliveryTarget,
        where: is_nil(dt.archived_at) and not is_nil(dt.owner_id),
        select: dt.owner_id

    User
    |> where([u], u.id in subquery(owner_ids))
    |> order_by([u], asc: u.id)
    |> Repo.all()
  end

  @doc """
  Records `status` as `target`'s watermark, changed at `observed_at`, the moment
  the status was worked out at in its owner's time zone. The moment is stored in
  UTC, beside that zone and the target date.

  The write only lands if the stored watermark still equals the one on
  `target`, so when two sweeps overlap only one of them records (and
  notifies about) a given change; the other gets `{:error, :stale}`.
  """
  @spec record_observed_status(DeliveryTarget.t(), Status.status(), DateTime.t()) ::
          {:ok, DeliveryTarget.t()} | {:error, :stale | Ecto.Changeset.t()}
  def record_observed_status(%DeliveryTarget{} = target, status, %DateTime{} = observed_at)
      when is_atom(status) do
    target
    |> DeliveryTarget.status_changeset(watermark(target, status, observed_at))
    |> Ecto.Changeset.apply_action(:update)
    |> case do
      {:ok, updated} ->
        target
        |> compare_and_set(updated)
        |> TargetTelemetry.status_changed(target.last_notified_status)

      {:error, _changeset} = error ->
        error
    end
  end

  @doc """
  Records that `target`'s watermark also holds at `observed_at`, in that moment's
  time zone and for the current target date. The status and when it changed stay
  as they are, and nothing is emitted: the status did not change. Returns
  `{:error, :stale}` when the stored status is no longer the one on `target`.
  """
  @spec confirm_observed_status(DeliveryTarget.t(), DateTime.t()) :: :ok | {:error, :stale}
  def confirm_observed_status(%DeliveryTarget{} = target, %DateTime{} = observed_at) do
    DeliveryTarget
    |> where([dt], dt.id == ^target.id)
    |> where_watermark(target.last_notified_status)
    |> Repo.update_all(
      set: [status_time_zone: observed_at.time_zone, status_target_date: target.target_date]
    )
    |> case do
      {1, _} -> :ok
      {0, _} -> {:error, :stale}
    end
  end

  # update_all also leaves updated_at alone: this is not an edit of the target.
  defp compare_and_set(%DeliveryTarget{id: id, last_notified_status: previous}, updated) do
    DeliveryTarget
    |> where([dt], dt.id == ^id)
    |> where_watermark(previous)
    |> select([dt], dt)
    |> Repo.update_all(
      set: [
        last_notified_status: updated.last_notified_status,
        status_changed_at: updated.status_changed_at,
        status_time_zone: updated.status_time_zone,
        status_target_date: updated.status_target_date
      ]
    )
    |> case do
      {1, [recorded]} -> {:ok, recorded}
      {0, _} -> {:error, :stale}
    end
  end

  defp where_watermark(query, nil), do: where(query, [dt], is_nil(dt.last_notified_status))

  defp where_watermark(query, previous),
    do: where(query, [dt], dt.last_notified_status == ^previous)
end
