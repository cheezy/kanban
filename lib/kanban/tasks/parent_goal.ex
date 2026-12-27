defmodule Kanban.Tasks.ParentGoal do
  @moduledoc """
  Resolves the `parent_goal` identifier of `POST /api/tasks` to the open goal a
  new task joins (W3311).

  A goal is open when it is a goal on the given board that is not archived, is
  not Done (by its status or by its column), and is not waiting for its
  `after_goal` result. That hook runs for finished work, and a successful
  result, or `Kanban.AfterGoal.GraceWorker` when none arrives, moves the goal
  to Done. A goal whose last attempt failed waits, and refuses new tasks, until
  a success is reported or a person closes it. That holds even when the board
  gave the goal new work while it waited, which keeps it out of Done until that
  work is finished.

  `resolve/2` answers before anything is written, and `check_placement/3` then
  refuses a task the goal could not hold: one created in the Done column, which
  would finish the goal over an open task, and one whose dependencies wait for
  the goal, since each would wait for the other. `lock_open/2` repeats the first
  check inside the create's transaction, so a goal archived, finished or deleted
  in between is refused too.

  Refusals are changesets carrying a `:parent_goal` error, so the API renders
  them through its existing 422 shape. A goal on another board is reported in
  exactly the words used for one that does not exist, and the value the client
  sent is never echoed, so the answer reveals nothing about other boards.
  """

  import Ecto.Changeset, only: [add_error: 3, change: 1]
  import Ecto.Query, only: [from: 2]

  alias Kanban.Columns.Column
  alias Kanban.Columns.Stage
  alias Kanban.Repo
  alias Kanban.Tasks.BoardLookup
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.Task

  @invalid_shape "must be a goal identifier given as a string, for example \"G344\""
  @not_found "does not match a goal on this board; use the goal's exact identifier, for example \"G344\""
  @not_a_goal "names a task that is not a goal"
  @archived "names an archived goal; choose an open goal"
  @done "names a goal that is already Done; choose an open goal"
  @awaiting_after_goal "names a goal that is waiting for its after_goal result and then moves to Done; choose another open goal"
  @into_done "cannot be used to create a task in the Done column; send the column_id of an earlier column"
  @circular "names a goal that this task's dependencies wait for, so neither could ever finish; remove that dependency"
  @on_a_goal "cannot be set when creating a goal; a goal cannot be inside another goal"

  @type result :: {:ok, Task.t()} | {:error, Ecto.Changeset.t()}

  @doc """
  The open goal `identifier` names on board `board_id`.

  `identifier` is raw client input. Anything but a non-blank string PostgreSQL
  can hold is refused without a query. The match is exact, as it is for
  `dependencies`: `"g344"` and `" G344 "` name no goal.
  """
  @spec resolve(term(), integer()) :: result()
  def resolve(identifier, board_id) do
    if valid_identifier?(identifier),
      do: identifier |> BoardLookup.get_task_by_identifier_with_column(board_id) |> check_open(),
      else: refuse(@invalid_shape)
  end

  @doc """
  Whether the open `goal` can hold a new task created in `column` with the
  given `dependencies`.

  `dependencies` is raw client input. A value or an entry that is not text
  PostgreSQL can hold is left for the task's changeset to refuse.
  """
  @spec check_placement(Task.t(), Column.t(), term()) :: result()
  def check_placement(%Task{} = goal, %Column{} = column, dependencies) do
    cond do
      Stage.known_stage(column.name) == :done -> refuse(@into_done)
      waits_for_goal?(dependencies, goal, column.board_id) -> refuse(@circular)
      true -> {:ok, goal}
    end
  end

  @doc """
  Locks the goal `goal_id` until the surrounding transaction ends and checks
  that it is still open on board `board_id`.

  Every write that archives, finishes, moves or deletes the goal needs its row,
  so one that came first is seen here, and one that comes later waits and then
  sees the new task. `FOR NO KEY UPDATE` rather than a share lock, because the
  create may move the goal afterwards and two sharers would deadlock on that
  upgrade. The row is read again after the lock, so a goal another writer moved
  to a different column while this one waited is still found.
  """
  @spec lock_open(integer(), integer()) :: result()
  def lock_open(goal_id, board_id) do
    lock_query =
      from(t in Task, where: t.id == ^goal_id, select: t.id, lock: "FOR NO KEY UPDATE")

    Repo.one(lock_query)

    goal_id |> BoardLookup.get_task_with_column(board_id) |> check_open()
  end

  @doc """
  The refusal of a `parent_goal` sent while creating a goal.
  """
  @spec goal_create_error() :: Ecto.Changeset.t()
  def goal_create_error, do: error_changeset(@on_a_goal)

  defp valid_identifier?(identifier) when is_binary(identifier) do
    String.valid?(identifier) and String.trim(identifier) != "" and
      not String.contains?(identifier, <<0>>)
  end

  defp valid_identifier?(_identifier), do: false

  defp waits_for_goal?(dependencies, goal, board_id) when is_list(dependencies) do
    dependencies
    |> Enum.filter(&valid_identifier?/1)
    |> Dependencies.waits_for?(goal.identifier, board_id)
  end

  defp waits_for_goal?(_dependencies, _goal, _board_id), do: false

  defp check_open(nil), do: refuse(@not_found)
  defp check_open(%Task{type: type}) when type != :goal, do: refuse(@not_a_goal)

  defp check_open(%Task{archived_at: archived_at}) when not is_nil(archived_at),
    do: refuse(@archived)

  defp check_open(%Task{} = goal) do
    cond do
      done?(goal) -> refuse(@done)
      goal.after_goal_status == :pending -> refuse(@awaiting_after_goal)
      true -> {:ok, goal}
    end
  end

  # Both are read because they can differ: renaming a column to Done leaves the
  # status of its goals open.
  defp done?(goal),
    do: goal.status == :completed or Stage.known_stage(goal.column.name) == :done

  defp refuse(message), do: {:error, error_changeset(message)}

  defp error_changeset(message),
    do: {%{}, %{parent_goal: :string}} |> change() |> add_error(:parent_goal, message)
end
