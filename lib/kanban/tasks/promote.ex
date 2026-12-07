defmodule Kanban.Tasks.Promote do
  @moduledoc """
  Promotes several Backlog tasks of one board to Ready in one transaction,
  for the app's Boards tab (W2759, docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md
  §6.9, §7.10). Called as `Kanban.Tasks.promote_to_ready/4`.

  It follows the web's Backlog arrow (`KanbanWeb.BoardLive.TaskActions`): only
  a work or defect task in a column named Backlog moves, to the end of the
  board's Ready column. Every move goes through the one move path,
  `Kanban.Tasks.Positioning.move_task_unchecked/3`, so the positions, the
  status, the move history and the parent goal's placement are written exactly
  as a drag on the web writes them.

  A promote may also name goals (`goal_ids:`, W3032). Each goal stands for
  its live work and defect children in the board's Backlog column (the
  leftmost column of that name, `Kanban.Columns.first_named/2`), read under
  the column locks, so a goal promote moves what the web's goal promote
  moves (`Kanban.Tasks.Goals.promote_goal_to_ready/2`) under this module's
  guards. Children elsewhere stay where they are, the goal row is
  never moved itself (its placement follows its children through the move
  path), and a task named directly and through its goal moves once. The
  answer lists the tasks, never the goal.

  The guards run in order, and the first that fails decides the answer:

    1. **Write access.** The scope's user must hold `:owner` or `:modify`
       access on the board, re-read on every call (`{:error, :forbidden}`).
       A user who holds no access at all, such as a member removed since
       the board was read, gets `:not_found`, as a board they cannot see
       does.
    2. **A selection** of 1 to 100 positive integer ids across `task_ids` and
       `goal_ids` together (`:empty_selection`, `:too_many_tasks`; a
       malformed id is `:not_found`).
    3. **A Ready column** on the board (`:no_ready_column`).
    4. Inside the transaction, with every column of the board locked in one
       ascending pass (`Kanban.Tasks.ColumnLocks.lock_board_columns/1`) and the
       tasks read `FOR UPDATE`: every id must name a live task in one of this
       board's columns (`:not_found`), so a task from another board, or one
       archived since the app read it, refuses the whole promote. Every
       goal id must name a live goal in one of this board's columns
       (`:not_found`, read `FOR UPDATE`), and the request must come to at
       least one task once the goals are expanded: a goal with no Backlog
       children and nothing else named is `:not_found` too. Once the goals
       are expanded, the request may come to at most 100 tasks, named and
       expanded together (`:too_many_goal_tasks`), counted before any child
       is locked: each move renumbers its columns, so this bounds how long
       one call holds the board's column locks, as the 100-id cap does for
       `task_ids`.
    5. Every task must be a work or defect task in Backlog, or one already in
       Ready (`{:not_promotable, ids}`, with the ids that are neither); a goal
       named in `task_ids` refuses wherever it sits, Ready included.
    6. The Ready column's WIP limit must hold the moved tasks
       (`:wip_limit_reached`).

  A task already in Ready is left where it is and reported in
  `already_ready`, so a retry, or two promotes of the same task, never move a
  task twice. `needs_review: true` sets `needs_review` on every moved task;
  `false` or absent leaves it as it is. Nothing else about a task is written:
  edits beyond `needs_review` stay on the web.

  It succeeds or fails as a whole. Once it commits, each moved task is
  broadcast as `:task_moved` and emits `[:kanban, :task, :moved]`, as a move on
  the web does, so an open board updates card by card. Nothing is broadcast on
  failure.
  """

  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.ColumnRenumbering
  alias Kanban.Tasks.Positioning
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskTelemetry

  @max_tasks 100
  @max_goal_tasks 100
  @max_bigint 9_223_372_036_854_775_807
  @promotable_types [:work, :defect]

  @type error ::
          :forbidden
          | :empty_selection
          | :too_many_tasks
          | :too_many_goal_tasks
          | :not_found
          | :no_ready_column
          | :wip_limit_reached
          | :conflict
          | :update_failed
          | {:not_promotable, [pos_integer()]}

  @type result ::
          {:ok, %{promoted: [Task.t()], already_ready: [pos_integer()]}} | {:error, error()}

  @doc "The most ids one promote takes, across `task_ids` and `goal_ids`."
  def max_tasks, do: @max_tasks

  @doc "The most tasks one promote may come to once its goals are expanded."
  def max_goal_tasks, do: @max_goal_tasks

  @doc """
  Moves the Backlog tasks `task_ids` of `board` to the end of its Ready
  column, in their Backlog order. Options: `goal_ids: ids` adds each goal's
  live work and defect children in Backlog on this board, and
  `needs_review: true` sets `needs_review` on each moved task.

  Returns `{:ok, %{promoted: tasks, already_ready: ids}}`, where `promoted`
  holds the moved tasks (with their labels) in their new order, or
  `{:error, reason}`; see the module doc for every reason.
  """
  @spec promote(Scope.t() | nil, Board.t(), term(), keyword()) :: result()
  def promote(scope, %Board{} = board, task_ids, opts \\ []) do
    with :ok <- authorize(scope, board),
         {:ok, ids} <- normalize_ids(task_ids, Keyword.get(opts, :goal_ids) || []),
         {:ok, ready} <- fetch_ready(board) do
      run_promote(board, ids, ready, Keyword.get(opts, :needs_review) == true)
    end
  end

  defp run_promote(board, ids, ready, needs_review?) do
    board
    |> promote_multi(ids, ready, needs_review?)
    |> Repo.transaction()
    |> after_commit(board)
  end

  defp authorize(%Scope{user: %{id: user_id}}, %Board{id: board_id}) do
    board_id |> Boards.get_user_access(user_id) |> authorize_access()
  end

  defp authorize(_scope, _board), do: {:error, :forbidden}

  defp authorize_access(access) when access in [:owner, :modify], do: :ok
  defp authorize_access(nil), do: {:error, :not_found}
  defp authorize_access(_access), do: {:error, :forbidden}

  # The checks run in the order a task_ids-only promote always ran them: a
  # malformed id, then an empty selection, then the cap across both lists.
  defp normalize_ids(task_ids, goal_ids) do
    with {:ok, tasks} <- unique_ids(task_ids),
         {:ok, goals} <- unique_ids(goal_ids) do
      check_selection(tasks, goals)
    end
  end

  defp check_selection([], []), do: {:error, :empty_selection}

  defp check_selection(tasks, goals) do
    if length(tasks) + length(goals) > @max_tasks,
      do: {:error, :too_many_tasks},
      else: {:ok, {tasks, goals}}
  end

  defp unique_ids(ids) when is_list(ids) do
    unique = Enum.uniq(ids)
    if Enum.all?(unique, &valid_id?/1), do: {:ok, unique}, else: {:error, :not_found}
  end

  defp unique_ids(_ids), do: {:error, :not_found}

  defp valid_id?(id), do: is_integer(id) and id > 0 and id <= @max_bigint

  defp fetch_ready(%Board{id: board_id}) do
    case Columns.get_column_by_name(board_id, "Ready") do
      %Column{} = ready -> {:ok, ready}
      nil -> {:error, :no_ready_column}
    end
  end

  defp promote_multi(board, ids, ready, needs_review?) do
    Multi.new()
    |> read_locked(board, ids, ready)
    |> write_moves(ready, needs_review?)
  end

  # Locks the board's columns, expands the goals under them, then reads and
  # sorts the tasks. The goals are expanded only once the columns are locked,
  # so no other move can take a child out of Backlog between the expansion
  # and the move.
  defp read_locked(multi, board, {task_ids, goal_ids}, ready) do
    multi
    |> Multi.run(:columns, fn _repo, _ -> {:ok, ColumnLocks.lock_board_columns(board.id)} end)
    |> Multi.run(:children, fn _repo, %{columns: columns} -> expand_goals(columns, goal_ids) end)
    |> Multi.run(:tasks, fn _repo, changes -> fetch_named_and_children(changes, task_ids) end)
    |> Multi.run(:split, fn _repo, changes -> split(changes, ready) end)
  end

  defp fetch_named_and_children(%{columns: columns, children: children}, task_ids) do
    with {:ok, ids} <- within_goal_ceiling(Enum.uniq(task_ids ++ children)) do
      fetch_tasks(columns, ids)
    end
  end

  defp write_moves(multi, ready, needs_review?) do
    multi
    |> Multi.run(:wip, fn _repo, %{split: split} -> check_wip(split.movable, ready) end)
    |> Multi.run(:needs_review, fn _repo, %{split: split} ->
      set_needs_review(split.movable, needs_review?)
    end)
    |> Multi.run(:moved, fn _repo, %{split: split} -> move_all(split.movable, ready) end)
  end

  # The ids of the goals' live work and defect children in this board's
  # Backlog columns, after checking every id names a live goal on the board.
  # The children are locked with the named tasks in fetch_tasks/2.
  defp expand_goals(_columns, []), do: {:ok, []}

  defp expand_goals(columns, goal_ids) do
    goals = lock_live_goals(columns, goal_ids)

    if length(goals) == length(goal_ids),
      do: backlog_children(columns, goal_ids),
      else: {:error, :not_found}
  end

  # The ids of the named goals that are live and on this board, locked.
  defp lock_live_goals(columns, goal_ids) do
    column_ids = Enum.map(columns, & &1.id)

    from(t in Task,
      where:
        t.id in ^goal_ids and t.type == :goal and is_nil(t.archived_at) and
          t.column_id in ^column_ids,
      order_by: t.id,
      lock: "FOR UPDATE",
      select: t.id
    )
    |> Repo.all()
  end

  # Read without a lock and one past the ceiling, so a goal over it refuses
  # before fetch_tasks/2 locks any of its children. Only the leftmost Backlog
  # counts, the column the web's goal promote reads.
  defp backlog_children(columns, goal_ids) do
    case columns |> Enum.sort_by(&{&1.position, &1.id}) |> Columns.first_named("Backlog") do
      %Column{id: backlog_id} -> {:ok, children_in(backlog_id, goal_ids)}
      nil -> {:ok, []}
    end
  end

  defp children_in(backlog_id, goal_ids) do
    from(t in Task,
      where:
        t.parent_id in ^goal_ids and t.column_id == ^backlog_id and
          t.type in ^@promotable_types and is_nil(t.archived_at),
      order_by: t.id,
      limit: ^(@max_goal_tasks + 1),
      select: t.id
    )
    |> Repo.all()
  end

  defp within_goal_ceiling(ids) when length(ids) > @max_goal_tasks,
    do: {:error, :too_many_goal_tasks}

  defp within_goal_ceiling(ids), do: {:ok, ids}

  # Reads the selected live tasks through the board's own columns, locked in
  # id order, and fails unless every id was found. Goals that expanded to no
  # task, with no task named beside them, leave nothing to read.
  defp fetch_tasks(_columns, []), do: {:error, :not_found}

  defp fetch_tasks(columns, ids) do
    column_ids = Enum.map(columns, & &1.id)

    tasks =
      from(t in Task,
        where: t.id in ^ids and is_nil(t.archived_at) and t.column_id in ^column_ids,
        order_by: t.id,
        lock: "FOR UPDATE"
      )
      |> Repo.all()

    if length(tasks) == length(ids), do: {:ok, tasks}, else: {:error, :not_found}
  end

  defp split(%{columns: columns, tasks: tasks}, %Column{} = ready) do
    groups = group(tasks, columns, ready)

    case Map.get(groups, :refused, []) do
      [] -> {:ok, split_result(groups)}
      refused -> {:error, {:not_promotable, Enum.map(refused, & &1.id)}}
    end
  end

  defp group(tasks, columns, ready) do
    columns_by_id = Map.new(columns, &{&1.id, &1})
    Enum.group_by(tasks, &classify(&1, columns_by_id, ready))
  end

  # A goal named as a task refuses wherever it sits, Ready included.
  defp classify(%Task{type: type}, _columns_by_id, _ready) when type not in @promotable_types,
    do: :refused

  defp classify(%Task{column_id: ready_id}, _columns_by_id, %Column{id: ready_id}),
    do: :already_ready

  defp classify(%Task{column_id: column_id}, columns_by_id, _ready) do
    if columns_by_id |> Map.fetch!(column_id) |> Columns.named?("Backlog"),
      do: :movable,
      else: :refused
  end

  defp split_result(groups) do
    movable = groups |> Map.get(:movable, []) |> Enum.sort_by(&{&1.position, &1.id})
    already_ready = groups |> Map.get(:already_ready, []) |> Enum.map(& &1.id)
    %{movable: movable, already_ready: already_ready}
  end

  defp check_wip([], _ready), do: {:ok, 0}
  defp check_wip(_movable, %Column{wip_limit: limit}) when limit <= 0, do: {:ok, 0}

  defp check_wip(movable, %Column{wip_limit: limit} = ready) do
    if Positioning.wip_count(ready) + length(movable) > limit,
      do: {:error, :wip_limit_reached},
      else: {:ok, length(movable)}
  end

  # Before the moves, so each move's re-read of the task carries the flag.
  defp set_needs_review(movable, true) when movable != [] do
    ids = Enum.map(movable, & &1.id)

    {count, _} =
      from(t in Task, where: t.id in ^ids and t.needs_review == false)
      |> Repo.update_all(set: [needs_review: true, updated_at: DateTime.utc_now(:second)])

    {:ok, count}
  end

  defp set_needs_review(_movable, _needs_review?), do: {:ok, 0}

  # Each move re-reads its task under the column locks and appends it to
  # Ready, so the tasks land in the order given; the first error rolls back
  # every move already made.
  defp move_all(movable, ready) do
    movable
    |> Enum.reduce_while({:ok, []}, &move_one(&1, &2, ready))
    |> case do
      {:ok, moved} -> {:ok, moved |> Enum.reverse() |> reread_moved()}
      error -> error
    end
  end

  defp move_one(task, {:ok, acc}, ready) do
    case Positioning.move_task_unchecked(task, ready, ColumnRenumbering.live_count(ready)) do
      {:ok, moved} -> {:cont, {:ok, [{moved, task.column_id} | acc]}}
      {:error, reason} -> {:halt, {:error, reason}}
    end
  end

  # A later move, or the goal placed into Ready beside its children, can
  # renumber a task moved earlier, so the tasks are read again once every
  # move is made: the answer and the broadcasts carry the positions written.
  defp reread_moved([]), do: []

  defp reread_moved(moved) do
    ids = Enum.map(moved, fn {task, _from} -> task.id end)
    fresh = from(t in Task, where: t.id in ^ids) |> Repo.all() |> Map.new(&{&1.id, &1})
    Enum.map(moved, fn {task, from_column_id} -> {Map.fetch!(fresh, task.id), from_column_id} end)
  end

  defp after_commit({:ok, %{moved: moved, split: split}}, board) do
    Enum.each(moved, fn {task, from_column_id} ->
      Broadcaster.broadcast_task_change(task, :task_moved)
      TaskTelemetry.moved(task, from_column_id, board.id)
    end)

    promoted = moved |> Enum.map(&elem(&1, 0)) |> Repo.preload(:labels)
    {:ok, %{promoted: promoted, already_ready: split.already_ready}}
  end

  defp after_commit({:error, _step, {:not_promotable, _ids} = reason, _changes}, _board),
    do: {:error, reason}

  defp after_commit({:error, _step, reason, _changes}, _board) when is_atom(reason),
    do: {:error, reason}

  defp after_commit({:error, _step, _reason, _changes}, _board), do: {:error, :update_failed}
end
