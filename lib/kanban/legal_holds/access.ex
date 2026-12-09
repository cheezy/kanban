defmodule Kanban.LegalHolds.Access do
  @moduledoc """
  Who may place and release an Organization's legal holds, and the lookups
  every write in `Kanban.LegalHolds` makes
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §4, §6.1).

  The actor check is the one audit-log destinations use
  (`Kanban.AuditStream.Destinations.Access`): `authorize/1` re-reads from the
  database that the scope's user is an enabled org-admin and finds their
  Organization from their own membership, never from the session or the
  caller; `authorize_locked/2` checks again once the Organization row is
  locked, so a revocation that committed while the write waited refuses it.

  A hold's scope and a hold itself are looked up together with that
  Organization, so another Organization's workspace, board or hold is
  `:not_found`, the same as an id that does not exist.
  """

  import Ecto.Query, only: [from: 2, lock: 2]

  alias Kanban.Boards.Board
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  # The largest bigint primary key; a larger id cannot exist and would fail
  # to encode as a query parameter.
  @max_id 9_223_372_036_854_775_807

  @doc "See `Kanban.AuditStream.Destinations.Access.authorize/1`."
  defdelegate authorize(scope), to: Kanban.AuditStream.Destinations.Access

  @doc "See `Kanban.AuditStream.Destinations.Access.authorize_locked/2`."
  defdelegate authorize_locked(actor, organization_id), to: Kanban.AuditStream.Destinations.Access

  @doc """
  `:ok` when `scope_id` names the Organization itself (`:organization`), one of
  its workspaces (`:workspace`) or a board in one of its workspaces
  (`:board`); else `{:error, :not_found}`. A personal workspace or a board in
  one has no Organization, so it is never in scope.
  """
  @spec check_scope(pos_integer(), LegalHold.scope_type(), term()) :: :ok | {:error, :not_found}
  def check_scope(organization_id, scope_type, scope_id) do
    case cast_id(scope_id) do
      {:ok, id} -> found(in_scope?(organization_id, scope_type, id))
      :error -> {:error, :not_found}
    end
  end

  @doc """
  The Organization's hold `id`, or `{:error, :not_found}`. With `lock: true`
  the row is locked `FOR UPDATE`.

  The privileged reason is not loaded, so it is never decrypted, unless the
  caller passes `include_reason: true`; only `Kanban.LegalHolds.get_hold/2`
  does.
  """
  @spec fetch_hold(pos_integer(), term(), keyword()) ::
          {:ok, LegalHold.t()} | {:error, :not_found}
  def fetch_hold(organization_id, id, opts \\ []) do
    case cast_id(id) do
      {:ok, id} ->
        from(h in LegalHold, where: h.id == ^id and h.organization_id == ^organization_id)
        |> select_fields(Keyword.get(opts, :include_reason, false))
        |> maybe_lock(Keyword.get(opts, :lock, false))
        |> Repo.one()
        |> hold_or_not_found()

      :error ->
        {:error, :not_found}
    end
  end

  defp select_fields(query, true), do: query

  defp select_fields(query, false) do
    fields = LegalHold.__schema__(:fields) -- [:reason]
    from(h in query, select: struct(h, ^fields))
  end

  defp maybe_lock(query, true), do: lock(query, "FOR UPDATE")
  defp maybe_lock(query, false), do: query

  defp hold_or_not_found(nil), do: {:error, :not_found}
  defp hold_or_not_found(hold), do: {:ok, hold}

  @doc "Casts an id from a caller to a positive bigint, or `:error`."
  @spec cast_id(term()) :: {:ok, pos_integer()} | :error
  def cast_id(id) do
    case Ecto.Type.cast(:id, id) do
      {:ok, id} when is_integer(id) and id > 0 and id <= @max_id -> {:ok, id}
      _invalid -> :error
    end
  end

  defp in_scope?(organization_id, :organization, id), do: id == organization_id

  defp in_scope?(organization_id, :workspace, id) do
    from(w in Workspace, where: w.id == ^id and w.organization_id == ^organization_id)
    |> Repo.exists?()
  end

  defp in_scope?(organization_id, :board, id) do
    from(b in Board,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      where: b.id == ^id and w.organization_id == ^organization_id
    )
    |> Repo.exists?()
  end

  defp found(true), do: :ok
  defp found(false), do: {:error, :not_found}
end
