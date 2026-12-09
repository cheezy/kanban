defmodule Kanban.LegalHolds.Releases do
  @moduledoc """
  Applies a legal hold's release once its request's 7 days are up
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §6.6, §12.3; D10), for
  `Kanban.Retention.PurgeWorker`, which calls it before any other step, so
  the same run applies retention to what is no longer held.

  Each release is its own transaction. It locks the hold and then its open
  request, re-checks that the hold is still active and the request still
  open and due (so two overlapping runs apply it once, and a request
  cancelled in between is left alone), then sets the hold's `released_at`
  before the request's `applied_at`, as the database guards require,
  records `legal_hold_released` (`organization_id`, `hold_id`,
  `release_request_id`, `scope_type`, `scope_id`, no actor) and queues the
  took-effect email (`:release_applied`) to every enabled org-admin, with
  ids only in its args. Any failure, a lost audit row included, rolls all of
  it back, so a release never happens half-done or silently, and no email
  describes one that did not happen; the next night tries again.
  `[:kanban, :legal_hold, :released]` is emitted after the commit.

  Only an open request counts: not cancelled and not yet applied. A request
  cancelled and then re-requested applies on the new request's date.
  Nothing here names the matter, the reason or a release note.
  """

  import Ecto.Query, warn: false

  alias Kanban.AuditLog
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.ReleaseRequest
  alias Kanban.Notifications
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit

  @doc """
  The ids of the active holds whose open release request is due at `now`
  (its `effective_at` at or before `now`), ordered by id.
  """
  @spec list_due(DateTime.t()) :: [pos_integer()]
  def list_due(%DateTime{} = now) do
    now = DateTime.truncate(now, :second)

    from(h in LegalHold,
      join: r in ReleaseRequest,
      on: r.legal_hold_id == h.id,
      where: is_nil(h.released_at),
      where: is_nil(r.cancelled_at) and is_nil(r.applied_at),
      where: r.effective_at <= ^now,
      distinct: true,
      order_by: h.id,
      select: h.id
    )
    |> Repo.all()
  end

  @doc """
  Releases hold `hold_id` when, under the lock, it is active and its open
  request is due at `now`, in one transaction. Returns `{:ok, :applied}`,
  `{:ok, :not_due}` when there is nothing to apply, or `{:error, reason}`
  with nothing written or emailed. A database refusal raises, rolling it all
  back, for the caller to name the step.
  """
  @spec apply_due(pos_integer(), DateTime.t()) ::
          {:ok, :applied | :not_due} | {:error, term()}
  def apply_due(hold_id, %DateTime{} = now) when is_integer(hold_id) do
    now = DateTime.truncate(now, :second)

    # Telemetry waits until the transaction commits.
    AfterCommit.after_commit(fn ->
      Repo.transact(fn ->
        with %LegalHold{released_at: nil} = hold <- locked_hold(hold_id),
             %ReleaseRequest{} = request <- locked_due_request(hold, now) do
          release(hold, request, now)
        else
          _nothing_due -> {:ok, :not_due}
        end
      end)
    end)
  end

  defp locked_hold(hold_id) do
    from(h in LegalHold, where: h.id == ^hold_id, lock: "FOR UPDATE")
    |> Repo.one()
  end

  defp locked_due_request(hold, now) do
    from(r in ReleaseRequest,
      where: r.legal_hold_id == ^hold.id,
      where: is_nil(r.cancelled_at) and is_nil(r.applied_at),
      where: r.effective_at <= ^now,
      lock: "FOR UPDATE"
    )
    |> Repo.one()
  end

  # released_at first: the request guard needs the hold already released, and
  # the hold guard needs the request still open.
  defp release(hold, request, at) do
    with {:ok, released} <- hold |> Ecto.Changeset.change(released_at: at) |> Repo.update(),
         {:ok, applied} <- request |> Ecto.Changeset.change(applied_at: at) |> Repo.update(),
         :ok <-
           Notifications.enqueue_legal_hold_email(:release_applied, hold.organization_id, nil, %{
             hold_id: hold.id,
             release_request_id: applied.id
           }),
         :ok <- record_released(released, applied) do
      {:ok, :applied}
    end
  end

  # Stride applies it, so the event has no actor. A lost audit row rolls the
  # whole release back: a release never takes effect without its record.
  defp record_released(hold, request) do
    case AuditLog.record_event(:legal_hold_released,
           organization_id: hold.organization_id,
           hold_id: hold.id,
           release_request_id: request.id,
           scope_type: Atom.to_string(hold.scope_type),
           scope_id: hold.scope_id
         ) do
      :ok -> defer_released_telemetry(hold)
      :error -> {:error, :audit_event_not_recorded}
    end
  end

  defp defer_released_telemetry(hold) do
    duration_days = max(DateTime.diff(hold.released_at, hold.placed_at, :day), 0)
    scope_type = hold.scope_type

    AfterCommit.defer(fn ->
      Kanban.Telemetry.emit(
        [:kanban, :legal_hold, :released],
        %{count: 1, duration_days: duration_days},
        %{scope_type: scope_type}
      )
    end)

    :ok
  end
end
