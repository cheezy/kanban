defmodule Kanban.Tasks.DoneCreation do
  @moduledoc """
  The rule for creating a task or goal in a Done-stage column
  (`Kanban.Columns.Stage`, D523).

  On the website a person may record finished work, so the new task is stored
  completed with a completion time, as if it had been moved into Done
  (`complete/2`), and what follows such a move follows here too
  (`settle/2`). The API refuses the same request (`check_api/1`,
  `check_batch/1`): an agent must not record work as done without claiming it
  or running its hooks.

  A refusal is a changeset with a `:column_id` error, so the API renders it
  through its existing 422 shapes.
  """

  import Ecto.Changeset, only: [add_error: 3, change: 1, get_field: 2, put_change: 3]
  import Ecto.Query, only: [from: 2]

  alias Kanban.Columns.Column
  alias Kanban.Columns.Stage
  alias Kanban.Forecasts
  alias Kanban.Repo
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.Task

  @into_done "cannot be the Done column; send the column_id of an earlier column, then claim and complete the work"
  @batch_into_done "is the Done column, because the board has no Backlog or Ready column and Done is its first column; add a Backlog column to the board, or create each goal with POST /api/tasks and the column_id of another column"

  @doc """
  Makes `changeset`, a new task in `column`, completed when the column is Done.
  A completion time it already carries is kept. An invalid changeset is left as
  it is, so a refused form shows what the person entered.
  """
  @spec complete(Ecto.Changeset.t(), Column.t()) :: Ecto.Changeset.t()
  def complete(%Ecto.Changeset{valid?: true} = changeset, %Column{} = column) do
    if done?(column) do
      completed_at = get_field(changeset, :completed_at) || DateTime.utc_now(:second)

      changeset
      |> put_change(:status, :completed)
      |> put_change(:completed_at, completed_at)
    else
      changeset
    end
  end

  def complete(%Ecto.Changeset{} = changeset, %Column{}), do: changeset

  @doc """
  Runs what follows a move into Done for the saved `task` created on board
  `board_id`: the dependents of a parent goal it completed are unblocked, and
  the forecasts it changes are recomputed. Does nothing for a task that is not
  completed. The status decides, not the column, because the New task form can
  save a completed task in any column and such a task can finish its goal too.
  Call it after the create has committed.
  """
  @spec settle(Task.t(), integer()) :: :ok
  def settle(%Task{status: :completed} = task, board_id) do
    Dependencies.unblock_after_move(task, board_id)
    Forecasts.Worker.enqueue_for_completed_task(task)
  end

  def settle(%Task{}, _board_id), do: :ok

  @doc """
  The ids of the board's Done columns when `attrs` (string or atom keys) name
  the status completed, else `[]`. A completed child can move its goal to Done
  from any column, and the create may only do that while it holds Done's lock.
  """
  @spec done_column_ids(map(), integer()) :: [integer()]
  def done_column_ids(attrs, board_id) do
    if Map.get(attrs, :status, Map.get(attrs, "status")) in [:completed, "completed"] do
      board_columns = from(c in Column, where: c.board_id == ^board_id)

      for column <- Repo.all(board_columns),
          Stage.known_stage(column.name) == :done,
          do: column.id
    else
      []
    end
  end

  @doc "Refuses an API create in `column` when it is Done."
  @spec check_api(Column.t()) :: :ok | {:error, Ecto.Changeset.t()}
  def check_api(%Column{} = column), do: check(column, @into_done)

  @doc """
  As `check_api/1`, for the batch endpoint, which takes no `column_id` and so
  needs other words.
  """
  @spec check_batch(Column.t()) :: :ok | {:error, Ecto.Changeset.t()}
  def check_batch(%Column{} = column), do: check(column, @batch_into_done)

  defp check(column, message) do
    if done?(column),
      do: {:error, {%{}, %{column_id: :integer}} |> change() |> add_error(:column_id, message)},
      else: :ok
  end

  defp done?(column), do: Stage.for_column(column) == :done
end
