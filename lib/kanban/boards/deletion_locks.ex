defmodule Kanban.Boards.DeletionLocks do
  @moduledoc """
  The rows a transaction locks before it deletes a board, so that deleting
  the board and deleting the account of someone named on it wait for each
  other instead of deadlocking.

  Deleting a user clears them from the rows that name them (the files they
  uploaded, the tasks they created) and deletes the rows that are theirs (a
  membership, an API token), in an order that matches no board delete's
  cascade. Each could hold a row the other needed next, and Postgres then
  aborted one of the two with `40P01`.

  An account deletion (`Kanban.Accounts.AccountDeletionLocks`) and SCIM
  deprovisioning lock invitations, then Organizations, then users, before they
  change anything. A board delete that takes the same three in the same order
  first either waits before it holds any row of the board, or makes the other
  wait there. The invitations are the ones to the board, which its delete
  clears.

  `Kanban.Boards.delete_board/2` calls `lock/1`, and then
  `Kanban.Boards.ContentLocks` for the board itself. An account deletion also
  deletes the person's own boards, so it key-share locks everyone named on them
  together with their user row (`Kanban.Accounts.AccountDeletion`). Undo import
  takes the locks with its own through `Kanban.Imports.AccountLocks`. Someone
  named on the board only after this read is locked with its content.
  """

  import Ecto.Query, only: [from: 2, union_all: 2]

  alias Kanban.Accounts.User
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.ApiTokens.ApiToken
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.RewriteFile
  alias Kanban.Notifications.Notification
  alias Kanban.Organizations.Organization
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment
  alias Kanban.Tasks.TaskHistory
  alias Kanban.Webhooks.Endpoint
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.InvitationRevocation

  # Every column that names a user on a row a board delete cascades to, with
  # the column that leads from the row towards the board.
  # test/kanban/boards/deletion_locks_test.exs compares the list with the
  # database's foreign keys.
  @named [
    {ActivityEvent, :owner_id, :board_id},
    {AgentSession, :owner_id, :board_id},
    {ApiToken, :user_id, :board_id},
    {BoardUser, :user_id, :board_id},
    {Endpoint, :created_by_id, :board_id},
    {Notification, :user_id, :board_id},
    {Rewrite, :left_in_jira_by_id, :board_id},
    {Rewrite, :signed_off_by_id, :board_id},
    {RewriteFile, :uploaded_by_id, :rewrite_id},
    {Task, :archived_by_id, :column_id},
    {Task, :assigned_to_id, :column_id},
    {Task, :completed_by_id, :column_id},
    {Task, :created_by_id, :column_id},
    {Task, :reviewed_by_id, :column_id},
    {TaskAttachment, :uploaded_by_id, :task_id},
    {TaskComment, :author_user_id, :task_id},
    {TaskHistory, :from_user_id, :task_id},
    {TaskHistory, :to_user_id, :task_id}
  ]

  @doc """
  Inside the transaction that deletes `board`, before any other lock: locks
  the invitations to the board, then key-share locks the Organization that
  owns the board's workspace, if one does, then every user the board's rows
  name, in id order.
  """
  @spec lock(Board.t()) :: :ok
  def lock(%Board{id: board_id}) do
    :ok = lock_invitations([board_id])

    organization_id =
      from(b in Board,
        join: w in assoc(b, :workspace),
        where: b.id == ^board_id,
        select: w.organization_id
      )
      |> Repo.one()

    key_share(organization_id, user_ids([board_id]))
  end

  @doc """
  Inside a transaction, before any other lock: locks the invitations to the
  boards with ids `board_ids`, accepted and revoked ones included, in id order.
  """
  @spec lock_invitations([integer()]) :: :ok
  def lock_invitations(board_ids) when is_list(board_ids),
    do: InvitationRevocation.lock([from(i in Invitation, where: i.board_id in ^board_ids)])

  @doc """
  Inside a transaction, after `lock_invitations/1` where that applies and
  before any other lock: key-share locks the Organization with id
  `organization_id`, unless it is nil, then the users whose ids the query
  `user_ids` selects, in id order.

  The Organization comes first because a member's account deletion holds the
  Organization row while it waits for its user row, and an audit row written
  later in the transaction needs a key-share lock on the Organization. The id
  order keeps two callers from deadlocking with each other.
  """
  @spec key_share(integer() | nil, Ecto.Query.t()) :: :ok
  def key_share(organization_id, %Ecto.Query{} = user_ids) do
    if organization_id, do: lock_organization(organization_id)

    from(u in User,
      where: u.id in subquery(user_ids),
      order_by: u.id,
      lock: "FOR KEY SHARE",
      select: u.id
    )
    |> Repo.all()

    :ok
  end

  @doc """
  A query of the ids of the users named on the boards with ids `board_ids`:
  members, uploaders, assignees, authors and everyone else whose account
  deletion changes a row that a delete of one of the boards deletes. An id
  can come up more than once, and nil too.
  """
  @spec user_ids([integer()]) :: Ecto.Query.t()
  def user_ids(board_ids) when is_list(board_ids) do
    @named
    |> Enum.map(fn {schema, field, key} -> named_by(schema, field, key, board_ids) end)
    |> Enum.reduce(&union_all(&2, ^&1))
  end

  @doc false
  @spec named_columns() :: [{module(), atom()}]
  def named_columns, do: Enum.map(@named, fn {schema, field, _key} -> {schema, field} end)

  defp named_by(schema, field, :board_id, board_ids),
    do: from(r in schema, where: r.board_id in ^board_ids, select: field(r, ^field))

  defp named_by(schema, field, key, board_ids) do
    from(r in schema,
      where: field(r, ^key) in subquery(parents(key, board_ids)),
      select: field(r, ^field)
    )
  end

  defp parents(:column_id, board_ids),
    do: from(c in Column, where: c.board_id in ^board_ids, select: c.id)

  defp parents(:rewrite_id, board_ids),
    do: from(r in Rewrite, where: r.board_id in ^board_ids, select: r.id)

  defp parents(:task_id, board_ids) do
    from(t in Task,
      where: t.column_id in subquery(parents(:column_id, board_ids)),
      select: t.id
    )
  end

  defp lock_organization(organization_id) do
    from(o in Organization,
      where: o.id == ^organization_id,
      lock: "FOR KEY SHARE",
      select: o.id
    )
    |> Repo.one()
  end
end
