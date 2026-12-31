defmodule Kanban.Attachments.Lookup do
  @moduledoc """
  The reads behind `Kanban.Attachments`: which board a task, a comment or an
  attachment is on, and one attachment. Nothing here checks a plan, and only
  `fetch_on_task/4` checks who is reading, so only that context calls these,
  after or as part of its own checks.

  Every function answers `{:ok, value}` or `{:error, :not_found}`.
  """

  import Ecto.Query, warn: false

  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment
  alias Kanban.Workspaces.Policy

  @doc "The id of the board the task `task_id` is on."
  @spec board_id_for_task(integer()) :: {:ok, integer()} | {:error, :not_found}
  def board_id_for_task(task_id) do
    Task
    |> join(:inner, [t], c in assoc(t, :column))
    |> where([t], t.id == ^task_id)
    |> select([_t, c], c.board_id)
    |> Repo.one()
    |> found()
  end

  @doc "The id of the board the comment `comment_id`'s task is on."
  @spec board_id_for_comment(integer()) :: {:ok, integer()} | {:error, :not_found}
  def board_id_for_comment(comment_id) do
    TaskComment
    |> join(:inner, [c], t in assoc(c, :task))
    |> join(:inner, [_c, t], col in assoc(t, :column))
    |> where([c], c.id == ^comment_id)
    |> select([_c, _t, col], col.board_id)
    |> Repo.one()
    |> found()
  end

  @doc """
  The id of the board the attachment `attachment_id`'s task is on. It comes
  from the task's column, so it is always the board the task lives on now.
  """
  @spec board_id_for_attachment(integer()) :: {:ok, integer()} | {:error, :not_found}
  def board_id_for_attachment(attachment_id) do
    TaskAttachment
    |> join(:inner, [a], t in assoc(a, :task))
    |> join(:inner, [_a, t], col in assoc(t, :column))
    |> where([a], a.id == ^attachment_id)
    |> select([_a, _t, col], col.board_id)
    |> Repo.one()
    |> found()
  end

  @doc "The attachment with this id, on any task."
  @spec fetch(integer()) :: {:ok, TaskAttachment.t()} | {:error, :not_found}
  def fetch(attachment_id), do: TaskAttachment |> Repo.get(attachment_id) |> found()

  @doc """
  The attachment with this id when it is a file of `task_id`, that task is on
  `board_id`, and the user `user_id` can read that board, all in one read.

  An id guessed across tasks or boards is not found, and neither is a file
  whose task moved to another board, or whose reader lost access, since the
  context checked the board's plan and the reader's rights.
  """
  @spec fetch_on_task(integer(), integer(), integer(), integer()) ::
          {:ok, TaskAttachment.t()} | {:error, :not_found}
  def fetch_on_task(attachment_id, task_id, board_id, user_id) do
    from(a in TaskAttachment,
      join: t in assoc(a, :task),
      join: c in assoc(t, :column),
      join: readable in subquery(Policy.accessible_board_ids(user_id)),
      on: readable.board_id == c.board_id,
      where: a.id == ^attachment_id and a.task_id == ^task_id and c.board_id == ^board_id
    )
    |> Repo.one()
    |> found()
  end

  defp found(nil), do: {:error, :not_found}
  defp found(value), do: {:ok, value}
end
