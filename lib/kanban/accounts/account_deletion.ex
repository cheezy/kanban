defmodule Kanban.Accounts.AccountDeletion do
  @moduledoc """
  Self-service account deletion (W2221), available to every user, free or
  paid, from the Danger zone of the account settings page.

  Three blockers refuse a deletion, each listed with what to do about it:

    * `{:shared_board, board}` — the user holds the explicit owner row of a
      board that other people are members of. They transfer ownership
      (`Kanban.Boards.transfer_board_ownership/3`) or remove the other
      members first, so no shared board is left without an owner.
    * `{:last_org_admin, organization}` — the user is the last enabled
      org-admin of an Organization that has other members. Only a site admin
      can appoint another org-admin, and this flow never does.
    * `:last_site_admin` — the user is the last enabled site admin.

  One case warns without refusing (decided 2026-10-20):
  `{:sole_org_member, organization}` from `deletion_warnings/1` — the user is
  the only member of an Organization, so after the deletion nobody can manage
  it or open its workspaces until a site admin appoints an org-admin.

  `delete_own_account/3` checks the confirmation phrase and the password
  before taking any lock, then re-checks every blocker inside the deleting
  transaction, under row locks, so a change made at the same moment cannot
  slip past them. Account deletions run one at a time, and before their user
  row each locks the invitations it changes and their Organization row, the
  order the other paths that take those locks follow
  (`Kanban.Accounts.AccountDeletionLocks`), so a token being minted for them at
  the same moment waits or is refused instead of deadlocking. With their user
  row it locks everyone named on the boards in their personal workspace, which
  it may delete, the site admins who may receive one, and everything on those
  boards, all at once or not at all (`Kanban.Boards.ContentLocks`). In that one
  transaction it:

    1. revokes the open invitations the user sent, withdraws the ones a Jira
       import of their Organization has yet to send them
       (`Kanban.Workspaces.InvitationRevocation.withdraw_waiting/1`),
       archives the delivery targets they own (nobody else could ever edit or archive them),
       deletes the programs they own (which frees their member targets),
       returns their claimed tasks to Ready (`Kanban.Tasks.ClaimRelease`), so
       no task stays locked in Doing until its claim expires, and disables
       the webhook endpoints they created on boards that outlive them
       (`Kanban.Webhooks.pause_creator_endpoints/2`);
    2. empties their personal workspace (`Kanban.Workspaces.clear_personal_boards/1`):
       boards only they use are deleted, any board others still use is
       re-homed to the personal workspace of an enabled user, never a
       disabled one, and a site admin who receives a board nobody enabled
       could reach is made its owner (`Kanban.Workspaces.PersonalCleanup`
       has the rule);
    3. deletes every one of their `users_tokens` rows (sessions, email
       tokens);
    4. deletes the personal workspace, then the user row.

  Before step 1, while the memberships, name and email can still be read, it
  records `legal_hold_custodian_removed` for each Organization with an active
  hold the user belongs to (`Kanban.LegalHolds.record_custodian_removed/1`),
  so a rolled-back deletion takes the event with it. A hold never blocks it.

  The user row's foreign keys remove their API tokens (board and workspace
  tokens), board memberships, Organization membership and workspace member
  rows, and nilify the attribution columns of tasks, comments and history.

  After commit it records the `:account_self_deleted` audit event with the
  user id only — never the email — reports each deleted board and each board
  given to a site admin (`:board_given_to_site_admin`), and broadcasts
  `{Kanban.Boards, :members_changed, board_id}` for every board whose
  membership changed. The open agent pages of every board that shows the
  user hear of it too (`Kanban.Agents.NameChanges.owner_leaving/1`). The
  caller disconnects the returned session tokens' open LiveViews
  (`KanbanWeb.UserAuth.disconnect_sessions/1`).

  Exposed through the `Kanban.Accounts` facade via `defdelegate`.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.AccountDeletionLocks
  alias Kanban.Accounts.AdminManagement
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Accounts.UserToken
  alias Kanban.Agents.NameChanges
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardTelemetry
  alias Kanban.Boards.BoardUser
  alias Kanban.Boards.ContentLocks
  alias Kanban.LegalHolds
  alias Kanban.Organizations
  alias Kanban.Organizations.Organization
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Programs.Program
  alias Kanban.RateLimit
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks.ClaimRelease
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Webhooks
  alias Kanban.Workspaces
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.InvitationRevocation

  @confirmation_phrase "delete my account"

  @type blocker ::
          :last_site_admin | {:last_org_admin, Organization.t()} | {:shared_board, Board.t()}

  @type warning :: {:sole_org_member, Organization.t()}

  @type error ::
          :invalid_confirmation
          | :rate_limited
          | :not_found
          | :invalid_password
          | {:blocked, [blocker()]}

  @doc """
  The phrase the user types to confirm the deletion. It is the same in every
  locale, so the check never depends on the interface language.
  """
  @spec confirmation_phrase() :: String.t()
  def confirmation_phrase, do: @confirmation_phrase

  @doc """
  Returns what stops `user` deleting their account, `[]` when nothing does:
  `:last_site_admin` first, then `{:last_org_admin, organization}`, then one
  `{:shared_board, board}` per shared board they own, by name.

  This read is for display and takes no lock; `delete_own_account/3` checks
  again under locks.
  """
  @spec deletion_blockers(User.t()) :: [blocker()]
  def deletion_blockers(%User{} = user) do
    site_admin_blockers(user) ++ listed_org_admin_blockers(user) ++ shared_board_blockers(user)
  end

  @doc """
  Returns what the user should know before deleting their account without
  stopping them, `[]` when there is nothing: `{:sole_org_member, organization}`
  when they are the only member of an Organization. Takes no lock.
  """
  @spec deletion_warnings(User.t()) :: [warning()]
  def deletion_warnings(%User{id: user_id}) do
    from(m in OrganizationMember,
      as: :membership,
      join: o in assoc(m, :organization),
      where: m.user_id == ^user_id,
      where: not exists(other_members_query(user_id)),
      select: o
    )
    |> Repo.all()
    |> Enum.map(&{:sole_org_member, &1})
  end

  @doc """
  Deletes the account of the scope's user once `password` is theirs and
  `confirmation` is the confirmation phrase (surrounding whitespace ignored).

  Returns `{:ok, %{user: deleted_user, session_tokens: tokens}}`, where
  `tokens` are the deleted session tokens whose open LiveViews the caller
  should disconnect. Changes nothing and returns:

    * `{:error, :invalid_confirmation}` — the phrase does not match
    * `{:error, :rate_limited}` — too many attempts lately (every attempt
      with the right phrase counts, atomically, before the password is hashed)
    * `{:error, :not_found}` — the account is already gone or disabled
    * `{:error, :invalid_password}` — the password is wrong
    * `{:error, {:blocked, blockers}}` — see `deletion_blockers/1`

  ## Examples

      iex> delete_own_account(scope, "correct password", "delete my account")
      {:ok, %{user: %User{}, session_tokens: [%UserToken{}]}}

      iex> delete_own_account(scope, "wrong", "delete my account")
      {:error, :invalid_password}

  """
  @spec delete_own_account(Scope.t(), String.t(), String.t()) ::
          {:ok, %{user: User.t(), session_tokens: [UserToken.t()]}} | {:error, error()}
  def delete_own_account(%Scope{user: %User{id: user_id}}, password, confirmation) do
    with :ok <- check_confirmation(confirmation),
         :ok <- check_rate_limit(user_id),
         {:ok, user} <- fetch_enabled_user(user_id),
         :ok <- check_password(user, password),
         {:ok, deleted} <- delete_locked(user, :enabled) do
      {:ok, report_deletion(deleted)}
    end
  end

  def delete_own_account(_scope, _password, _confirmation), do: {:error, :not_found}

  @doc """
  Deletes a disabled account that an Organization manages, which a site admin
  does at the person's request: once their Organization's identity provider
  has disabled it, they cannot sign in to use `delete_own_account/3`.

  It runs the same cascade, under the same locks and blockers, without the
  confirmation phrase and the password. Returns `{:ok, deleted_user}`, or
  changes nothing and returns `{:error, :not_found}` (the account is gone,
  enabled, or not managed) or `{:error, {:blocked, blockers}}`. It records no
  `:account_self_deleted` event: the admin deletion is recorded by its caller.
  """
  @spec delete_disabled_managed_account(User.t()) ::
          {:ok, User.t()} | {:error, :not_found | {:blocked, [blocker()]}}
  def delete_disabled_managed_account(%User{} = user) do
    with {:ok, %{user: deleted, cleared: cleared, board_ids: board_ids}} <-
           delete_locked(user, :disabled_managed) do
      report_boards(deleted, cleared, board_ids)
      {:ok, deleted}
    end
  end

  @doc "Whether `user` is a disabled account that an Organization manages."
  @spec disabled_managed?(User.t()) :: boolean()
  def disabled_managed?(%User{disabled_at: disabled_at, managed_by_organization_id: org_id}),
    do: not is_nil(disabled_at) and not is_nil(org_id)

  defp check_confirmation(confirmation) when is_binary(confirmation) do
    if String.trim(confirmation) == @confirmation_phrase,
      do: :ok,
      else: {:error, :invalid_confirmation}
  end

  defp check_confirmation(_confirmation), do: {:error, :invalid_confirmation}

  # Every attempt that gets past the confirmation phrase is counted here, with
  # one atomic increment-and-compare, before the password is hashed. Peeking
  # first and recording the failure after bcrypt would let parallel requests
  # all read the same count and all reach bcrypt.
  defp check_rate_limit(user_id) do
    case RateLimit.check(:account_delete, identity: "user:#{user_id}") do
      :ok -> :ok
      {:error, {:rate_limited, _retry_after_ms}} -> {:error, :rate_limited}
    end
  end

  defp fetch_enabled_user(user_id) do
    case Repo.get(User, user_id) do
      %User{disabled_at: nil} = user -> {:ok, user}
      _gone_or_disabled -> {:error, :not_found}
    end
  end

  # Bcrypt is slow on purpose, so the password is checked before any lock. The
  # attempt was already counted by check_rate_limit/1.
  defp check_password(user, password) do
    if is_binary(password) and User.valid_password?(user, password),
      do: :ok,
      else: {:error, :invalid_password}
  end

  # The audit events' telemetry and log lines (legal_hold_custodian_removed
  # among them) wait for the commit, so a refused delete emits none.
  defp delete_locked(user, expected) do
    AfterCommit.after_commit(fn ->
      Repo.transact(fn ->
        with :ok <- AccountDeletionLocks.lock(user),
             {:ok, user} <- lock_and_check(user, expected) do
          delete_rows(user)
        end
      end)
    end)
  end

  defp lock_and_check(user, expected) do
    ContentLocks.at_once(fn ->
      with {:ok, user} <- lock_user(user, expected),
           :ok <- Workspaces.lock_personal_board_users(user),
           :ok <- ensure_no_blockers(user),
           :ok <- user |> Workspaces.personal_board_ids() |> ContentLocks.take() do
        {:ok, user}
      end
    end)
  end

  # The board ids are read first, for the broadcasts: the memberships go with
  # the user row.
  defp delete_rows(user) do
    board_ids = member_board_ids(user)

    :ok = LegalHolds.record_custodian_removed(user)
    :ok = NameChanges.owner_leaving(user)
    settle_work_in_flight(user)

    with {:ok, cleared} <- Workspaces.clear_personal_boards(user),
         {_count, tokens} <- delete_user_tokens(user),
         {:ok, _workspace} <- Workspaces.delete_personal_workspace(user),
         {:ok, deleted} <- Repo.delete(user) do
      {:ok, %{user: deleted, tokens: tokens, cleared: cleared, board_ids: board_ids}}
    end
  end

  # Invitations they sent, targets they own and tasks they claimed, which
  # nobody else could act on once they are gone, and webhook endpoints they
  # created, which would go on sending to a URL they chose. An invitation of a
  # Jira import that waits to be sent to them would arrive after they left.
  defp settle_work_in_flight(user) do
    revoke_sent_invitations(user)
    InvitationRevocation.withdraw_waiting(user.id)
    archive_owned_targets(user)
    delete_owned_programs(user)
    ClaimRelease.release(user.id, :all)
    Webhooks.pause_creator_endpoints(user.id, :all)
    :ok
  end

  # An admin also locks every other enabled admin row, in id order, so two
  # admins deleting themselves at once cannot both see the other as the
  # remaining admin. Everyone else locks only their own row, which also makes a
  # concurrent ownership transfer to them wait (it takes FOR KEY SHARE).
  # `expected` is the state the locked row must still be in: enabled for a
  # self-deletion, disabled and managed for a deletion on request.
  defp lock_user(%User{id: user_id, type: type}, expected) do
    from(u in User, where: u.id == ^user_id, order_by: u.id, lock: "FOR UPDATE")
    |> maybe_lock_admins(type)
    |> Repo.all()
    |> Enum.find(&(&1.id == user_id))
    |> case do
      %User{} = user -> if in_state?(user, expected), do: {:ok, user}, else: {:error, :not_found}
      nil -> {:error, :not_found}
    end
  end

  defp in_state?(%User{disabled_at: disabled_at}, :enabled), do: is_nil(disabled_at)
  defp in_state?(user, :disabled_managed), do: disabled_managed?(user)

  defp maybe_lock_admins(query, :admin),
    do: or_where(query, [u], u.type == ^:admin and is_nil(u.disabled_at))

  defp maybe_lock_admins(query, _type), do: query

  defp ensure_no_blockers(user) do
    lock_owned_boards(user)

    case collect_blockers(user) do
      [] -> :ok
      blockers -> {:error, {:blocked, blockers}}
    end
  end

  # FOR UPDATE on the boards the user owns serializes with a member being
  # added at the same moment: adding a member locks the board row first.
  defp lock_owned_boards(%User{id: user_id}) do
    from(b in Board,
      join: bu in BoardUser,
      on: bu.board_id == b.id and bu.user_id == ^user_id and bu.access == ^:owner,
      order_by: b.id,
      lock: "FOR UPDATE",
      select: b.id
    )
    |> Repo.all()
  end

  defp collect_blockers(user) do
    site_admin_blockers(user) ++ org_admin_blockers(user) ++ shared_board_blockers(user)
  end

  defp site_admin_blockers(user) do
    if AdminManagement.last_admin?(user), do: [:last_site_admin], else: []
  end

  defp org_admin_blockers(user) do
    case Organizations.ensure_not_last_working_org_admin(user) do
      :ok ->
        []

      {:error, :last_org_admin} ->
        [{:last_org_admin, Organizations.get_membership(user).organization}]
    end
  end

  # The same rule as Organizations.ensure_not_last_working_org_admin/1, read
  # without its lock on the Organization row, which only the deleting
  # transaction needs: an enabled org-admin whose Organization has other
  # members and no other enabled org-admin.
  defp listed_org_admin_blockers(%User{id: user_id}) do
    from(m in OrganizationMember,
      as: :membership,
      join: me in User,
      on: me.id == m.user_id and is_nil(me.disabled_at),
      join: o in assoc(m, :organization),
      where: m.user_id == ^user_id and m.role == ^:org_admin,
      where: exists(other_members_query(user_id)),
      where: not exists(other_enabled_org_admins_query(user_id)),
      select: o
    )
    |> Repo.all()
    |> Enum.map(&{:last_org_admin, &1})
  end

  defp other_members_query(user_id) do
    from(x in OrganizationMember,
      where:
        x.organization_id == parent_as(:membership).organization_id and x.user_id != ^user_id,
      select: 1
    )
  end

  defp other_enabled_org_admins_query(user_id) do
    from(a in OrganizationMember,
      join: u in User,
      on: u.id == a.user_id and is_nil(u.disabled_at),
      where:
        a.organization_id == parent_as(:membership).organization_id and a.user_id != ^user_id and
          a.role == ^:org_admin,
      select: 1
    )
  end

  defp shared_board_blockers(%User{id: user_id}) do
    from(b in Board,
      as: :board,
      join: bu in BoardUser,
      on: bu.board_id == b.id and bu.user_id == ^user_id and bu.access == ^:owner,
      where:
        exists(
          from(o in BoardUser,
            where: o.board_id == parent_as(:board).id and o.user_id != ^user_id,
            select: 1
          )
        ),
      order_by: [asc: b.name, asc: b.id]
    )
    |> Repo.all()
    |> Enum.map(&{:shared_board, &1})
  end

  defp member_board_ids(%User{id: user_id}) do
    from(bu in BoardUser, where: bu.user_id == ^user_id, select: bu.board_id)
    |> Repo.all()
  end

  # Before the user row goes: its foreign key nilifies invited_by_id.
  defp revoke_sent_invitations(%User{id: user_id}) do
    Invitation.open_query()
    |> where([i], i.invited_by_id == ^user_id)
    |> Repo.update_all(set: [revoked_at: DateTime.utc_now(:second)])
  end

  # Before the user row goes: its foreign key nilifies owner_id, after which
  # nobody could edit or archive the target.
  defp archive_owned_targets(%User{id: user_id}) do
    from(t in DeliveryTarget, where: t.owner_id == ^user_id and is_nil(t.archived_at))
    |> Repo.update_all(set: [archived_at: DateTime.utc_now()])
  end

  # Before the user row goes: its foreign key would nilify owner_id, leaving a
  # program nobody could edit, archive or empty, holding other people's
  # targets so no other program could take them. Deleting it nilifies each
  # member target's program_id, which frees them.
  defp delete_owned_programs(%User{id: user_id}) do
    from(p in Program, where: p.owner_id == ^user_id)
    |> Repo.delete_all()
  end

  # RETURNING, so a session token issued while the password was being checked
  # is deleted and disconnected too.
  defp delete_user_tokens(%User{id: user_id}) do
    from(t in UserToken, where: t.user_id == ^user_id, select: t)
    |> Repo.delete_all()
  end

  defp report_deletion(%{user: user, tokens: tokens, cleared: cleared, board_ids: board_ids}) do
    AuditLog.event(:account_self_deleted, user_id: user.id)
    report_boards(user, cleared, board_ids)

    %{user: user, session_tokens: Enum.filter(tokens, &(&1.context == "session"))}
  end

  defp report_boards(user, %{deleted: deleted, rehomed: rehomed} = cleared, board_ids) do
    Enum.each(deleted, &BoardTelemetry.deleted({:ok, &1}, user))
    Workspaces.report_admin_grants(cleared.given_to_admin, user)

    rehomed_ids = Enum.map(rehomed, &elem(&1, 0))
    broadcast_changed(board_ids ++ rehomed_ids, MapSet.new(deleted, & &1.id))
  end

  defp broadcast_changed(board_ids, deleted_ids) do
    board_ids
    |> Enum.uniq()
    |> Enum.reject(&MapSet.member?(deleted_ids, &1))
    |> Enum.each(&broadcast_members_changed/1)
  end

  defp broadcast_members_changed(board_id) do
    Phoenix.PubSub.broadcast(
      Kanban.PubSub,
      "board:#{board_id}",
      {Kanban.Boards, :members_changed, board_id}
    )
  end
end
