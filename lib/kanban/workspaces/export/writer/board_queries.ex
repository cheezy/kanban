defmodule Kanban.Workspaces.Export.Writer.BoardQueries do
  @moduledoc """
  The query for each of a board's entity files in a workspace export
  (`Kanban.Workspaces.Export.Writer`), ordered by id so the archive is
  stable. The Writer streams each one inside its snapshot transaction.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.Labels.Label
  alias Kanban.Labels.TaskLabel
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment
  alias Kanban.Tasks.TaskHistory

  @doc "The rows of `entity` on the board `board_id`, for `Repo.stream/2`."
  @spec board_query(atom(), pos_integer()) :: Ecto.Query.t()
  def board_query(:boards, board_id), do: from(b in Board, where: b.id == ^board_id)

  def board_query(:columns, board_id),
    do: from(c in Column, where: c.board_id == ^board_id, order_by: c.id)

  def board_query(:labels, board_id),
    do: from(l in Label, where: l.board_id == ^board_id, order_by: l.id)

  def board_query(:board_users, board_id),
    do: from(bu in BoardUser, where: bu.board_id == ^board_id, order_by: bu.id)

  def board_query(:tasks, board_id) do
    from t in Task,
      join: c in Column,
      on: c.id == t.column_id,
      where: c.board_id == ^board_id,
      order_by: t.id
  end

  def board_query(:task_labels, board_id) do
    from tl in TaskLabel,
      join: t in Task,
      on: t.id == tl.task_id,
      join: c in Column,
      on: c.id == t.column_id,
      where: c.board_id == ^board_id,
      order_by: tl.id,
      select: %{task_id: tl.task_id, label_id: tl.label_id}
  end

  def board_query(:comments, board_id), do: task_child_query(TaskComment, board_id)
  def board_query(:task_history, board_id), do: task_child_query(TaskHistory, board_id)
  def board_query(:attachments, board_id), do: task_child_query(TaskAttachment, board_id)

  defp task_child_query(schema, board_id) do
    from r in schema,
      join: t in Task,
      on: t.id == r.task_id,
      join: c in Column,
      on: c.id == t.column_id,
      where: c.board_id == ^board_id,
      order_by: r.id
  end
end
