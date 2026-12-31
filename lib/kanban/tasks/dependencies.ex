defmodule Kanban.Tasks.Dependencies do
  @moduledoc """
  Dependency management for tasks.

  Handles blocking status updates, circular dependency validation, the check
  that every dependency names a task on the task's own board, dependency tree
  traversal, and dependent task queries.
  """

  import Ecto.Query, warn: false

  alias Kanban.Columns.Column
  alias Kanban.Columns.Stage
  alias Kanban.Push.GoalProgressQueue
  alias Kanban.Repo
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.GoalTelemetry
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit

  @doc """
  Updates a task's blocked status based on its dependencies.

  Sets status to :blocked if any dependencies are incomplete. A blocked task
  whose dependencies are all complete is unblocked: :in_progress in a column of
  that stage (`Kanban.Columns.Stage`), where an agent may hold it, and :open
  anywhere else. Any other status stands, as does that of a task with no
  dependencies.
  """
  def update_task_blocking_status(task) do
    task = Repo.preload(task, [:column])

    case task.dependencies || [] do
      [] -> {:ok, task}
      dependencies -> put_status(task, status_under(task, dependencies))
    end
  end

  @doc """
  The task as it stands once an edit of its dependencies has settled its
  blocked status.

  Unlike `update_task_blocking_status/1`, this unblocks a blocked task whose
  dependencies the edit cleared: nothing it waits for can complete later and do
  so. A status set in the same edit stands then.

  The edit may have loaded the task before another person moved it, so its status
  and column are read again first: a task completed meanwhile stays completed
  (D523).
  """
  @spec settle_after_edit(Task.t(), Ecto.Changeset.t()) :: Task.t()
  def settle_after_edit(%Task{} = task, %Ecto.Changeset{changes: changes}) do
    task = with_stored_state(task)

    result =
      if task.status == :blocked and task.dependencies in [nil, []] and
           not Map.has_key?(changes, :status),
         do: unblock(task),
         else: update_task_blocking_status(task)

    case result do
      {:ok, settled} -> settled
      {:error, _changeset} -> task
    end
  end

  defp with_stored_state(task) do
    stored =
      Task
      |> where([t], t.id == ^task.id)
      |> select([t], map(t, [:status, :completed_at, :column_id, :position]))
      |> Repo.one!()

    task |> Map.merge(stored) |> Repo.preload(:column, force: true)
  end

  defp unblock(task) do
    task = Repo.preload(task, [:column])
    put_status(task, unblocked_status(task))
  end

  @doc """
  The status of `task` once its claim is given up and it lies in `column`, its
  board's Ready column (D530): :blocked while a dependency is unfinished, :open
  otherwise. A blocked task with no dependencies stays blocked, since somebody
  set that by hand.

  Only reads, so the release can call it inside its own transaction.
  """
  @spec status_when_released(Task.t(), Column.t()) :: :open | :blocked
  def status_when_released(%Task{} = task, %Column{} = column) do
    status = if task.status == :blocked, do: :blocked, else: :open

    case task.dependencies || [] do
      [] -> status
      dependencies -> status_under(%{task | status: status, column: column}, dependencies)
    end
  end

  @doc """
  The status of `task`, whose column is loaded, once it waits for `dependencies`:
  :blocked while one is unfinished, and no longer :blocked when none is.
  """
  @spec status_under(Task.t(), [String.t()]) :: atom()
  def status_under(%Task{status: :completed}, _dependencies), do: :completed

  def status_under(task, dependencies) do
    cond do
      get_incomplete_dependencies(dependencies, task.column.board_id) != [] -> :blocked
      task.status == :blocked -> unblocked_status(task)
      true -> task.status
    end
  end

  defp unblocked_status(task),
    do: if(Stage.for_column(task.column) == :in_progress, do: :in_progress, else: :open)

  defp put_status(%Task{status: status} = task, status), do: {:ok, task}

  defp put_status(task, status) do
    with {:ok, updated_task} <- task |> Ecto.Changeset.change(%{status: status}) |> Repo.update() do
      board_id = task.column.board_id

      # An approval unblocks inside its transaction, so this waits for the commit.
      AfterCommit.defer(fn ->
        message = {:task_updated, updated_task}
        Phoenix.PubSub.broadcast(Kanban.PubSub, "board:#{board_id}", message)
        Broadcaster.broadcast_agent_event(updated_task, :claimed_task_changed, board_id)
        GoalProgressQueue.tasks_changed([updated_task])
      end)

      {:ok, updated_task}
    end
  end

  @doc """
  Gets all tasks that are blocked by incomplete dependencies and unblocks them
  if their dependencies are now complete.

  Called after a task is marked as done to unblock dependent tasks. Emits
  `[:kanban, :task, :unblocked]` for each dependent that is no longer blocked;
  a dependent still waiting on another task emits nothing.
  """
  def unblock_dependent_tasks(completed_task_identifier, board_id) do
    dependent_tasks =
      from(t in Task,
        join: c in assoc(t, :column),
        where: c.board_id == ^board_id,
        where: fragment("? && ARRAY[?]::varchar[]", t.dependencies, ^completed_task_identifier),
        where: t.status == :blocked,
        preload: [:column]
      )
      |> Repo.all()

    Enum.each(dependent_tasks, fn task ->
      task
      |> update_task_blocking_status()
      |> GoalTelemetry.unblocked(board_id)
    end)

    :ok
  end

  @doc """
  Unblocks the dependents of a task that a move into a Done-stage column has
  just completed (D499), and those of its parent goal when the same move
  completed the goal too. An edit that completes a task does the same (D524).

  Board drags and bulk moves write the status with `Repo.update_all/2`, so the
  changeset hook in `Kanban.Tasks.Lifecycle` never runs for them. Call this once the move's
  transaction has committed, never inside it: the dependents' updates would
  widen the column locks the move holds.
  """
  @spec unblock_after_move(Task.t(), integer()) :: :ok
  def unblock_after_move(%Task{status: :completed} = task, board_id) do
    unblock_dependent_tasks(task.identifier, board_id)
    unblock_completed_goal(task.parent_id)
  end

  def unblock_after_move(%Task{}, _board_id), do: :ok

  @doc """
  Unblocks the dependents of the goal `goal_id` when it is completed, on the
  goal's own board, since other boards use the same identifiers. Any other goal,
  or `nil`, changes nothing.

  For a change that may have completed a goal through its tasks (D585). Call it
  once that change has committed, as `unblock_after_move/2`.
  """
  @spec unblock_completed_goal(integer() | nil) :: :ok
  def unblock_completed_goal(nil), do: :ok

  def unblock_completed_goal(goal_id) do
    case Task |> Repo.get(goal_id) |> Repo.preload(:column) do
      %Task{type: :goal, status: :completed} = goal ->
        unblock_dependent_tasks(goal.identifier, goal.column.board_id)

      _goal ->
        :ok
    end
  end

  @doc """
  Validates that every identifier in a changed `dependencies` list names a
  task on the board of the changeset's `column_id`.

  Dependencies resolve only on the task's own board, so an identifier with no
  task there would leave the task blocked until some unrelated task later
  receives that identifier and completes. Such a change gets an error on
  `:dependencies` naming the missing identifiers, the same way an unknown
  label is refused.

  `known` lists identifiers that count as present although their rows are not
  inserted yet: the sibling identifiers of a goal's children, generated before
  any child is. The task's own identifier is skipped, since
  `Kanban.Tasks.Task.FieldValidations` already refuses a self-dependency. The
  check runs only when `dependencies` is among the changes, so a task that
  already holds a dangling dependency can still be edited otherwise, and it
  never adds a second error to a list that failed its format check.
  """
  def validate_dependencies_exist(changeset, known \\ []) do
    deps = Ecto.Changeset.get_change(changeset, :dependencies)

    if is_list(deps) and deps != [] and changeset.errors[:dependencies] == nil do
      own = Ecto.Changeset.get_field(changeset, :identifier)
      column_id = Ecto.Changeset.get_field(changeset, :column_id)
      wanted = deps |> Enum.filter(&is_binary/1) |> Enum.uniq() |> Kernel.--([own | known])

      changeset |> add_missing_dependencies_error(missing_on_board(wanted, column_id))
    else
      changeset
    end
  end

  defp add_missing_dependencies_error(changeset, []), do: changeset

  defp add_missing_dependencies_error(changeset, missing) do
    Ecto.Changeset.add_error(
      changeset,
      :dependencies,
      "lists tasks that are not on this board: %{identifiers}",
      identifiers: Enum.join(missing, ", ")
    )
  end

  @doc "Those of `identifiers` that name no task, archived or not, on the board of `column_id`."
  @spec missing_on_board([String.t()], integer()) :: [String.t()]
  def missing_on_board([], _column_id), do: []

  def missing_on_board(identifiers, column_id) do
    found =
      from(t in Task,
        join: c in assoc(t, :column),
        join: own in Column,
        on: own.board_id == c.board_id,
        where: own.id == ^column_id and t.identifier in ^identifiers,
        select: t.identifier
      )
      |> Repo.all()

    identifiers -- found
  end

  @doc """
  Validates that new dependencies, or a new parent goal, don't leave the task
  waiting for itself.

  Adds an error to the changeset if a cycle is detected, whether it runs
  through dependencies alone or through a goal, which waits for its children:
  a task that waits for its own goal could never finish, and neither could the
  goal (see `waits_for?/3`).
  """
  def validate_circular_dependencies(changeset) do
    deps = Ecto.Changeset.get_field(changeset, :dependencies) || []

    if deps != [] and changeset.errors[:dependencies] == nil and circular?(changeset, deps),
      do: Ecto.Changeset.add_error(changeset, :dependencies, circular_dependency_message()),
      else: changeset
  end

  @doc "The `:dependencies` error of a task that would wait for itself."
  def circular_dependency_message, do: "creates a circular dependency"

  defp circular?(%{changes: %{dependencies: _deps}, data: %{id: id}} = changeset, deps)
       when not is_nil(id),
       do: has_circular_dependency?(id, deps) or waits_for_own_goal?(changeset, deps)

  defp circular?(%{changes: changes} = changeset, deps)
       when is_map_key(changes, :dependencies) or is_map_key(changes, :parent_id),
       do: waits_for_own_goal?(changeset, deps)

  defp circular?(_changeset, _deps), do: false

  # The task's own identifier finds the cycle through a goal one of its
  # dependencies names; its parent's finds it for a task that is not yet in the
  # goal, being created or moved there by this very change.
  defp waits_for_own_goal?(changeset, deps) do
    board_id = changeset |> Ecto.Changeset.get_field(:column_id) |> column_board_id()

    board_id != nil and Ecto.Changeset.get_field(changeset, :status) != :completed and
      changeset |> awaited(board_id) |> Enum.any?(&waits_for?(deps, &1, board_id))
  end

  defp column_board_id(nil), do: nil

  defp column_board_id(column_id) do
    from(c in Column, where: c.id == ^column_id, select: c.board_id)
    |> Repo.one()
  end

  defp awaited(changeset, board_id) do
    Enum.reject(
      [changeset.data.identifier, parent_goal_identifier(changeset, board_id)],
      &is_nil/1
    )
  end

  defp parent_goal_identifier(changeset, board_id) do
    case Ecto.Changeset.get_field(changeset, :parent_id) do
      nil ->
        nil

      parent_id ->
        from(t in Task,
          join: c in assoc(t, :column),
          where: t.id == ^parent_id and t.type == :goal and c.board_id == ^board_id,
          select: t.identifier
        )
        |> Repo.one()
    end
  end

  @doc """
  Whether a task depending on `identifiers` would wait for the task or goal
  `awaited` on board `board_id`.

  Follows the unfinished tasks among them: each waits for its own dependencies,
  and a goal also waits for its unfinished children, which finish it. A
  completed task holds nothing up, so nothing behind it counts.
  """
  @spec waits_for?([String.t()], String.t(), integer()) :: boolean()
  def waits_for?(identifiers, awaited, board_id),
    do: waits_for?(identifiers, awaited, board_id, MapSet.new())

  defp waits_for?([], _awaited, _board_id, _visited), do: false

  defp waits_for?(identifiers, awaited, board_id, visited) do
    if awaited in identifiers do
      true
    else
      visited = MapSet.union(visited, MapSet.new(identifiers))

      identifiers
      |> held_up_by(board_id)
      |> Enum.reject(&MapSet.member?(visited, &1))
      |> waits_for?(awaited, board_id, visited)
    end
  end

  # The unfinished tasks named, with the unfinished children of the goals among
  # them, and what each of those depends on.
  defp held_up_by(identifiers, board_id) do
    from(t in Task,
      join: c in assoc(t, :column),
      left_join: p in assoc(t, :parent),
      where: c.board_id == ^board_id,
      where: t.status != :completed,
      where:
        t.identifier in ^identifiers or
          (p.identifier in ^identifiers and p.status != :completed and is_nil(t.archived_at)),
      select: {t.identifier, t.dependencies}
    )
    |> Repo.all()
    |> Enum.flat_map(fn {identifier, dependencies} -> [identifier | dependencies || []] end)
    |> Enum.uniq()
  end

  @doc """
  Gets the full dependency tree for a task.

  Returns a map with the task and all its recursive dependencies.
  """
  def get_dependency_tree(task) do
    task = Repo.preload(task, :column)
    board_id = task.column.board_id
    do_get_dependency_tree(task, board_id, MapSet.new())
  end

  @doc """
  Gets all tasks that depend on the given task.

  Returns tasks that have the given task's identifier in their dependencies array.
  """
  def get_dependent_tasks(task) do
    task = Repo.preload(task, :column)
    board_id = task.column.board_id

    from(t in unarchived_on_board(board_id),
      where: fragment("? && ARRAY[?]::varchar[]", t.dependencies, ^task.identifier),
      preload: [:column, :assigned_to]
    )
    |> Repo.all()
  end

  @doc """
  Counts the unarchived tasks in the other columns of `column`'s board that
  depend on a task in `column`.

  The rule is `get_dependent_tasks/1`'s, taken over every task in the column,
  archived ones and goals included: a dependent counts whatever its status or
  type, and once however many of the column's tasks it lists. A dependent in
  `column` itself does not count, nor does an archived one.
  """
  def count_dependents_outside_column(%Column{id: column_id, board_id: board_id}) do
    identifiers = from(t in Task, where: t.column_id == ^column_id, select: t.identifier)

    from(t in unarchived_on_board(board_id),
      where: t.column_id != ^column_id,
      where: fragment("? && ARRAY(?)", t.dependencies, subquery(identifiers))
    )
    |> Repo.aggregate(:count)
  end

  defp unarchived_on_board(board_id) do
    from(t in Task,
      join: c in assoc(t, :column),
      where: c.board_id == ^board_id,
      where: is_nil(t.archived_at)
    )
  end

  defp get_incomplete_dependencies(dependency_identifiers, board_id) do
    completed_tasks =
      from(t in Task,
        join: c in assoc(t, :column),
        where: c.board_id == ^board_id,
        where: t.identifier in ^dependency_identifiers,
        where: t.status == :completed,
        select: t.identifier
      )
      |> Repo.all()
      |> MapSet.new()

    Enum.reject(dependency_identifiers, &MapSet.member?(completed_tasks, &1))
  end

  defp has_circular_dependency?(task_id, dependency_identifiers) do
    result =
      from(t in Task,
        join: c in assoc(t, :column),
        where: t.id == ^task_id,
        select: {t.identifier, c.board_id}
      )
      |> Repo.one()

    case result do
      nil ->
        false

      {identifier, board_id} ->
        check_circular_dependency(identifier, dependency_identifiers, board_id, MapSet.new())
    end
  end

  defp check_circular_dependency(_current_identifier, [], _board_id, _visited), do: false

  defp check_circular_dependency(current_identifier, dependency_identifiers, board_id, visited) do
    tasks =
      from(t in Task,
        join: c in assoc(t, :column),
        where: c.board_id == ^board_id,
        where: t.identifier in ^dependency_identifiers,
        select: {t.identifier, t.dependencies}
      )
      |> Repo.all()

    Enum.any?(tasks, fn {identifier, deps} ->
      deps = deps || []

      cond do
        current_identifier in deps ->
          true

        identifier in visited ->
          false

        true ->
          visited = MapSet.put(visited, identifier)
          check_circular_dependency(current_identifier, deps, board_id, visited)
      end
    end)
  end

  defp do_get_dependency_tree(task, board_id, visited) do
    dependencies = task.dependencies || []

    if Enum.empty?(dependencies) do
      %{task: task, dependencies: []}
    else
      visited = MapSet.put(visited, task.identifier)

      dep_tasks =
        from(t in Task,
          join: c in assoc(t, :column),
          where: c.board_id == ^board_id,
          where: t.identifier in ^dependencies,
          where: t.identifier not in ^MapSet.to_list(visited),
          preload: [:column, :assigned_to]
        )
        |> Repo.all()

      dep_trees = Enum.map(dep_tasks, &do_get_dependency_tree(&1, board_id, visited))

      %{task: task, dependencies: dep_trees}
    end
  end
end
