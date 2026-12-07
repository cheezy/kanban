defmodule Kanban.Workspaces.BoardMoves do
  @moduledoc """
  Moving a personal board into an Organization workspace (D8).

  An org-admin who owns a board in their personal workspace can move it into
  one of their Organization's unarchived workspaces. That lifts the free-board
  member cap and unlocks paid features on the board, because whether a board
  is paid is derived from its workspace's Organization (`Kanban.Plans`).

  The move changes `boards.workspace_id`, revokes the board's open board-only
  invitations and disables its webhook endpoints created by anyone outside
  the target Organization:

    * Every user with a `board_users` row on the board must already be a
      member of the target Organization, or the move is refused with
      `{:error, {:non_members, users}}` naming them. Only Organization members
      may be added to an org board (`Kanban.Boards.OrgBoardMembers`), so a move
      may not bring anyone else in (decided 2026-10-20). The owner removes them
      from the board, or invites them to the workspace, first.
    * `board_users` rows are kept as they are, so every member keeps their
      access, and nobody is added to the Organization.
    * Every open board-only invitation for the board is revoked in the same
      transaction. Such an invitation grants board access without
      Organization membership, so accepting it on an org board would skip the
      one-Organization check and the `:org_member_added` audit. An org-admin
      re-invites through the workspace instead, which sends a workspace
      invitation. Acceptance also refuses a board-only invitation whose board
      is no longer in a personal workspace, for invitations an earlier move
      left open (`Kanban.Workspaces.InvitationAcceptance`).
    * Every enabled webhook endpoint on the board whose creator is not a
      member of the target Organization, or is gone, is disabled in the same
      transaction (`Kanban.Webhooks.pause_outside_endpoints/2`), so the
      board's events stop reaching a URL an outsider chose. The owner can
      re-enable it, which makes them its creator.
    * The board's attachments must fit in what the target Organization has
      left of its attachment quota, or the move is refused with
      `{:error, {:quota_exceeded, sizes}}` naming the board's bytes, what is
      left and the shortfall (`Kanban.Attachments.Usage.check_board_move/2`).
      A board without attachments is never refused for storage. Without this
      check a move took an Organization past its quota, and every upload into
      it was then refused (G488 exploratory campaign, decided 2026-11-02).
    * The same update sets `organization_joined_at` to now, which starts the
      board's 7-day archived task retention grace
      (`Kanban.Organizations.ArchivedTaskCutoffs`): until it ends the board
      keeps whichever of the site setting and the Organization's period
      keeps archived tasks longer, so a move never deletes its history
      overnight. Nothing else sets it.
    * There is no move back to a personal workspace, and none between org
      workspaces (no downgrade).

  Every check runs inside one transaction, against rows re-read and locked
  there. The board's open board-only invitations are locked first, then the
  target Organization's row (FOR SHARE), then the board: the order acceptance
  uses (invitation, Organization, board), so an acceptance of one of the
  invitations and the move take their locks in the same order. The
  Organization lock serializes the members check with an Organization
  membership removal, which locks that row FOR UPDATE: a removal that commits
  first is seen by the check, and one that starts later waits for the move and
  then removes the moved board's row with the others. An owner's add to the
  board waits on the board lock, so it is seen by the check or refused as
  `:board_moved`.

  The quota check takes the target Organization's attachment advisory lock
  last, after every row lock, as an upload takes it last after its own row
  locks. So a move and an upload into another board of the Organization
  serialize on that lock without waiting on each other's rows, and the quota
  re-check of whichever comes second sees the other's bytes. An upload to the
  board being moved key-share locks the board row, which the move locks FOR
  UPDATE, so it either commits first (and its bytes are counted) or waits and
  then counts against the Organization.

    * The actor needs their own `board_users` **owner** row on the board.
      Owning the personal workspace the board sits in is not enough: the W2217
      backfill placed ownerless and memberless boards in other users' personal
      workspaces, and derived org-admin access does not count either.
    * The board must be in the actor's personal workspace.
    * The target must be an unarchived org workspace whose Organization the
      actor is an enabled org-admin of. Any other workspace, including one of
      another Organization, is refused like a missing one.

  After commit, `{Kanban.Boards, :members_changed, board_id}` is broadcast on
  `"board:<id>"`, so an open members screen recomputes
  `Kanban.Boards.member_cap_status/1` and drops the cap line. The board's
  members and the target Organization's org-admins are then signalled on
  their own topics (`Kanban.Boards.AccessSignal.board_gained/1`): the
  org-admins gain it through derived access and the members may find it
  unlocked, and neither is subscribed to its board topic yet (D466). A
  refused move signals nobody.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.User
  alias Kanban.Attachments.Usage
  alias Kanban.Boards.AccessSignal
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Organizations
  alias Kanban.Organizations.CodeDiffPolicy
  alias Kanban.Organizations.Organization
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo
  alias Kanban.Webhooks
  alias Kanban.Workspaces
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.Workspace

  @max_bigint 9_223_372_036_854_775_807

  @type error ::
          :not_found
          | :not_owner
          | :not_in_personal_workspace
          | {:non_members, [User.t()]}
          | {:quota_exceeded,
             %{
               board_bytes: pos_integer(),
               available_bytes: non_neg_integer(),
               shortfall_bytes: pos_integer()
             }}

  @doc """
  Moves `board` into the org workspace `workspace`. Both are structs or ids and
  are re-read from the database.

  Returns `{:ok, board}` with the new `workspace_id`, or:

    * `{:error, :not_found}` — no such board, or a workspace the actor cannot
      move boards into (missing, personal, archived, another Organization's, or
      one whose Organization the actor is not an org-admin of).
    * `{:error, :not_owner}` — the actor has no `board_users` owner row on it.
    * `{:error, :not_in_personal_workspace}` — the board is not in the actor's
      personal workspace (for example it is already in an org workspace).
    * `{:error, {:non_members, users}}` — these users, ordered by id, hold a
      row on the board but are not members of the target Organization.
    * `{:error, {:quota_exceeded, sizes}}` — the board's attachments
      (`sizes.board_bytes`) do not fit in what the Organization has left
      (`sizes.available_bytes`); `sizes.shortfall_bytes` is the difference.

  A successful move revokes the board's open board-only invitations and
  disables its endpoints created outside the Organization. When the
  Organization refuses code diffs, it also clears the board's stored diffs
  (`Kanban.Organizations.CodeDiffPolicy`, W2991). A refusal changes
  nothing.

  ## Examples

      iex> move_board_to_workspace(org_admin, board, workspace)
      {:ok, %Board{}}

      iex> move_board_to_workspace(org_admin, board, other_org_workspace)
      {:error, :not_found}

  """
  @spec move_board_to_workspace(User.t(), Board.t() | integer() | String.t(), term()) ::
          {:ok, Board.t()} | {:error, error()}
  def move_board_to_workspace(%User{} = actor, board, workspace) do
    fn -> move_locked(actor, id_of(board), id_of(workspace)) end
    |> Repo.transaction()
    |> broadcast_move()
  end

  defp move_locked(actor, board_id, workspace_id) do
    with {:ok, board, target} <- lock_move(actor, board_id, workspace_id),
         :ok <- check_move(board, target),
         {:ok, moved} <- place_board(board, target) do
      moved
    else
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  # Members first, then storage: a board with outsiders is refused for them.
  # The storage check takes the Organization's attachment advisory lock, so it
  # comes after every row lock.
  defp check_move(board, target) do
    with :ok <- check_members_in_organization(board, target),
         do: Usage.check_board_move(board.id, target.organization_id)
  end

  # Invitations, Organization, board, target workspace: the lock order the
  # moduledoc describes.
  defp lock_move(actor, board_id, workspace_id) do
    with :ok <- lock_board_invitations(board_id),
         :ok <- lock_target_organization(workspace_id),
         {:ok, board} <- lock_movable_board(board_id, actor),
         {:ok, target} <- lock_target(workspace_id, actor) do
      {:ok, board, target}
    end
  end

  defp open_board_invitations(board_id) do
    from(i in Invitation.open_query(), where: i.board_id == ^board_id and is_nil(i.role))
  end

  defp lock_board_invitations(nil), do: :ok

  defp lock_board_invitations(board_id) do
    board_id
    |> open_board_invitations()
    |> lock("FOR UPDATE")
    |> select([i], i.id)
    |> Repo.all()

    :ok
  end

  # FOR SHARE: membership removals lock the row FOR UPDATE. A workspace's
  # Organization never changes, so reading it before the lock is safe.
  defp lock_target_organization(nil), do: :ok

  defp lock_target_organization(workspace_id) do
    organization_ids =
      from(w in Workspace,
        where: w.id == ^workspace_id and not is_nil(w.organization_id),
        select: w.organization_id
      )

    from(o in Organization,
      where: o.id in subquery(organization_ids),
      lock: "FOR SHARE",
      select: o.id
    )
    |> Repo.all()

    :ok
  end

  defp check_members_in_organization(%Board{id: board_id}, %Workspace{organization_id: org_id}) do
    org_members =
      from(m in OrganizationMember, where: m.organization_id == ^org_id, select: m.user_id)

    from(u in User,
      join: bu in BoardUser,
      on: bu.user_id == u.id,
      where: bu.board_id == ^board_id and u.id not in subquery(org_members),
      order_by: u.id
    )
    |> Repo.all()
    |> case do
      [] -> :ok
      non_members -> {:error, {:non_members, non_members}}
    end
  end

  defp revoke_board_invitations(%Board{id: board_id}) do
    now = DateTime.utc_now(:second)

    board_id
    |> open_board_invitations()
    |> Repo.update_all(set: [revoked_at: now, updated_at: now])
  end

  defp place_board(board, target) do
    with {:ok, moved} <-
           board
           |> Ecto.Changeset.change(
             workspace_id: target.id,
             organization_joined_at: DateTime.utc_now(:second)
           )
           |> Repo.update() do
      revoke_board_invitations(moved)
      Webhooks.pause_outside_endpoints(moved.id, target.organization_id)
      CodeDiffPolicy.clear_board_diffs_if_refused(moved.id)
      {:ok, moved}
    end
  end

  defp lock_movable_board(board_id, actor) do
    with {:ok, board} <- lock_board(board_id),
         :ok <- check_movable(board, actor),
         do: {:ok, board}
  end

  defp lock_board(nil), do: {:error, :not_found}

  defp lock_board(board_id) do
    case from(b in Board, where: b.id == ^board_id, lock: "FOR UPDATE") |> Repo.one() do
      %Board{} = board -> {:ok, board}
      nil -> {:error, :not_found}
    end
  end

  defp check_movable(board, actor) do
    with :ok <- check_owner_row(board, actor) do
      check_in_personal_workspace(board, actor)
    end
  end

  defp check_owner_row(%Board{id: board_id}, %User{id: user_id}) do
    if from(bu in BoardUser,
         where: bu.board_id == ^board_id and bu.user_id == ^user_id and bu.access == ^:owner
       )
       |> Repo.exists?(),
       do: :ok,
       else: {:error, :not_owner}
  end

  defp check_in_personal_workspace(%Board{workspace_id: workspace_id}, actor) do
    case Workspaces.get_personal_workspace(actor) do
      %Workspace{id: ^workspace_id} -> :ok
      _other -> {:error, :not_in_personal_workspace}
    end
  end

  # FOR SHARE serializes against OrgWorkspaces' archive, which locks the row
  # FOR UPDATE and then checks that the workspace holds no boards.
  defp lock_target(nil, _actor), do: {:error, :not_found}

  defp lock_target(workspace_id, actor) do
    from(w in Workspace,
      where: w.id == ^workspace_id and w.personal == false and is_nil(w.archived_at),
      lock: "FOR SHARE"
    )
    |> Repo.one()
    |> case do
      %Workspace{organization_id: org_id} = target when is_integer(org_id) ->
        if Organizations.org_admin?(actor, org_id),
          do: {:ok, target},
          else: {:error, :not_found}

      _missing ->
        {:error, :not_found}
    end
  end

  defp broadcast_move({:ok, %Board{id: board_id}} = result) do
    Phoenix.PubSub.broadcast(
      Kanban.PubSub,
      "board:#{board_id}",
      {Kanban.Boards, :members_changed, board_id}
    )

    AccessSignal.board_gained(board_id)
    result
  end

  defp broadcast_move({:error, _reason} = error), do: error

  defp id_of(%{id: id}), do: parse_id(id)
  defp id_of(id), do: parse_id(id)

  defp parse_id(id) when is_integer(id) and id > 0 and id <= @max_bigint, do: id

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {int_id, ""} -> parse_id(int_id)
      _ -> nil
    end
  end

  defp parse_id(_id), do: nil
end
