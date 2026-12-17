defmodule Kanban.ApiTokens do
  @moduledoc """
  The ApiTokens context for managing API authentication tokens.
  """

  import Ecto.Query, warn: false

  alias Kanban.AgentActivity.Sessions
  alias Kanban.ApiTokens.ApiToken
  alias Kanban.ApiTokens.WorkspaceTokens
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.ChangesetText
  alias Kanban.Organizations.Organization
  alias Kanban.Repo
  alias Kanban.Workspaces.Policy

  @doc """
  Returns the list of api_tokens for a board.

  ## Examples

      iex> list_api_tokens(board)
      [%ApiToken{}, ...]

  """
  def list_api_tokens(board) do
    ApiToken
    |> where([t], t.board_id == ^board.id)
    |> order_by([t], desc: t.inserted_at)
    |> preload(:user)
    |> Repo.all()
  end

  @doc """
  Gets a single api_token.

  Raises `Ecto.NoResultsError` if the Api token does not exist.

  ## Examples

      iex> get_api_token!(123)
      %ApiToken{}

      iex> get_api_token!(456)
      ** (Ecto.NoResultsError)

  """
  def get_api_token!(id), do: Repo.get!(ApiToken, id)

  @doc """
  Gets an active (non-revoked) API token by its token string.

  Returns `{:ok, api_token}` if found and active, `{:error, :not_found}` if not
  found, `{:error, :revoked}` if the token has been revoked, `{:error, :expired}`
  if it has expired, `{:error, :user_disabled}` if the token is valid but its
  owner is disabled — a disabled account must not keep API access through a token
  issued before it was disabled — and `{:error, :board_not_ai_optimized}` if it is
  a board token whose board is not AI optimized (D451). The token is not revoked,
  so it works again if the board is switched back on.

  ## Examples

      iex> get_api_token_by_token("kan_dev_abc123")
      {:ok, %ApiToken{}}

      iex> get_api_token_by_token("invalid")
      {:error, :not_found}

      iex> get_api_token_by_token("token_of_a_disabled_user")
      {:error, :user_disabled}

  """
  def get_api_token_by_token(token) when is_binary(token) do
    token_hash = ApiToken.hash_token_string(token)

    query =
      from t in ApiToken,
        where: t.token_hash == ^token_hash,
        preload: [:user, :board, :workspace]

    # Dummy query used to normalize timing across all code paths,
    # preventing side-channel attacks that distinguish token states.
    timing_query = from t in ApiToken, where: t.id == -1, select: count()

    case Repo.one(query) do
      nil -> reject_with_timing(timing_query, :not_found)
      %ApiToken{revoked_at: nil} = api_token -> authorize_token(api_token, timing_query)
      %ApiToken{} -> reject_with_timing(timing_query, :revoked)
    end
  end

  # D107: every rejection runs the dummy query so the response time does not
  # distinguish a not-found token from a revoked, expired, or disabled-owner one.
  defp reject_with_timing(timing_query, reason) do
    Repo.one(timing_query)
    {:error, reason}
  end

  defp authorize_token(%ApiToken{} = api_token, timing_query) do
    cond do
      ApiToken.expired?(api_token) ->
        reject_with_timing(timing_query, :expired)

      not is_nil(api_token.user.disabled_at) ->
        reject_with_timing(timing_query, :user_disabled)

      board_not_ai_optimized?(api_token) ->
        reject_with_timing(timing_query, :board_not_ai_optimized)

      true ->
        update_last_used(api_token)
        {:ok, api_token}
    end
  end

  # D451: a board token works only while its board is AI optimized, the rule
  # workspace tokens already follow (WorkspaceTokens.usable_board?/3). The
  # board is the row preloaded with the token on this request, never a cached
  # value. A workspace token has no board of its own and is checked per board
  # by fetch_workspace_board/2.
  defp board_not_ai_optimized?(%ApiToken{workspace_id: nil, board: %Board{} = board}),
    do: board.ai_optimized_board != true

  defp board_not_ai_optimized?(%ApiToken{}), do: false

  @doc """
  Creates an api_token for a user and board.

  Returns {:ok, {api_token, plain_text_token}} on success.
  The plain_text_token should be shown to the user once and never stored.

  ## Examples

      iex> create_api_token(user, board, %{name: "My Token", agent_capabilities: ["code_generation"]})
      {:ok, {%ApiToken{}, "stride_dev_abc123..."}}

      iex> create_api_token(user, board, %{name: ""})
      {:error, %Ecto.Changeset{}}

  """
  def create_api_token(user, board, attrs \\ %{}) do
    attrs = normalize_api_token_attrs(attrs, user, board)
    changeset = ApiToken.changeset(%ApiToken{}, attrs)

    case Repo.insert(changeset) do
      {:ok, api_token} ->
        plain_text_token = Ecto.Changeset.get_change(changeset, :token)

        Kanban.Telemetry.emit(
          [:kanban, :api, :token_created],
          %{count: 1},
          %{user_id: user.id, board_id: board.id, token_id: api_token.id}
        )

        Kanban.AuditLog.event(:api_token_created,
          user_id: user.id,
          board_id: board.id,
          token_id: api_token.id
        )

        {:ok, {api_token, plain_text_token}}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  @doc """
  Creates an api_token like `create_api_token/3`, but only while `user` may
  modify `board`, for the board page's own token form (W2218).

  The check and the insert share one transaction, which first takes share
  locks on what every removal locks or deletes: the Organization row of the
  board's workspace, then the user's `board_users` row for the board, in the
  order an Organization membership removal locks them, so the two never
  deadlock. So a
  removal that commits first is seen by the re-read of effective access
  (`Kanban.Workspaces.Policy.effective_board_access/2`) and the token is
  refused, and a removal that starts later waits for this insert to commit and
  then revokes the new token with the others. Without the locks a token minted
  between a removal's revocation and its commit would survive it.

  Returns `{:error, :unauthorized}` when the user can no longer modify the board,
  `{:error, :not_ai_optimized}` when the board is not AI optimized (D450: the
  token view refuses such a board, so a token made there could never be seen
  or revoked), and `{:error, changeset}` for invalid attributes. The access
  check runs first, so a user without access learns nothing about the board.
  """
  def create_api_token_for_member(user, %Board{} = board, attrs \\ %{}) do
    Repo.transaction(fn ->
      lock_board_access(user.id, board.id)

      case mint_for_member(user, board, attrs) do
        {:ok, created} -> created
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp mint_for_member(user, board, attrs) do
    with :ok <- authorize_member(board.id, user.id),
         :ok <- require_ai_optimized(board.id) do
      create_api_token(user, board, attrs)
    end
  end

  defp authorize_member(board_id, user_id) do
    if Policy.effective_board_access(board_id, user_id) in [:owner, :modify],
      do: :ok,
      else: {:error, :unauthorized}
  end

  # Read from the boards row inside the transaction, not from the caller's
  # struct, which may be a stale socket assign.
  defp require_ai_optimized(board_id) do
    from(b in Board, where: b.id == ^board_id, select: b.ai_optimized_board)
    |> Repo.one()
    |> case do
      true -> :ok
      _ -> {:error, :not_ai_optimized}
    end
  end

  # The Organization row first, then the board_users row: the order every
  # Organization membership removal takes them in (MembershipWrites'
  # lock_organization/1, then MembershipCascade's board_users rows). Taking
  # them the other way round deadlocks against a removal that is waiting for
  # the Organization lock.
  defp lock_board_access(user_id, board_id) do
    organization_ids =
      from(b in Board,
        join: w in assoc(b, :workspace),
        where: b.id == ^board_id and not is_nil(w.organization_id),
        select: w.organization_id
      )

    from(o in Organization,
      where: o.id in subquery(organization_ids),
      lock: "FOR SHARE",
      select: o.id
    )
    |> Repo.all()

    from(bu in BoardUser,
      where: bu.user_id == ^user_id and bu.board_id == ^board_id,
      lock: "FOR SHARE",
      select: bu.id
    )
    |> Repo.all()
  end

  defp normalize_api_token_attrs(attrs, user, board) do
    attrs
    |> Enum.map(fn {k, v} -> {to_string(k), v} end)
    |> Map.new()
    |> Map.put("user_id", user.id)
    |> Map.put("board_id", board.id)
  end

  @doc """
  Revokes an api_token. `audit_metadata` adds keys to the `:api_token_revoked`
  audit event, such as the `organization_id` of a workspace token. The token's
  live sessions between tasks end with it
  (`Kanban.AgentActivity.Sessions.end_for_token/1`), so open Agents views drop
  them at once.

  ## Examples

      iex> revoke_api_token(api_token)
      {:ok, %ApiToken{}}

      iex> revoke_api_token(api_token)
      {:error, %Ecto.Changeset{}}

  """
  def revoke_api_token(%ApiToken{} = api_token, audit_metadata \\ []) do
    api_token
    |> ApiToken.revoke_changeset()
    |> Repo.update()
    |> case do
      {:ok, api_token} = result ->
        {:ok, _ended} = Sessions.end_for_token(api_token)

        Kanban.Telemetry.emit(
          [:kanban, :api, :token_revoked],
          %{count: 1},
          %{user_id: api_token.user_id, token_id: api_token.id}
        )

        Kanban.AuditLog.event(
          :api_token_revoked,
          [user_id: api_token.user_id, token_id: api_token.id] ++ audit_metadata
        )

        result

      error ->
        error
    end
  end

  @doc """
  Deletes an API token.

  ## Examples

      iex> delete_api_token(api_token)
      {:ok, %ApiToken{}}

      iex> delete_api_token(api_token)
      {:error, %Ecto.Changeset{}}

  """
  def delete_api_token(%ApiToken{} = api_token) do
    # The cascade would delete the token's session rows without a broadcast,
    # so end them first and let open Agents views drop them.
    {:ok, _ended} = Sessions.end_for_token(api_token)

    api_token
    |> Repo.delete()
    |> case do
      {:ok, api_token} = result ->
        Kanban.Telemetry.emit(
          [:kanban, :api, :token_deleted],
          %{count: 1},
          %{user_id: api_token.user_id, token_id: api_token.id}
        )

        result

      error ->
        error
    end
  end

  @doc """
  Revokes every active (non-revoked) API token belonging to `user_id` that is
  scoped to `board_id`.

  Used when a user is removed from a board or downgraded to `:read_only`, so a
  board-bound token cannot outlive the access grant that justified it (W1430).
  Already-revoked tokens are left untouched. Safe to run inside an
  `Ecto.Multi`/transaction — it issues a single `update_all`.

  Returns `{count, nil}` where `count` is the number of tokens revoked.

  It emits no telemetry, because it runs inside a transaction that may still
  roll back. The caller reports the revocation with `report_bulk_revocation/5`
  once that transaction has committed.

  ## Examples

      iex> revoke_user_tokens_for_board(board.id, user.id)
      {2, nil}

  """
  def revoke_user_tokens_for_board(board_id, user_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    from(t in ApiToken,
      where: t.board_id == ^board_id and t.user_id == ^user_id and is_nil(t.revoked_at)
    )
    |> Repo.update_all(set: [revoked_at: now])
  end

  @doc """
  Revokes every active (non-revoked) API token belonging to `user_id`, board
  and workspace tokens alike, on every board and workspace.

  Used when SCIM deprovisioning disables an account the Organization manages
  (W2247), so no token outlives the identity provider's removal. Already
  revoked tokens keep their `revoked_at`. Like
  `revoke_user_tokens_for_board/2` it issues a single `update_all`, emits no
  telemetry and is safe inside a transaction. The person's sessions between
  tasks end with their tokens (`Kanban.AgentActivity.Sessions.end_for_owner/1`);
  inside `Kanban.Telemetry.AfterCommit.after_commit/1` their broadcasts wait
  for the commit.

  Returns `{count, nil}` where `count` is the number of tokens revoked.

  ## Examples

      iex> revoke_all_user_tokens(user.id)
      {3, nil}

  """
  @spec revoke_all_user_tokens(integer()) :: {non_neg_integer(), nil}
  def revoke_all_user_tokens(user_id) when is_integer(user_id) do
    result =
      from(t in ApiToken, where: t.user_id == ^user_id and is_nil(t.revoked_at))
      |> Repo.update_all(set: [revoked_at: DateTime.utc_now(:second)])

    {:ok, _ended} = Sessions.end_for_owner(user_id)
    result
  end

  @doc """
  Emits `[:kanban, :api, :token_bulk_revoked]` for a revocation made by
  `revoke_user_tokens_for_board/2`.

  Call it only after the transaction that revoked the tokens has committed.
  `count` is the number of tokens revoked and may be 0. `reason` is
  `:member_removed` or `:read_only_access`. Returns `:ok`.

  ## Examples

      iex> report_bulk_revocation(board.id, user.id, 2, owner.id, :member_removed)
      :ok

  """
  @spec report_bulk_revocation(
          integer(),
          integer(),
          non_neg_integer(),
          integer(),
          :member_removed | :read_only_access
        ) :: :ok
  def report_bulk_revocation(board_id, user_id, count, actor_user_id, reason) do
    Kanban.Telemetry.emit([:kanban, :api, :token_bulk_revoked], %{count: count}, %{
      board_id: board_id,
      user_id: user_id,
      actor_user_id: actor_user_id,
      reason: reason
    })
  end

  # Workspace-scoped tokens (W2220) live in their own module.
  defdelegate create_workspace_api_token(user, workspace, attrs \\ %{}), to: WorkspaceTokens
  defdelegate list_workspace_api_tokens(actor, workspace), to: WorkspaceTokens
  defdelegate revoke_workspace_api_token(actor, workspace, token_id), to: WorkspaceTokens
  defdelegate revoke_user_workspace_tokens(user_id, organization_id), to: WorkspaceTokens
  defdelegate revoke_workspace_tokens(workspace_id), to: WorkspaceTokens
  defdelegate fetch_workspace_board(api_token, selector), to: WorkspaceTokens
  defdelegate list_token_boards(api_token), to: WorkspaceTokens
  defdelegate token_scope(api_token), to: WorkspaceTokens

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking api_token changes.

  ## Examples

      iex> change_api_token(api_token)
      %Ecto.Changeset{data: %ApiToken{}}

  """
  def change_api_token(%ApiToken{} = api_token, attrs \\ %{}) do
    ApiToken.changeset(api_token, attrs)
  end

  @doc """
  Updates the last_used_at timestamp for an API token.
  This is called automatically when a token is successfully used for authentication.
  """
  def update_last_used(%ApiToken{} = api_token) do
    api_token
    |> ApiToken.update_last_used_changeset()
    |> Repo.update()

    Kanban.Telemetry.emit(
      [:kanban, :api, :token_used],
      %{count: 1},
      %{user_id: api_token.user_id, token_id: api_token.id}
    )
  end

  @unknown_agent_name "Unknown"

  @doc """
  Returns true when `agent_name` is a usable display name: a valid UTF-8
  binary with at least one visible character (whitespace and invisible
  format characters such as zero-width spaces and bidi marks do not count),
  no NUL character, and not the `"Unknown"` claim/complete fallback literal
  (D137).
  """
  def usable_agent_name?(agent_name) when is_binary(agent_name) do
    String.valid?(agent_name) and not String.contains?(agent_name, <<0>>) and
      ChangesetText.visible?(agent_name) and agent_name != @unknown_agent_name
  end

  def usable_agent_name?(_agent_name), do: false

  @doc """
  Best-effort stamp of the last usable agent name presented by this token
  (D137). Follows `update_last_used/1`: the `Repo.update` result is discarded
  so a failed stamp (e.g. an over-length name rejected by the changeset) never
  fails the parent API request. No-op unless `usable_agent_name?/1`.
  """
  def stamp_last_agent_name(%ApiToken{} = api_token, agent_name) do
    if usable_agent_name?(agent_name) do
      api_token
      |> ApiToken.update_last_agent_name_changeset(agent_name)
      |> Repo.update()
    end

    :ok
  end
end
