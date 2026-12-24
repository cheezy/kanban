defmodule Kanban.Workspaces do
  @moduledoc """
  Workspaces and their members.

  A workspace is either personal or owned by an Organization:

    * **Personal** — `personal` true, no Organization, exactly one `:owner`
      row. Every user can have one; it is never listed in the UI.
    * **Org workspace** — `personal` false, owned by an Organization, no owner
      row. The Organization's org-admins manage it; other people reach it
      through a `:member` or `:guest` row.

  Who belongs to which Organization, and who is its org-admin, is read only
  through `Kanban.Organizations`, never from `User.type` (which marks a site
  admin, a different thing). The role is checked on every call, not only in
  the UI.

  Board authorization through workspaces lives in `Kanban.Workspaces.Policy`:
  an org-admin derives owner-equivalent access to the boards in their
  Organization's workspaces. Adding, re-roling and removing workspace members
  is in `Kanban.Workspaces.Members`; a removal cascades to their board
  memberships there (`Kanban.Workspaces.MembershipCascade`), and
  `Kanban.Workspaces.BoardMoves` moves a personal board into an org workspace.
  """

  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias Kanban.Accounts.User
  alias Kanban.Organizations
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo
  alias Kanban.Workspaces.BoardMoves
  alias Kanban.Workspaces.Listing
  alias Kanban.Workspaces.Members
  alias Kanban.Workspaces.PersonalCleanup
  alias Kanban.Workspaces.Workspace
  alias Kanban.Workspaces.WorkspaceMember

  @max_bigint 9_223_372_036_854_775_807

  @personal_workspace_name "Personal"

  @typedoc "A workspace, or its id as an integer or a string from a URL or form."
  @type workspace_ref :: Workspace.t() | integer() | String.t()

  @type member_error :: Members.member_error()

  @doc """
  Creates `user`'s personal workspace and its single owner row in one
  transaction.

  A user who already owns a workspace gets `{:error, changeset}` with an error
  on `:user_id`, and nothing is left behind — including when two calls race.
  Use `ensure_personal_workspace/1` when a concurrent first call is possible.

  ## Examples

      iex> create_personal_workspace(user)
      {:ok, %Workspace{personal: true}}

      iex> create_personal_workspace(user_with_a_personal_workspace)
      {:error, %Ecto.Changeset{}}

  """
  @spec create_personal_workspace(User.t()) :: {:ok, Workspace.t()} | {:error, Ecto.Changeset.t()}
  def create_personal_workspace(%User{id: user_id}) do
    Multi.new()
    |> Multi.insert(
      :workspace,
      Workspace.create_changeset(%{name: @personal_workspace_name}, true, nil)
    )
    |> Multi.insert(:owner, fn %{workspace: workspace} ->
      WorkspaceMember.changeset(workspace.id, user_id, :owner)
    end)
    |> Repo.transaction()
    |> handle_personal_workspace_result()
  end

  defp handle_personal_workspace_result({:ok, %{workspace: workspace}}), do: {:ok, workspace}

  defp handle_personal_workspace_result({:error, _step, changeset, _changes}),
    do: {:error, changeset}

  @doc """
  Returns `user`'s personal workspace, creating it with its owner row when they
  have none yet. Calling it again returns the same workspace and creates
  nothing.

  A user who already has one gets it from a plain read, with no lock. A user
  who has none is serialized per user: the check and the create run in one
  transaction that first locks the user's own `users` row, so two concurrent
  calls cannot both create. The second waits for the first to commit, then
  finds its workspace and returns it. When called inside an enclosing
  transaction, such as a board create, the lock joins it and is held until
  that transaction commits or rolls back; nothing else is locked, so other
  users never wait. Retrying after a failed insert would not work here, since
  that insert would already have aborted the enclosing transaction; taking
  the lock first avoids the failure instead.

  ## Examples

      iex> ensure_personal_workspace(user)
      {:ok, %Workspace{personal: true}}

  """
  @spec ensure_personal_workspace(User.t()) ::
          {:ok, Workspace.t()} | {:error, Ecto.Changeset.t()}
  def ensure_personal_workspace(%User{} = user) do
    case get_personal_workspace(user) do
      %Workspace{} = workspace -> {:ok, workspace}
      nil -> lock_and_ensure_personal_workspace(user)
    end
  end

  # Re-reads under the user's row lock, so a caller that waited sees the
  # workspace the winner committed (each statement takes a fresh snapshot
  # under READ COMMITTED). The lock key is the server-side user id.
  defp lock_and_ensure_personal_workspace(%User{} = user) do
    Repo.transaction(fn ->
      lock_user_row(user)

      case get_personal_workspace(user) do
        %Workspace{} = workspace -> workspace
        nil -> create_personal_workspace_or_rollback(user)
      end
    end)
  end

  defp create_personal_workspace_or_rollback(user) do
    case create_personal_workspace(user) do
      {:ok, workspace} -> workspace
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  # NO KEY UPDATE conflicts with itself, so concurrent callers for one user
  # queue up, but not with the key-share locks that foreign-key checks take,
  # so inserts elsewhere that reference this user do not wait. A missing user
  # locks nothing; the owner row's foreign key then fails the create.
  defp lock_user_row(%User{id: user_id}) do
    from(u in User, where: u.id == ^user_id, select: u.id, lock: "FOR NO KEY UPDATE")
    |> Repo.one()
  end

  @doc """
  Returns `user`'s personal workspace, or `nil` when they have none yet.
  """
  @spec get_personal_workspace(User.t()) :: Workspace.t() | nil
  def get_personal_workspace(%User{id: user_id}) do
    from(w in Workspace,
      join: m in assoc(w, :members),
      where: w.personal == true and m.user_id == ^user_id and m.role == ^:owner
    )
    |> Repo.one()
  end

  @doc """
  Deletes `user`'s personal workspace and its owner row.

  Returns `{:ok, nil}` when `user` has no personal workspace, and
  `{:error, :personal_workspace_has_boards}` when any board still belongs to
  it. The `boards.workspace_id` foreign key makes that refusal, so a board
  placed after a caller's own check is refused too, never stranded.

  Only the workspace `user` owns as personal is ever deleted, never an org
  workspace they are a member or guest of.

  Call it inside the transaction that deletes the user, before the user row
  goes: the owner row is deleted with the user, after which the workspace can
  no longer be found. A refusal leaves an enclosing transaction aborted, so
  roll back on any error.

  ## Examples

      iex> delete_personal_workspace(user)
      {:ok, %Workspace{personal: true}}

      iex> delete_personal_workspace(user_whose_workspace_holds_a_board)
      {:error, :personal_workspace_has_boards}

  """
  @spec delete_personal_workspace(User.t()) ::
          {:ok, Workspace.t() | nil} | {:error, :personal_workspace_has_boards}
  def delete_personal_workspace(%User{} = user) do
    case get_personal_workspace(user) do
      nil -> {:ok, nil}
      %Workspace{} = workspace -> delete_boardless_workspace(workspace)
    end
  end

  defp delete_boardless_workspace(workspace) do
    workspace
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.no_assoc_constraint(:boards)
    |> Repo.delete()
    |> case do
      {:ok, deleted} -> {:ok, deleted}
      {:error, %Ecto.Changeset{}} -> {:error, :personal_workspace_has_boards}
    end
  end

  @doc """
  Creates a workspace for `actor`'s Organization.

  Only an enabled org-admin may do this, read from the database. The
  Organization comes from `actor`'s own membership; only `:name` is read from
  `attrs`, so an `organization_id`, `personal` or slug in them is ignored. No
  owner row is created.

  ## Examples

      iex> create_org_workspace(%{name: "Design"}, org_admin)
      {:ok, %Workspace{personal: false}}

      iex> create_org_workspace(%{name: "Design"}, member)
      {:error, :unauthorized}

  """
  @spec create_org_workspace(map(), User.t()) ::
          {:ok, Workspace.t()} | {:error, :unauthorized | Ecto.Changeset.t()}
  def create_org_workspace(attrs, %User{} = actor) do
    with %OrganizationMember{role: :org_admin, organization_id: organization_id} <-
           Organizations.get_membership(actor),
         true <- Organizations.org_admin?(actor, organization_id) do
      attrs
      |> Workspace.create_changeset(false, organization_id)
      |> Repo.insert()
    else
      _not_an_enabled_org_admin -> {:error, :unauthorized}
    end
  end

  @doc """
  Returns the workspace with `id` when `actor` can reach it, else `nil`.

  `actor` reaches a personal workspace only as its owner, and an org workspace
  as an org-admin of its Organization or through a member or guest row. A
  disabled account, read from the database, reaches none. A workspace `actor`
  cannot reach looks exactly like one that does not exist.
  Archived workspaces are returned, and an `id` that is not a positive integer
  that fits the column (`nil`, `"abc"`, `"99999999999999999999"`) is `nil`.
  """
  @spec get_workspace(integer() | String.t() | nil, User.t()) :: Workspace.t() | nil
  def get_workspace(id, %User{} = actor) do
    with id when is_integer(id) <- parse_id(id),
         %Workspace{} = workspace <- id |> enabled_actor_query(actor) |> Repo.one(),
         true <- reachable?(workspace, actor) do
      workspace
    else
      _ -> nil
    end
  end

  # Ecto.Type.cast(:id, _) accepts nil and integers past bigint, and Repo.get/2
  # raises on both, so a URL-supplied id is bounded here before it is queried.
  defp parse_id(id) when is_integer(id) and id > 0 and id <= @max_bigint, do: id

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {int_id, ""} -> parse_id(int_id)
      _ -> nil
    end
  end

  defp parse_id(_id), do: nil

  defp reachable?(%Workspace{personal: true} = workspace, actor),
    do: get_member_role(workspace, actor) == :owner

  defp reachable?(%Workspace{organization_id: organization_id} = workspace, actor) do
    case Organizations.get_membership(actor) do
      %OrganizationMember{organization_id: ^organization_id, role: :org_admin} -> true
      %OrganizationMember{organization_id: ^organization_id} -> member_row?(workspace, actor)
      _other -> false
    end
  end

  defp member_row?(workspace, actor), do: get_member_role(workspace, actor) != nil

  # The workspace with `id`, only for an enabled `actor`: disabled_at is read
  # in the same query, as Organizations.org_admin?/2 reads it.
  defp enabled_actor_query(id, %User{id: actor_id}) do
    from(w in Workspace,
      join: u in User,
      on: u.id == ^actor_id and is_nil(u.disabled_at),
      where: w.id == ^id
    )
  end

  @doc "Lists the org workspaces `user` can reach. See `Kanban.Workspaces.Listing`."
  defdelegate list_workspaces_for_user(user), to: Listing

  @doc """
  `list_workspaces_for_user/1` for a caller that has already loaded `user`'s
  Organization membership. See `Kanban.Workspaces.Listing`.
  """
  defdelegate list_workspaces_for_membership(user, membership), to: Listing

  @doc """
  `list_workspaces_for_membership/2` returning `{membership, workspaces}` as
  one consistent pair under a concurrent membership change. See
  `Kanban.Workspaces.Listing`.
  """
  defdelegate list_workspaces_with_membership(user, membership), to: Listing

  @doc """
  Returns `user`'s role on `workspace` from their member row — `:owner`,
  `:member` or `:guest` — or `nil` when they have no row. An org-admin's
  standing is not a row and is not reported here.

  `workspace` is a `%Workspace{}` or its id; an id that is not a positive
  integer that fits the column gives `nil`, as in `get_workspace/2`.
  """
  @spec get_member_role(workspace_ref() | nil, User.t()) ::
          WorkspaceMember.role() | nil
  def get_member_role(workspace, %User{id: user_id}) do
    case workspace_id(workspace) do
      nil ->
        nil

      workspace_id ->
        from(m in WorkspaceMember,
          where: m.workspace_id == ^workspace_id and m.user_id == ^user_id,
          select: m.role
        )
        |> Repo.one()
    end
  end

  @doc "Adds a member to an org workspace. See `Kanban.Workspaces.Members.add_member/4`."
  defdelegate add_member(actor, workspace, user, role), to: Members

  @doc "Changes a workspace member's role. See `Kanban.Workspaces.Members.update_member_role/4`."
  defdelegate update_member_role(actor, workspace, user, role), to: Members

  @doc "Removes a workspace member. See `Kanban.Workspaces.Members.remove_member/3`."
  defdelegate remove_member(actor, workspace, user), to: Members

  @doc """
  Moves a board the actor owns from their personal workspace into one of their
  Organization's workspaces. See `Kanban.Workspaces.BoardMoves`.
  """
  defdelegate move_board_to_workspace(actor, board, workspace), to: BoardMoves

  @doc "Empties a user's personal workspace before deletion. See `Kanban.Workspaces.PersonalCleanup`."
  defdelegate clear_personal_boards(user), to: PersonalCleanup

  @doc "Queries the invitations into a user's personal workspace. See `Kanban.Workspaces.PersonalCleanup`."
  defdelegate personal_invitations(user), to: PersonalCleanup

  @doc "Lists the ids of a user's personal boards. See `Kanban.Workspaces.PersonalCleanup`."
  defdelegate personal_board_ids(user), to: PersonalCleanup

  @doc "Locks everyone named on a user's personal boards. See `Kanban.Workspaces.PersonalCleanup`."
  defdelegate lock_personal_board_users(user), to: PersonalCleanup

  @doc "Reports the boards a deletion gave to a site admin. See `Kanban.Workspaces.PersonalCleanup`."
  defdelegate report_admin_grants(grants, deleted_user), to: PersonalCleanup

  @doc "Lists a workspace's members. See `Kanban.Workspaces.Listing`."
  defdelegate list_members(actor, workspace), to: Listing

  @doc "Lists a workspace's boards the actor can see. See `Kanban.Workspaces.Listing`."
  defdelegate list_boards(actor, workspace), to: Listing

  @doc "Lists the boards the actor may move into a workspace. See `Kanban.Workspaces.Listing`."
  defdelegate list_movable_boards(actor), to: Listing

  defp workspace_id(%Workspace{id: id}), do: id
  defp workspace_id(id), do: parse_id(id)
end
