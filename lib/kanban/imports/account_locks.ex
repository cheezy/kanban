defmodule Kanban.Imports.AccountLocks do
  @moduledoc """
  The account rows a transaction locks before it changes or deletes source
  files a Jira import's rewrites hold: Undo import (`Kanban.Imports.Undo`),
  Leave in Jira (`Kanban.Imports.Rewrites`) and sign-off
  (`Kanban.Imports.Rewrite.Writer`).

  Deleting a user sets `uploaded_by_id` to NULL on their source files, and on
  the files an import or a sign-off put on tasks, in an order that matches no
  delete of those files, so the two would deadlock. Holding the uploaders
  first makes one wait for the other.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.User
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Columns.Column
  alias Kanban.Imports.RewriteFile
  alias Kanban.Organizations.Organization
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Workspace

  @doc """
  Inside a transaction, before any other lock: key-share locks the
  Organization of `workspace`, if it has one, then every user who uploaded a
  file held by one of `rewrites`, a query of `Kanban.Imports.Rewrite` rows, or
  a file on a task of one of their boards or of the boards `board_ids`: an
  import copies files onto boards that have no rewrite too.

  The Organization comes first because a member's account deletion holds the
  Organization row while it waits for its user row, and the audit row written
  at the end needs a key-share lock on the Organization. The users are locked
  in id order, so two callers do not deadlock with each other.
  """
  @spec lock(Workspace.t(), Ecto.Queryable.t(), [integer()]) :: :ok
  def lock(%Workspace{organization_id: organization_id}, rewrites, board_ids \\ [])
      when is_list(board_ids) do
    if organization_id, do: lock_organization(organization_id)
    lock_uploaders(rewrites, board_ids)
  end

  defp lock_organization(organization_id) do
    from(o in Organization,
      where: o.id == ^organization_id,
      lock: "FOR KEY SHARE",
      select: o.id
    )
    |> Repo.one()
  end

  defp lock_uploaders(rewrites, board_ids) do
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
        where:
          c.board_id in ^board_ids or
            c.board_id in subquery(from(r in rewrites, select: r.board_id)),
        select: a.uploaded_by_id
      )

    from(u in User,
      where: u.id in subquery(source_uploader_ids) or u.id in subquery(task_uploader_ids),
      order_by: u.id,
      lock: "FOR KEY SHARE",
      select: u.id
    )
    |> Repo.all()

    :ok
  end
end
