defmodule Kanban.Tasks.Creation do
  @moduledoc """
  Single-task creation with automatic positioning, identifier generation,
  WIP-limit checks and dependency handling: every dependency must name a task
  on the column's board.

  A task `create_task/3` adds under an assigned goal inherits the goal's
  assignee, unless that assignee is a disabled account (D385): the task then
  starts unassigned. A task `api_create_task/3` adds always starts unassigned.

  Goals created together with their child tasks go through
  `Kanban.Tasks.GoalCreation`; the helpers both share are in
  `Kanban.Tasks.CreationSupport`.
  """

  alias Kanban.Devices.Nonces
  alias Kanban.Repo
  alias Kanban.Tasks.Assignees
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.CreationSupport
  alias Kanban.Tasks.DbErrors
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.DoneCreation
  alias Kanban.Tasks.GoalPlacement
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.Identifiers
  alias Kanban.Tasks.ParentGoal
  alias Kanban.Tasks.Positioning
  alias Kanban.Tasks.Queries
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskHistory
  alias Kanban.Tasks.TaskType

  # Postgres bigint, the type of every id column.
  @max_bigint 9_223_372_036_854_775_807

  @doc """
  Creates a task for a column with automatic position assignment.
  Respects WIP limit - returns error if column is at capacity.

  When `attrs` includes a non-nil `parent_id` (atom or string key) referencing
  an existing **goal** that has a non-nil `assigned_to_id`, AND `attrs` does NOT
  carry an explicit `assigned_to_id` key, the new task inherits the goal's
  `assigned_to_id` at creation time. Explicit `assigned_to_id` values in
  `attrs` (including explicit `nil`) are always preserved — the inheritance
  only fills the gap when the caller did not specify an assignee.

  The one exception is a goal assignee whose account is disabled (D385): the
  new task then starts unassigned instead. The disabled state is read from the
  database through `Kanban.Tasks.Assignees.disabled?/1`, never from a struct
  the caller holds. The goal's own assignment is left untouched.

  A task created in a Done column is stored completed with a completion time,
  as a move into Done would leave it, also when `attrs` name an open, started or
  blocked status (D523). As in any column, `attrs` that name the status
  completed need a `completed_at`, which the New task form supplies.

  `opts` takes `:idempotency`, the `Kanban.Devices.IdempotencyKey` a task
  captured in the app was sent with (W3443). It is claimed before the column
  is locked and stored with the task in the same transaction, so a create that
  fails leaves the key unused. When a result is already stored for it, nothing
  is created, broadcast or counted, and the result is
  `{:error, {:replay, nonce}}` (`Kanban.Devices.Nonces.claim/2`).
  """
  def create_task(column, attrs \\ %{}, opts \\ []) do
    do_create_task(column, attrs, &Task.changeset/2, opts)
  end

  @doc """
  API-safe create path for POST /api/tasks.

  Uses `Task.api_create_changeset/2`, which casts only the strict allow-list.
  The controller layer is responsible for stripping forbidden client-supplied
  fields (status, claimed_at, completed_*, reviewed_*, identifier, etc.) before
  reaching this function — defense-in-depth lives in both layers.

  `opts` takes `:before_broadcast`, a function called with the saved task
  before `:task_created` is broadcast. The API writes the task's labels there,
  so an open board never renders the new card without its label chips.

  A `parent_id` here is one the server resolved from the request's
  `parent_goal`. The goal is locked and checked again before the insert
  (`Kanban.Tasks.ParentGoal.lock_open/2`), so a goal that stopped being open
  meanwhile gives `{:error, changeset}` with a `:parent_goal` error and nothing
  is created. The goal's assignee is never inherited on this path (D153):
  `Task.api_create_changeset/2` does not cast `assigned_to_id`.

  A Done column is refused with `{:error, changeset}` and a `:column_id` error,
  and nothing is created (`Kanban.Tasks.DoneCreation`, D523).
  """
  def api_create_task(column, attrs \\ %{}, opts \\ []) do
    opts = Keyword.put(opts, :open_parent_goal, true)

    with :ok <- DoneCreation.check_api(column),
         do: do_create_task(column, attrs, &Task.api_create_changeset/2, opts)
  end

  defp do_create_task(column, attrs, changeset_fn, opts) do
    attrs =
      attrs
      |> TaskType.blank_to_nil()
      |> maybe_inherit_assignment_from_parent(column.board_id)

    task_type = TaskType.from_attrs(attrs)
    should_check_wip = task_type in [:work, :defect]

    if !should_check_wip || Positioning.can_add_task?(column) do
      column
      |> insert_task_with_history(attrs, changeset_fn, opts)
      |> emit_task_creation_telemetry(column, opts)
    else
      {:error, :wip_limit_reached}
    end
  end

  # Looks up the parent task by `parent_id` in attrs (atom or string key) and,
  # when the parent is a goal with a non-nil assigned_to_id AND attrs does not
  # already carry an explicit assigned_to_id key, returns attrs with the
  # parent's assigned_to_id injected, so a new task added under an existing
  # assigned goal inherits that goal's assignee. A goal assignee who has since
  # been disabled is not inherited (D385, `Kanban.Tasks.Assignees`): the new
  # task starts unassigned rather than handed to an account that cannot sign in.
  defp maybe_inherit_assignment_from_parent(attrs, board_id) when is_map(attrs) do
    if CreationSupport.assigned_to_id_explicit?(attrs) do
      attrs
    else
      # A parent_id that is not an integer id inherits nothing; the changeset
      # then rejects it, rather than the lookup raising a CastError.
      case attrs |> fetch_parent_id() |> to_integer_id() do
        nil -> attrs
        parent_id -> apply_inheritance_from_parent_id(attrs, parent_id, board_id)
      end
    end
  end

  defp maybe_inherit_assignment_from_parent(attrs, _board_id), do: attrs

  # The parent lookup is scoped to the creating task's own board. A parent_id
  # that names a task on another board (or does not exist) resolves to nil and
  # yields no inheritance — closing the cross-board assigned_to_id leak a
  # client-supplied parent_id would otherwise trigger (D153).
  defp apply_inheritance_from_parent_id(attrs, parent_id, board_id) do
    case Queries.get_task_for_board(parent_id, board_id) do
      %Task{type: :goal, assigned_to_id: assigned_id} when not is_nil(assigned_id) ->
        inherit_enabled_assignee(attrs, assigned_id)

      _ ->
        attrs
    end
  end

  defp inherit_enabled_assignee(attrs, assigned_id) do
    if Assignees.disabled?(assigned_id),
      do: attrs,
      else: CreationSupport.put_assigned_to_id(attrs, assigned_id)
  end

  defp fetch_parent_id(attrs) do
    case Map.get(attrs, :parent_id, Map.get(attrs, "parent_id")) do
      nil -> nil
      parent_id -> parent_id
    end
  end

  defp insert_task_with_history(column, attrs, changeset_fn, opts) do
    # As in Kanban.Tasks.GoalCreation: the whole pipe is wrapped so a 22001 on a
    # bounded column without a per-field validator becomes a clean {:error,
    # changeset} (the shape handle_task_creation_result/3 produces) instead of a
    # raised Postgrex.Error / HTTP 500.
    DbErrors.translate_value_too_long(
      fn ->
        column
        |> build_task_creation_multi(attrs, changeset_fn, opts)
        |> Repo.transaction()
        |> handle_task_creation_result(column, attrs)
      end,
      &{:error, &1}
    )
  end

  defp build_task_creation_multi(column, attrs, changeset_fn, opts) do
    Ecto.Multi.new()
    |> Ecto.Multi.run(:claim, fn _repo, _changes -> claim(opts[:idempotency]) end)
    |> Ecto.Multi.run(:lock_and_prepare, task_lock_and_prepare_fun(column, attrs))
    |> Ecto.Multi.run(:parent_goal, parent_goal_check_fun(column, attrs, opts))
    |> Ecto.Multi.insert(:task, task_insert_fun(column, attrs, changeset_fn))
    |> after_task_insert()
    |> Ecto.Multi.run(:record, fn _repo, %{task: task} ->
      {:ok, Nonces.record(opts[:idempotency], task)}
    end)
  end

  defp after_task_insert(multi) do
    multi
    |> Ecto.Multi.insert(:history, fn %{task: task} ->
      TaskHistory.changeset(%TaskHistory{}, %{task_id: task.id, type: :creation})
    end)
    |> Ecto.Multi.run(:goal_recalc, fn _repo, %{task: task, lock_and_prepare: prep} ->
      # Reposition the parent goal now that it has a new child, so a Done goal
      # that gains a non-Done child is pulled back to its leftmost occupied
      # child column. :lock_and_prepare already holds the goal's column locks,
      # so the locked entry point takes none and re-places the goal only if
      # they still cover it (D373). It no-ops for a task without a goal parent.
      Goals.update_parent_goal_position_locked(task, held: prep.locked_columns)
      {:ok, :ok}
    end)
  end

  # The idempotency key comes before the column locks, as it does for a review
  # decision, so a parallel request with the same key waits here holding none.
  defp claim(idempotency) do
    with :ok <- Nonces.claim(idempotency, DateTime.utc_now()), do: {:ok, :ok}
  end

  # Locks the new task's column and its parent goal's columns in ONE ascending
  # pass, before anything is written: taking the goal's afterwards could
  # deadlock against a board drag, which locks ascending (D368, D373).
  defp task_lock_and_prepare_fun(column, attrs) do
    fn _repo, _changes ->
      locked = ColumnLocks.lock([column.id | parent_goal_column_ids(attrs, column.board_id)])
      next_position = Positioning.get_next_position_locked(column)
      task_type = Map.get(attrs, :type, Map.get(attrs, "type", :work))
      identifier = Identifiers.generate_identifier(column.board_id, task_type)
      {:ok, %{position: next_position, identifier: identifier, locked_columns: locked}}
    end
  end

  # Only the API create asks for an open goal; the board UI may add a task to a
  # Done goal, which is then pulled back out of Done. A parent_id that is not an
  # integer id is left for the changeset to reject.
  defp parent_goal_check_fun(column, attrs, opts) do
    goal_id = if opts[:open_parent_goal], do: attrs |> fetch_parent_id() |> to_integer_id()

    fn _repo, _changes ->
      if goal_id, do: ParentGoal.lock_open(goal_id, column.board_id), else: {:ok, nil}
    end
  end

  # The goal's own column (it may have no live child yet) and its children's,
  # and Done for a task sent as completed, which can finish the goal (D523).
  # Scoped to the new task's board, as the assignment inheritance is (D153).
  defp parent_goal_column_ids(attrs, board_id) do
    with id when is_integer(id) <- attrs |> fetch_parent_id() |> to_integer_id(),
         %Task{type: :goal} = goal <- Queries.get_task_for_board(id, board_id) do
      done_ids = DoneCreation.done_column_ids(attrs, board_id)
      [goal.column_id | done_ids ++ GoalPlacement.goal_column_ids(goal.id)]
    else
      _ -> []
    end
  end

  # Only a positive bigint can name a row; anything else would raise in the
  # lookup, so it is left for the changeset to reject.
  defp to_integer_id(id) when is_integer(id) and id > 0 and id <= @max_bigint, do: id

  defp to_integer_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {int, ""} -> to_integer_id(int)
      _ -> nil
    end
  end

  defp to_integer_id(_id), do: nil

  defp task_insert_fun(column, attrs, changeset_fn) do
    fn %{lock_and_prepare: prep} ->
      task_attrs =
        attrs
        |> CreationSupport.put_position(prep.position)
        |> put_key("identifier", prep.identifier)

      CreationSupport.new_task(column)
      |> changeset_fn.(task_attrs)
      |> Dependencies.validate_dependencies_exist()
      |> Dependencies.validate_circular_dependencies()
      |> DoneCreation.complete(column)
    end
  end

  defp put_key(attrs, key, value) do
    actual_key =
      if Map.keys(attrs) |> Enum.any?(&is_binary/1), do: key, else: String.to_existing_atom(key)

    Map.put(attrs, actual_key, value)
  end

  defp handle_task_creation_result(transaction_result, column, attrs) do
    case transaction_result do
      {:ok, %{task: task}} ->
        update_blocking_status_after_creation(task, attrs)
        DoneCreation.settle(task, column.board_id)
        {:ok, task}

      {:error, :claim, {:replay, _nonce} = replay, _} ->
        {:error, replay}

      {:error, step, changeset, _} when step in [:parent_goal, :task, :history] ->
        {:error, changeset}
    end
  end

  defp update_blocking_status_after_creation(task, attrs) do
    dependencies = Map.get(attrs, :dependencies, Map.get(attrs, "dependencies", []))

    if dependencies != [] do
      Dependencies.update_task_blocking_status(task)
    end
  end

  defp emit_task_creation_telemetry({:ok, task} = result, column, opts) do
    Kanban.Telemetry.emit([:kanban, :task, :creation], %{count: 1}, %{
      task_id: task.id,
      column_id: column.id
    })

    CreationSupport.run_before_broadcast(opts, [task])
    Broadcaster.broadcast_task_change(task, :task_created)

    result
  end

  defp emit_task_creation_telemetry(error, _column, _opts), do: error
end
