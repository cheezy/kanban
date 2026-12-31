defmodule Kanban.CommittedBoards do
  @moduledoc """
  Users and boards committed for real, for tests that need several Postgres
  sessions (`Kanban.LockSessions`). They are inserted straight through `Repo`,
  so they emit no telemetry and write no audit row.

  Every row carries `uniq`, by which `delete_committed/1` finds it. Name an
  Organization or a workspace of the test `committed_name(uniq)`, so it goes
  too.
  """

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts.User
  alias Kanban.ApiTokens.ApiToken
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.Notifications.Notification
  alias Kanban.Organizations.Organization
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.GoalProgressWorker
  alias Kanban.Repo
  alias Kanban.SCIM.ScimToken
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment
  alias Kanban.Workspaces.Workspace
  alias Kanban.Workspaces.WorkspaceMember

  @password "hello world!"

  @doc "The password of every `committed_user/2`."
  def committed_password, do: @password

  def committed_name(uniq), do: "Committed board #{uniq}"

  def committed_user(who, uniq) do
    Repo.insert!(%User{
      email: "committed-board-#{who}-#{uniq}@example.com",
      hashed_password: Bcrypt.hash_pwd_salt(@password),
      confirmed_at: DateTime.utc_now(:second)
    })
  end

  @doc """
  A board with two columns and a task on each. The last column's task is
  inserted first, so the database finds it first.
  """
  def committed_board(workspace, owner, uniq, task_fields \\ []) do
    board = Repo.insert!(%Board{name: committed_name(uniq), workspace_id: workspace.id})
    Repo.insert!(%BoardUser{board_id: board.id, user_id: owner.id, access: :owner})

    [first, last] =
      for {name, position} <- [{"First", 0}, {"Last", 1}],
          do: Repo.insert!(%Column{name: name, position: position, board_id: board.id})

    last = insert_task(last, task_fields)
    %{board: board, last: last, first: insert_task(first, task_fields)}
  end

  def insert_task(column, fields) do
    %Task{
      title: "Task",
      type: :work,
      priority: :medium,
      position: 0,
      identifier: "X#{System.unique_integer([:positive])}",
      column_id: column.id
    }
    |> struct!(fields)
    |> Repo.insert!()
  end

  def insert_comment(task), do: Repo.insert!(%TaskComment{task_id: task.id, content: "Hi"})

  def insert_token(board, user) do
    Repo.insert!(%ApiToken{
      name: "Agent",
      token_hash: "hash-#{System.unique_integer([:positive])}",
      board_id: board.id,
      user_id: user.id
    })
  end

  @doc """
  Deletes what was committed with `uniq`. For `on_exit`, which runs in its own
  process and needs its own connection. A board's rows go with it; the trigger
  queues its files' blobs, which never existed.
  """
  def delete_committed(uniq) do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    users = from(u in User, where: like(u.email, ^"committed-board-%-#{uniq}@example.com"))
    user_ids = users |> select([u], u.id) |> Repo.all()

    delete_notification_jobs(user_ids)
    delete_goal_progress_jobs(user_ids)
    delete_boards(uniq)
    delete_workspaces(user_ids, uniq)

    from(t in ScimToken, where: t.created_by_id in ^user_ids) |> Repo.delete_all()
    from(m in OrganizationMember, where: m.user_id in ^user_ids) |> Repo.delete_all()
    Repo.update_all(users, set: [managed_by_organization_id: nil])
    from(o in Organization, where: o.name == ^committed_name(uniq)) |> Repo.delete_all()
    Repo.delete_all(users)
  end

  # A notification's email job outlives the notification, and a later test that
  # drains the queue would run it. Runs first, while the notifications exist.
  defp delete_notification_jobs(user_ids) do
    ids = from(n in Notification, where: n.user_id in ^user_ids, select: n.id) |> Repo.all()

    from(j in Oban.Job,
      where: fragment("(?->>'notification_id')::bigint", j.args) in ^ids
    )
    |> Repo.delete_all()
  end

  # The same for a followed goal's progress, while the follows exist.
  defp delete_goal_progress_jobs(user_ids) do
    follows =
      from(f in GoalProgressFollower,
        join: d in assoc(f, :device),
        where: d.user_id in ^user_ids,
        select: {f.id, f.goal_id}
      )
      |> Repo.all()

    {follower_ids, goal_ids} = Enum.unzip(follows)

    from(j in Oban.Job,
      where: j.worker == ^Oban.Worker.to_string(GoalProgressWorker),
      where:
        fragment("(?->>'goal_id')::bigint", j.args) in ^goal_ids or
          fragment("(?->>'follower_id')::bigint", j.args) in ^follower_ids or
          fragment("(?->>'ended_follower_id')::bigint", j.args) in ^follower_ids
    )
    |> Repo.delete_all()
  end

  defp delete_boards(uniq) do
    {_count, ids} =
      from(b in Board, where: b.name == ^committed_name(uniq), select: b.id) |> Repo.delete_all()

    for id <- ids do
      from(d in BlobDeletion, where: like(d.storage_key, ^"boards/#{id}/%"))
      |> Repo.delete_all()
    end
  end

  defp delete_workspaces(user_ids, uniq) do
    {_count, personal_ids} =
      from(m in WorkspaceMember, where: m.user_id in ^user_ids, select: m.workspace_id)
      |> Repo.delete_all()

    from(w in Workspace, where: w.id in ^personal_ids or w.name == ^committed_name(uniq))
    |> Repo.delete_all()
  end
end
