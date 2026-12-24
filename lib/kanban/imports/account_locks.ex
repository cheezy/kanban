defmodule Kanban.Imports.AccountLocks do
  @moduledoc """
  The account rows a transaction locks before it changes or deletes source
  files a Jira import's rewrites hold: Undo import (`Kanban.Imports.Undo`),
  Leave in Jira (`Kanban.Imports.Rewrites`) and sign-off
  (`Kanban.Imports.Rewrite.Writer`).

  Deleting a user sets `uploaded_by_id` to NULL on their source files, and on
  the files an import or a sign-off put on tasks, in an order that matches no
  delete of those files, so the two would deadlock. Holding the uploaders
  first makes one wait for the other. Undo import also deletes whole boards,
  so it holds the invitations to them and everyone named on them, as any
  board delete does (`Kanban.Boards.DeletionLocks`).
  """

  import Ecto.Query, only: [from: 2, union_all: 2]

  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards.DeletionLocks
  alias Kanban.Columns.Column
  alias Kanban.Imports.RewriteFile
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Workspace

  @doc """
  Inside a transaction, before any other lock: locks the invitations to the
  boards `board_ids`, the ones the caller deletes, then key-share locks the
  Organization of `workspace`, if it has one, then every user who uploaded a
  file held by one of `rewrites`, a query of `Kanban.Imports.Rewrite` rows, or
  a file on a task of one of their boards, and every user named on the boards
  `board_ids`.

  `Kanban.Boards.DeletionLocks.key_share/2` takes the locks and says why they
  come in that order.
  """
  @spec lock(Workspace.t(), Ecto.Queryable.t(), [integer()]) :: :ok
  def lock(%Workspace{organization_id: organization_id}, rewrites, board_ids \\ [])
      when is_list(board_ids) do
    :ok = DeletionLocks.lock_invitations(board_ids)
    user_ids = union_all(uploader_ids(rewrites), ^DeletionLocks.user_ids(board_ids))
    DeletionLocks.key_share(organization_id, user_ids)
  end

  defp uploader_ids(rewrites) do
    source_uploader_ids =
      from(f in RewriteFile,
        where: f.rewrite_id in subquery(from(r in rewrites, select: r.id)),
        select: f.uploaded_by_id
      )

    task_uploader_ids =
      from(a in TaskAttachment,
        join: t in Task,
        on: t.id == a.task_id,
        join: c in Column,
        on: c.id == t.column_id,
        where: c.board_id in subquery(from(r in rewrites, select: r.board_id)),
        select: a.uploaded_by_id
      )

    union_all(source_uploader_ids, ^task_uploader_ids)
  end
end
