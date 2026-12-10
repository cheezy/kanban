defmodule Kanban.LegalHolds do
  @moduledoc """
  Legal holds: an org-admin places one on their Organization, a workspace or
  a board, and while it is active nothing on the boards it covers can be
  deleted (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §6, §9.4).

  The reads and writes that act for an org-admin take the scope first and
  re-read from the database that its user is an enabled org-admin, through
  `Kanban.LegalHolds.Access`; anyone else gets `{:error, :unauthorized}` and
  nothing is written. The internal checks (such as `held_board?/1` and
  `covering_hold_ids/1`) and `record_custodian_removed/1` take no scope. A
  scope, workspace, board or hold of another Organization is `:not_found`, as
  an unknown id is.

  ## Writes

    * `place_hold/2` takes the Organization row lock, checks the scope and
      counts the Organization's active holds under it, so two placements at
      once can't both pass the limit of 100. An Organization hold pauses
      audit retention unless the caller says otherwise; a workspace or board
      hold never can.
    * `request_release/3` always inserts a new request, effective 7 days on.
      At most one is open per hold, and a released hold takes none.
    * `cancel_release/2` sets `cancelled_at` and `cancelled_by_id` on the open
      request and clears nothing.

  The nightly retention job releases a hold when its request is due (`Releases`).
  Holds and requests are never deleted, and their matter, scope and audit
  pause never change.

  Each write is one `Repo.transact` holding the Organization row lock, and
  records its audit action and queues its email to every enabled org-admin
  (`Kanban.Notifications.LegalHoldAlerts`: `:hold_placed`,
  `:release_requested`, `:release_cancelled`) inside it, so a change that
  rolls back emails nobody; a job that cannot be queued rolls the change back. Telemetry waits for the commit
  (`Kanban.Telemetry.AfterCommit`), so a rolled-back placement emits nothing.
  Audit metadata and telemetry name a hold by its id and scope only, never
  its matter name, reason or a release note (§11.2). Nothing here logs.

  ## Reads

  `list_holds/1` never loads the reason; only `get_hold/2` decrypts it.
  `Kanban.LegalHolds.Coverage` works out which boards a hold covers from
  where they are now. `export_held_data/2` exports them (`HeldDataExport`).
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Changeset
  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.LegalHolds.Access
  alias Kanban.LegalHolds.AuditPause
  alias Kanban.LegalHolds.Coverage
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.Listing
  alias Kanban.LegalHolds.ReleaseEstimate
  alias Kanban.LegalHolds.ReleaseRequest
  alias Kanban.LegalHolds.Revisions
  alias Kanban.LegalHolds.Scopes
  alias Kanban.Notifications
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit

  @max_active_holds 100
  @release_wait_days 7

  @type listed :: %{
          hold: LegalHold.t(),
          pending_release: ReleaseRequest.t() | nil,
          board_count: non_neg_integer(),
          task_count: non_neg_integer(),
          scope_name: String.t() | nil,
          revision_count: non_neg_integer(),
          placed_by_email: String.t() | nil
        }

  @doc "How many active holds one Organization may have."
  @spec max_active_holds() :: pos_integer()
  def max_active_holds, do: @max_active_holds

  @doc """
  Places a hold for the scope's Organization. `attrs` carries `matter_name`,
  `reason`, `scope_type`, `scope_id` and, for an Organization hold only,
  `pauses_audit_retention` (default true there).

  Returns `{:ok, hold}`, `{:error, changeset}`, or `{:error, reason}` with
  `:unauthorized`, `:not_found` (a scope outside the Organization) or
  `:hold_limit_reached`.
  """
  @spec place_hold(Scope.t() | nil, map()) ::
          {:ok, LegalHold.t()}
          | {:error, Changeset.t() | :unauthorized | :not_found | :hold_limit_reached}
  def place_hold(scope, attrs) when is_map(attrs) do
    with {:ok, actor, organization_id} <- Access.authorize(scope) do
      in_transaction(fn -> insert_hold(actor, organization_id, attrs) end)
    end
  end

  # The attrs are validated only after the rights are read again under the
  # lock, so a caller revoked during the call gets :unauthorized whatever it
  # sent, as request_release/3 and cancel_release/2 do.
  defp insert_hold(actor, organization_id, attrs) do
    with :ok <- Access.authorize_locked(actor, organization_id),
         {:ok, changeset} <- hold_changeset(actor, organization_id, attrs),
         :ok <- check_scope(organization_id, changeset),
         :ok <- check_limit(organization_id),
         {:ok, hold} <- Repo.insert(changeset) do
      Revisions.keep_for_hold(organization_id, hold)
      announce_placed(actor, hold)
    end
  end

  defp announce_placed(actor, hold) do
    with :ok <- notify(:hold_placed, actor, hold, %{}) do
      record_placed(hold)
      {:ok, hold}
    end
  end

  @doc """
  Asks to release `hold_id`; the nightly job releases it 7 days on unless the
  request is cancelled first. `attrs` carries the `note`. Every call inserts a
  new request row.

  Returns `{:ok, request}`, `{:error, changeset}`, or `{:error, reason}` with
  `:unauthorized`, `:not_found`, `:released` or `:release_pending`.
  """
  @spec request_release(Scope.t() | nil, term(), map()) ::
          {:ok, ReleaseRequest.t()}
          | {:error, Changeset.t() | :unauthorized | :not_found | :released | :release_pending}
  def request_release(scope, hold_id, attrs) when is_map(attrs) do
    with {:ok, actor, organization_id} <- Access.authorize(scope) do
      in_transaction(fn -> insert_release_request(actor, organization_id, hold_id, attrs) end)
    end
  end

  defp insert_release_request(actor, organization_id, hold_id, attrs) do
    with :ok <- Access.authorize_locked(actor, organization_id),
         {:ok, hold} <- Access.fetch_hold(organization_id, hold_id, lock: true),
         :ok <- check_unreleased(hold),
         :ok <- check_no_open_request(hold),
         {:ok, request} <- insert_request(hold, actor, attrs) do
      announce_release_requested(actor, hold, request)
    end
  end

  defp announce_release_requested(actor, hold, request) do
    details = %{release_request_id: request.id, effective_at: request.effective_at}

    with :ok <- notify(:release_requested, actor, hold, details) do
      record_release_requested(actor, hold, request)
      {:ok, request}
    end
  end

  defp insert_request(hold, actor, attrs) do
    %ReleaseRequest{legal_hold_id: hold.id, requested_by_id: actor.id}
    |> ReleaseRequest.create_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Cancels `hold_id`'s open release request: sets `cancelled_at` and
  `cancelled_by_id`, and keeps the row and its note. The hold stays active.

  Returns `{:ok, request}` or `{:error, reason}` with `:unauthorized`,
  `:not_found` or `:no_pending_release`.
  """
  @spec cancel_release(Scope.t() | nil, term()) ::
          {:ok, ReleaseRequest.t()}
          | {:error, :unauthorized | :not_found | :no_pending_release}
  def cancel_release(scope, hold_id) do
    with {:ok, actor, organization_id} <- Access.authorize(scope) do
      in_transaction(fn -> cancel_open_request(actor, organization_id, hold_id) end)
    end
  end

  defp cancel_open_request(actor, organization_id, hold_id) do
    with :ok <- Access.authorize_locked(actor, organization_id),
         {:ok, hold} <- Access.fetch_hold(organization_id, hold_id, lock: true),
         {:ok, request} <- fetch_open_request(hold),
         cancelled = mark_cancelled(request, actor),
         :ok <- notify(:release_cancelled, actor, hold, %{release_request_id: cancelled.id}) do
      record_release_cancelled(actor, hold, cancelled)
      {:ok, cancelled}
    end
  end

  defp mark_cancelled(request, actor) do
    request
    |> Changeset.change(cancelled_at: DateTime.utc_now(:second), cancelled_by_id: actor.id)
    |> Repo.update!()
  end

  @doc """
  The Organization's holds: active ones first, newest first, each with its
  open release request if any, then released ones, most recently released
  first. Each carries the boards and tasks its scope covers now, the name of
  that scope, the revisions kept for it and the email of who placed it
  (`Kanban.LegalHolds.Listing`). The reason is never loaded.
  """
  @spec list_holds(Scope.t() | nil) :: {:ok, [listed()]} | {:error, :unauthorized}
  def list_holds(scope) do
    with {:ok, _actor, organization_id} <- Access.authorize(scope) do
      fields = LegalHold.__schema__(:fields) -- [:reason]

      holds =
        from(h in LegalHold,
          where: h.organization_id == ^organization_id,
          order_by: [desc_nulls_first: h.released_at, desc: h.placed_at, desc: h.id],
          select: struct(h, ^fields)
        )
        |> Repo.all()

      {:ok, listed(organization_id, holds)}
    end
  end

  defp listed(organization_id, holds) do
    open = open_requests(Enum.map(holds, & &1.id))
    counts = Coverage.counts(organization_id, holds)
    extras = Listing.extras(organization_id, holds)

    Enum.map(holds, fn hold ->
      %{hold: hold, pending_release: Map.get(open, hold.id)}
      |> Map.merge(counts[hold.id])
      |> Map.merge(extras[hold.id])
    end)
  end

  @doc """
  One of the Organization's holds, with its reason, every release request
  newest first, and the boards and tasks its scope covers now. `people` maps
  the id of each requester and canceller who still has an account to their
  email; the extras are those of `list_holds/1`.
  """
  @spec get_hold(Scope.t() | nil, term()) ::
          {:ok,
           %{
             hold: LegalHold.t(),
             release_requests: [ReleaseRequest.t()],
             people: %{pos_integer() => String.t()},
             board_count: non_neg_integer(),
             task_count: non_neg_integer(),
             scope_name: String.t() | nil,
             revision_count: non_neg_integer(),
             placed_by_email: String.t() | nil
           }}
          | {:error, :unauthorized | :not_found}
  def get_hold(scope, hold_id) do
    with {:ok, _actor, organization_id} <- Access.authorize(scope),
         {:ok, hold} <- Access.fetch_hold(organization_id, hold_id, include_reason: true) do
      {:ok, hold_page(organization_id, hold)}
    end
  end

  defp hold_page(organization_id, hold) do
    requests =
      from(r in ReleaseRequest,
        where: r.legal_hold_id == ^hold.id,
        order_by: [desc: r.requested_at, desc: r.id]
      )
      |> Repo.all()

    people =
      requests
      |> Enum.flat_map(&[&1.requested_by_id, &1.cancelled_by_id])
      |> Listing.emails()

    %{hold: hold, release_requests: requests, people: people}
    |> Map.merge(Coverage.counts(organization_id, [hold])[hold.id])
    |> Map.merge(Listing.extras(organization_id, [hold])[hold.id])
  end

  @doc """
  A changeset for the Place a hold form, checking the matter name, reason,
  scope and pause as `place_hold/2` will. It writes nothing and checks no
  rights; `place_hold/2` checks everything again.
  """
  @spec change_hold(map()) :: Changeset.t()
  def change_hold(attrs \\ %{}) when is_map(attrs),
    do: %LegalHold{} |> LegalHold.create_changeset(attrs) |> Map.put(:action, :validate)

  @doc """
  A changeset for the Release form's note, checked as `request_release/3`
  will. It writes nothing and checks no rights.
  """
  @spec change_release_request(map()) :: Changeset.t()
  def change_release_request(attrs \\ %{}) when is_map(attrs),
    do:
      %ReleaseRequest{}
      |> ReleaseRequest.create_changeset(attrs)
      |> Map.put(:action, :validate)

  @doc """
  The Organization's workspaces and the boards in them, by name, for the form
  that places a hold: `{:ok, %{workspaces: [...], boards: [...]}}` (see
  `Kanban.LegalHolds.Scopes.options/1`). Placing a hold checks the scope again,
  so this only lists choices.
  """
  @spec scope_options(Scope.t() | nil) ::
          {:ok, %{workspaces: [Scopes.option()], boards: [Scopes.board_option()]}}
          | {:error, :unauthorized}
  def scope_options(scope) do
    with {:ok, _actor, organization_id} <- Access.authorize(scope) do
      {:ok, Scopes.options(organization_id)}
    end
  end

  @doc """
  When `hold_id` would be released and about how many archived tasks the next
  nightly run would then delete (`Kanban.LegalHolds.ReleaseEstimate`):
  `{:ok, %{release_at: at, estimated_count: n}}`. `release_at` is the open
  request's date, or 7 days after `now` when none is open.
  """
  @spec release_estimate(Scope.t() | nil, term(), DateTime.t()) ::
          {:ok, %{release_at: DateTime.t(), estimated_count: non_neg_integer()}}
          | {:error, :unauthorized | :not_found}
  def release_estimate(scope, hold_id, now \\ DateTime.utc_now()) do
    with {:ok, _actor, organization_id} <- Access.authorize(scope),
         {:ok, hold} <- Access.fetch_hold(organization_id, hold_id) do
      release_at = release_at(open_requests([hold.id])[hold.id], now)

      {:ok,
       %{
         release_at: release_at,
         estimated_count: ReleaseEstimate.count(organization_id, hold, release_at)
       }}
    end
  end

  @doc """
  See `Kanban.LegalHolds.EmailFacts.fetch/3`. Takes no scope: only the legal
  hold email worker calls it, after checking its recipient.
  """
  defdelegate email_facts(organization_id, hold_id, request_id),
    to: Kanban.LegalHolds.EmailFacts,
    as: :fetch

  @doc "See `Kanban.LegalHolds.AuditPause.paused?/1`. Takes no scope."
  defdelegate audit_retention_paused?(organization_id), to: AuditPause, as: :paused?

  @doc "See `Kanban.LegalHolds.AuditPause.paused_organization_ids/0`. Takes no scope."
  defdelegate audit_paused_organization_ids(), to: AuditPause, as: :paused_organization_ids

  @doc "See `Kanban.LegalHolds.Coverage.held_board?/1`. Takes no scope."
  defdelegate held_board?(board_id), to: Coverage

  @doc "See `Kanban.LegalHolds.HeldBoard.state/1`. Takes no scope."
  defdelegate board_hold_state(board_id), to: Kanban.LegalHolds.HeldBoard, as: :state

  @doc "See `Kanban.LegalHolds.Coverage.held_board_ids/1`. Takes no scope."
  defdelegate held_board_ids(board_ids), to: Coverage

  @doc "See `Kanban.LegalHolds.Coverage.covering_hold_ids/1`. Takes no scope."
  defdelegate covering_hold_ids(board_id), to: Coverage

  @doc "See `Kanban.LegalHolds.HeldDataExport.request/2`."
  defdelegate export_held_data(scope, hold_id), to: Kanban.LegalHolds.HeldDataExport, as: :request
  @doc "See `Kanban.LegalHolds.HeldDataExport.list/2`."
  defdelegate list_held_data_exports(scope, hold_id),
    to: Kanban.LegalHolds.HeldDataExport,
    as: :list

  @doc """
  See `Kanban.LegalHolds.Custodians.record_removed/1`. Takes no scope: only
  the account-deletion paths call it, inside their deleting transaction.
  """
  defdelegate record_custodian_removed(user),
    to: Kanban.LegalHolds.Custodians,
    as: :record_removed

  # --- writes ------------------------------------------------------------------

  defp in_transaction(fun), do: AfterCommit.after_commit(fn -> Repo.transact(fun) end)

  defp hold_changeset(actor, organization_id, attrs) do
    changeset =
      %LegalHold{organization_id: organization_id, placed_by_id: actor.id}
      |> LegalHold.create_changeset(attrs)
      |> default_audit_pause(attrs)

    if changeset.valid?,
      do: {:ok, changeset},
      else: {:error, %{changeset | action: :insert}}
  end

  # An Organization hold pauses audit retention unless the caller says
  # otherwise. The schema's default is false, so an explicit false casts to no
  # change: whether the caller sent the key decides.
  defp default_audit_pause(changeset, attrs) do
    sent? =
      Map.has_key?(attrs, :pauses_audit_retention) or
        Map.has_key?(attrs, "pauses_audit_retention")

    if Changeset.get_field(changeset, :scope_type) == :organization and not sent?,
      do: Changeset.put_change(changeset, :pauses_audit_retention, true),
      else: changeset
  end

  defp check_scope(organization_id, changeset) do
    Access.check_scope(
      organization_id,
      Changeset.get_field(changeset, :scope_type),
      Changeset.get_field(changeset, :scope_id)
    )
  end

  defp check_limit(organization_id) do
    active =
      from(h in LegalHold,
        where: h.organization_id == ^organization_id and is_nil(h.released_at)
      )
      |> Repo.aggregate(:count)

    if active < @max_active_holds, do: :ok, else: {:error, :hold_limit_reached}
  end

  defp check_unreleased(%LegalHold{released_at: nil}), do: :ok
  defp check_unreleased(%LegalHold{}), do: {:error, :released}

  defp check_no_open_request(hold) do
    case fetch_open_request(hold) do
      {:ok, _request} -> {:error, :release_pending}
      {:error, :no_pending_release} -> :ok
    end
  end

  defp fetch_open_request(hold) do
    from(r in ReleaseRequest,
      where: r.legal_hold_id == ^hold.id and is_nil(r.cancelled_at) and is_nil(r.applied_at),
      lock: "FOR UPDATE"
    )
    |> Repo.one()
    |> case do
      nil -> {:error, :no_pending_release}
      request -> {:ok, request}
    end
  end

  defp release_at(%ReleaseRequest{effective_at: at}, _now), do: at

  defp release_at(nil, now),
    do: now |> DateTime.truncate(:second) |> DateTime.add(@release_wait_days, :day)

  # The hold emails, queued inside the change's transaction: an error rolls
  # it back. The details are ids and a date only (`LegalHoldAlerts`).
  defp notify(kind, actor, hold, details) do
    Notifications.enqueue_legal_hold_email(
      kind,
      hold.organization_id,
      actor,
      Map.put(details, :hold_id, hold.id)
    )
  end

  defp open_requests([]), do: %{}

  defp open_requests(hold_ids) do
    from(r in ReleaseRequest,
      where: r.legal_hold_id in ^hold_ids and is_nil(r.cancelled_at) and is_nil(r.applied_at)
    )
    |> Repo.all()
    |> Map.new(&{&1.legal_hold_id, &1})
  end

  # --- audit and telemetry ------------------------------------------------------

  defp record_placed(hold) do
    AuditLog.event(:legal_hold_placed,
      user_id: hold.placed_by_id,
      organization_id: hold.organization_id,
      hold_id: hold.id,
      scope_type: Atom.to_string(hold.scope_type),
      scope_id: hold.scope_id,
      pauses_audit_retention: hold.pauses_audit_retention
    )

    scope_type = hold.scope_type

    AfterCommit.defer(fn ->
      Kanban.Telemetry.emit([:kanban, :legal_hold, :placed], %{count: 1}, %{
        scope_type: scope_type
      })
    end)
  end

  defp record_release_requested(actor, hold, request) do
    AuditLog.event(:legal_hold_release_requested,
      user_id: actor.id,
      organization_id: hold.organization_id,
      hold_id: hold.id,
      release_request_id: request.id,
      scope_type: Atom.to_string(hold.scope_type),
      scope_id: hold.scope_id,
      effective_at: DateTime.to_iso8601(request.effective_at)
    )
  end

  defp record_release_cancelled(actor, hold, request) do
    AuditLog.event(:legal_hold_release_cancelled,
      user_id: actor.id,
      organization_id: hold.organization_id,
      hold_id: hold.id,
      release_request_id: request.id
    )
  end
end
