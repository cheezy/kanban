defmodule Kanban.Columns do
  @moduledoc """
  The Columns context.

  A successful create, update, delete or reorder broadcasts
  `{Kanban.Columns, :columns_changed, board_id}` on the board's
  `"board:<id>"` topic, so every open copy of the board re-renders its
  columns. The message carries only the board id. Each successful write also
  emits a column telemetry event through `Kanban.Columns.ColumnTelemetry`.
  """

  import Ecto.Query, warn: false

  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Columns.ColumnTelemetry
  alias Kanban.LegalHolds.Enforcement
  alias Kanban.Push.GoalProgressQueue
  alias Kanban.Repo
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.DeletedDependencies
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.GoalStatus
  alias Kanban.Tasks.Task

  @doc """
  Returns the list of columns for a board, ordered by position.

  ## Examples

      iex> list_columns(board)
      [%Column{}, ...]

  """
  def list_columns(board) do
    Column
    |> where([c], c.board_id == ^board.id)
    |> order_by([c], c.position)
    |> Repo.all()
  end

  @doc """
  Gets a single column.

  Raises `Ecto.NoResultsError` if the Column does not exist.

  ## Examples

      iex> get_column!(123)
      %Column{}

      iex> get_column!(456)
      ** (Ecto.NoResultsError)

  """
  def get_column!(id), do: Repo.get!(Column, id)

  @doc """
  Returns a column scoped to a board, or `nil` if it does not exist or
  belongs to a different board.

  Used by authorization-sensitive callers that must not trust a
  client-supplied column id without verifying it belongs to the current
  board (e.g. drag-and-drop handlers that receive both old and new
  column ids).
  """
  def get_column_for_board(id, board_id) do
    Repo.get_by(Column, id: id, board_id: board_id)
  end

  @doc """
  Returns the first column (by position) on `board_id` whose name matches
  `name`, ignoring case and surrounding whitespace, or `nil` when the board
  has no such column.

  Column names are not unique on a board, so the lowest-positioned match
  wins (`first_named/2`, the rule every count by name follows too:
  `Kanban.Columns.TaskCounts`). The lookup is always scoped to `board_id`,
  and the name comparison is `named?/2` itself (run over the board's few
  columns in memory), so the two can never disagree about which whitespace
  or case counts as a match.

  ## Examples

      iex> get_column_by_name(board.id, "ready")
      %Column{name: "Ready"}

      iex> get_column_by_name(board.id, "Nope")
      nil

  """
  def get_column_by_name(board_id, name) when is_binary(name) do
    Column
    |> where([c], c.board_id == ^board_id)
    |> order_by([c], [c.position, c.id])
    |> Repo.all()
    |> first_named(name)
  end

  def get_column_by_name(_board_id, _name), do: nil

  @doc """
  The first of `columns` whose name matches `name` (`named?/2`), or `nil`.
  Pure; runs no query.

  Given one board's columns in position order, it is the column a name means
  everywhere in Stride: the leftmost of that name, the column
  `get_column_by_name/2` returns and the only one a count by name counts
  (`Kanban.Columns.TaskCounts`). A second column of the same name is never
  picked.

  ## Examples

      iex> first_named([%{id: 1, name: "Ready"}, %{id: 2, name: " ready "}], "READY")
      %{id: 1, name: "Ready"}

      iex> first_named([%{id: 1, name: "Doing"}], "Ready")
      nil

  """
  @spec first_named([map()], String.t()) :: map() | nil
  def first_named(columns, name) when is_list(columns),
    do: Enum.find(columns, &named?(&1, name))

  @doc """
  True when `column`'s name equals `name`, ignoring case and surrounding
  whitespace (`String.trim/1`, so any Unicode whitespace) — the comparison
  `get_column_by_name/2` applies. Pure; runs no query. Anything that is not
  a map with a binary `:name`, or a non-binary `name`, is `false`.

  ## Examples

      iex> named?(%Column{name: " backlog "}, "Backlog")
      true

      iex> named?(%Column{name: "To Do"}, "Backlog")
      false

  """
  def named?(%{name: column_name}, name) when is_binary(column_name) and is_binary(name),
    do: normalize_name(column_name) == normalize_name(name)

  def named?(_column, _name), do: false

  # Every code point `String.trim/1` strips (Unicode White_Space), passed to
  # Postgres `btrim/2` so the SQL form trims exactly what `named?/2` trims.
  @trimmed_whitespace "\t\n\v\f\r \u0085\u00A0\u1680\u2000\u2001\u2002\u2003\u2004\u2005" <>
                        "\u2006\u2007\u2008\u2009\u200A\u2028\u2029\u202F\u205F\u3000"

  @doc """
  The characters `named?/2` and `name_matches/2` trim from a column name:
  every code point `String.trim/1` strips. For a query whose column binding
  is positional, pass it to Postgres `btrim/2` as
  `fragment("lower(btrim(?, ?))", c.name, ^Columns.trimmed_whitespace())`.
  """
  def trimmed_whitespace, do: @trimmed_whitespace

  @doc """
  The SQL form of `named?/2`: an `Ecto.Query.dynamic/2` that is true when the
  column at the named binding `binding` is named one of `names`, ignoring case
  and surrounding whitespace. `names` is one name or a list of names.

  The query must bind the column with `as: binding`, for example
  `join: c in assoc(t, :column), as: :column`, then
  `where: ^Columns.name_matches(:column, ["Doing", "Review"])`.

  It compares `lower(btrim(name, <whitespace>))` with each name normalised
  as `named?/2` normalises it. `btrim/2` is given every code point
  `String.trim/1` strips, so the two trim the same characters. Case differs
  in one way only: Postgres `lower/1` follows the database's character type
  (a `C` database lower-cases ASCII letters only), while `String.downcase/1`
  is full Unicode. For the workflow names (Backlog, Ready, Doing, Review,
  Done) the one character that can tell them apart is KELVIN SIGN (U+212A),
  which `named?/2` reads as `k` in "Backlog" and a `C` database does not.

  The expression is not indexed. Every caller reaches the column through
  `board_id` or through the task's own indexed fields first, so it filters
  only the few columns those rows point at, as the exact `name =` it
  replaced did (`columns.name` had no index either).
  """
  @spec name_matches(atom(), String.t() | [String.t()]) :: Ecto.Query.dynamic_expr()
  def name_matches(binding, names) when is_atom(binding) do
    normalized = names |> List.wrap() |> Enum.map(&normalize_name/1)

    dynamic(
      [{^binding, c}],
      fragment("lower(btrim(?, ?))", c.name, ^@trimmed_whitespace) in type(
        ^normalized,
        {:array, :string}
      )
    )
  end

  @doc """
  `name`, trimmed and lower-cased as `named?/2` compares it.

  ## Examples

      iex> normalize_name(" Review\\n")
      "review"

  """
  @spec normalize_name(String.t()) :: String.t()
  def normalize_name(name) when is_binary(name), do: name |> String.trim() |> String.downcase()

  @doc """
  Creates a column for a board with automatic position assignment.

  Only the board owner may create columns; any other user gets
  `{:error, :unauthorized}`. Columns are owner-only everywhere else
  (delete/move and the modal `handle_params` gates), so this check makes the
  context authoritative rather than relying solely on the mount-time
  redirect (defense-in-depth, W1677 L1 / D140).

  ## Examples

      iex> create_column(board, %{name: "To Do"}, owner)
      {:ok, %Column{}}

      iex> create_column(board, %{name: nil}, owner)
      {:error, %Ecto.Changeset{}}

      iex> create_column(board, %{name: "To Do"}, non_owner)
      {:error, :unauthorized}

  """
  def create_column(board, attrs, user) do
    if Boards.owner?(board, user) do
      # Normalize every caller-supplied key to a string. Ecto.Changeset.cast/3
      # rejects mixed atom/string-keyed maps but is happy with a fully
      # string-keyed map — it matches each entry against the allowed-fields
      # list internally and silently ignores unknown fields. Earlier versions
      # of this function used String.to_existing_atom on every caller-supplied
      # string key, which raised ArgumentError on any unexpected key and
      # surfaced as a 500 instead of a controlled changeset error.
      attrs =
        attrs
        |> Enum.into(%{}, fn {k, v} -> {to_string(k), v} end)
        |> Map.put("position", get_next_position(board))

      %Column{board_id: board.id}
      |> Column.changeset(attrs)
      |> Repo.insert()
      |> broadcast_columns_changed(board.id)
      |> ColumnTelemetry.created(user)
    else
      {:error, :unauthorized}
    end
  end

  @doc """
  Updates a column.

  Only the board owner may update columns; any other user gets
  `{:error, :unauthorized}` (defense-in-depth, W1677 L1 / D140).

  ## Examples

      iex> update_column(column, %{name: "In Progress"}, owner)
      {:ok, %Column{}}

      iex> update_column(column, %{name: nil}, owner)
      {:error, %Ecto.Changeset{}}

      iex> update_column(column, %{name: "In Progress"}, non_owner)
      {:error, :unauthorized}

  """
  def update_column(%Column{} = column, attrs, user) do
    # owner?/2 only reads board.id, so authorizing against a stub struct
    # avoids loading the full board record here.
    if Boards.owner?(%Board{id: column.board_id}, user) do
      changeset = Column.changeset(column, attrs)

      changeset
      |> Repo.update()
      |> broadcast_columns_changed(column.board_id)
      |> queue_goal_progress(changeset)
      |> ColumnTelemetry.updated(changeset, user)
    else
      {:error, :unauthorized}
    end
  end

  # A goal counts its tasks in Doing and Review by their column's name.
  defp queue_goal_progress({:ok, column} = result, %{changes: %{name: _new_name}}) do
    GoalProgressQueue.column_changed(column.id)
    result
  end

  defp queue_goal_progress(result, _changeset), do: result

  @doc """
  Counts the task rows in `column`, split into open and archived ones.

  A task is archived when its `archived_at` is set and open otherwise. Every
  task row in the column counts, goals included, because deleting the column
  cascades to all of them (`tasks.column_id` is `on_delete: :delete_all`).
  The counts come from one grouped query.

  ## Examples

      iex> count_column_tasks(column)
      %{open: 12, archived: 30}

      iex> count_column_tasks(empty_column)
      %{open: 0, archived: 0}

  """
  def count_column_tasks(%Column{id: column_id}) do
    Task
    |> where([t], t.column_id == ^column_id)
    |> select([t], %{
      open: filter(count(t.id), is_nil(t.archived_at)),
      archived: filter(count(t.id), not is_nil(t.archived_at))
    })
    |> Repo.one()
  end

  @doc """
  Counts the unarchived tasks in the other columns of `column`'s board that
  list a task in `column` in their `dependencies`.

  `delete_column/2` refuses while this is above zero, because the delete
  would leave those tasks blocked for good. See
  `Kanban.Tasks.Dependencies.count_dependents_outside_column/1` for what
  counts.

  ## Examples

      iex> count_column_dependents(column)
      2

      iex> count_column_dependents(column_nobody_depends_on)
      0

  """
  def count_column_dependents(%Column{} = column),
    do: Dependencies.count_dependents_outside_column(column)

  @doc """
  Deletes a column and reorders the remaining columns.

  Refuses with `{:error, :legal_hold}` (recorded) when the column holds a
  task, archived or not, on a board under an active legal hold; that check
  comes first. Refuses with `{:error, :has_dependents}`, deleting nothing, while an
  unarchived task in another column of the board depends on a task in the
  column (`count_column_dependents/1`), as `Kanban.Tasks.delete_task/2`
  refuses a single task. An archived dependent loses the dependency instead (D586).

  The check and the delete share one transaction, run by
  `Kanban.LegalHolds.Enforcement`. It first takes the lock of
  every column of the board (`Kanban.Tasks.ColumnLocks`), so no task is
  created on, restored to or moved around the board in between, then the
  column's task rows. An edit that adds a dependency to a task in another
  column takes none of these locks, so one that commits in the instant
  between the check and the delete is not seen; `delete_task/2` has the same
  gap. A goal whose last open task went with the column is finished after the
  commit, as `delete_task/2` finishes it (D585).

  `user` is the acting user, recorded as `actor_user_id` on the
  `[:kanban, :column, :deleted]` telemetry event. This function does not
  check board ownership; its caller does (see `KanbanWeb.BoardLive.Show`).

  ## Examples

      iex> delete_column(column, owner)
      {:ok, %Column{}}

      iex> delete_column(column_with_dependents, owner)
      {:error, :has_dependents}

      iex> delete_column(column, owner)
      {:error, %Ecto.Changeset{}}

  """
  def delete_column(%Column{} = column, user) do
    case guarded_delete(column, user) do
      {:ok, {deleted_column, tasks}} ->
        reorder_after_deletion(deleted_column)
        follow_deleted_tasks(tasks)

        {:ok, deleted_column}
        |> broadcast_columns_changed(deleted_column.board_id)
        |> ColumnTelemetry.deleted(user)

      error ->
        error
    end
  end

  # What the deleted column's tasks leave behind: goals without open work.
  defp follow_deleted_tasks(tasks) do
    tasks
    |> Enum.uniq_by(& &1.parent_id)
    |> Enum.each(&GoalStatus.finish_without_open_work(&1.parent_id))

    GoalProgressQueue.tasks_changed(tasks)
  end

  @doc """
  Reorders columns for a board based on a list of column IDs.

  `user` is the acting user, recorded as `actor_user_id` on the
  `[:kanban, :column, :reordered]` telemetry event. This function does not
  check board ownership; its caller does (see `KanbanWeb.BoardLive.Show`).

  ## Examples

      iex> reorder_columns(board, [3, 1, 2], owner)
      :ok

  """
  def reorder_columns(board, column_ids, user) do
    # Use a transaction to handle the unique constraint on (board_id, position)
    result =
      Repo.transaction(fn ->
        # First, set all positions to large negative values based on ID to avoid constraint violations
        columns = list_columns(board)

        Enum.each(columns, fn column ->
          Column
          |> where([c], c.id == ^column.id)
          |> Repo.update_all(set: [position: -1 * column.id])
        end)

        # Then update each column with its new position
        column_ids
        |> Enum.with_index()
        |> Enum.each(fn {column_id, index} ->
          Column
          |> where([c], c.id == ^column_id and c.board_id == ^board.id)
          |> Repo.update_all(set: [position: index])
        end)
      end)

    broadcast_columns_changed({:ok, board}, board.id)
    ColumnTelemetry.reordered(result, board, column_ids, user)
    :ok
  end

  defp broadcast_columns_changed({:ok, _} = result, board_id) do
    Phoenix.PubSub.broadcast(
      Kanban.PubSub,
      "board:#{board_id}",
      {__MODULE__, :columns_changed, board_id}
    )

    result
  end

  defp broadcast_columns_changed(error, _board_id), do: error

  # Private functions

  defp get_next_position(board) do
    query =
      from c in Column,
        where: c.board_id == ^board.id,
        select: max(c.position)

    case Repo.one(query) do
      nil -> 0
      max_position -> max_position + 1
    end
  end

  # Column locks first, then rows, as a bulk move and a promote take them. A
  # review locks its task row first (Kanban.Reviews.ReviewCommit). An approval
  # then locks the Done column, when AgentWorkflow.mark_reviewed/3 moves the
  # task there; a request for changes takes no column lock. So deleting the
  # Review column while one of its tasks is being approved can deadlock, and
  # Postgres aborts one of the two.
  defp delete_unless_depended_on(column) do
    ColumnLocks.lock_board_columns(column.board_id)
    tasks = lock_column_tasks(column)

    with 0 <- count_column_dependents(column),
         {:ok, deleted_column} <- Repo.delete(column) do
      tasks
      |> Enum.map(& &1.identifier)
      |> DeletedDependencies.drop_from_archived(column.board_id)

      {:ok, {deleted_column, tasks}}
    else
      {:error, _changeset} = error -> error
      _count -> {:error, :has_dependents}
    end
  end

  # The guard trigger refuses a column holding a task even when the check
  # here found none, so both paths run through Enforcement.
  defp guarded_delete(%Column{} = column, user) do
    ctx = %{
      user_id: user && user.id,
      entity_type: :column,
      entity_id: column.id,
      board_id: column.board_id
    }

    delete = fn -> delete_unless_depended_on(column) end

    if column_has_tasks?(column),
      do: Enforcement.guard(ctx, delete),
      else: Enforcement.run(ctx, delete)
  end

  defp column_has_tasks?(%Column{id: id}),
    do: Task |> where([t], t.column_id == ^id) |> Repo.exists?()

  # Returns the tasks with only what the work after the delete reads.
  defp lock_column_tasks(%Column{id: column_id}) do
    from(t in Task,
      where: t.column_id == ^column_id,
      order_by: t.id,
      lock: "FOR UPDATE",
      select: struct(t, [:id, :type, :identifier, :parent_id])
    )
    |> Repo.all()
  end

  defp reorder_after_deletion(deleted_column) do
    # Get all columns after the deleted position
    query =
      from c in Column,
        where: c.board_id == ^deleted_column.board_id,
        where: c.position > ^deleted_column.position,
        order_by: c.position

    columns = Repo.all(query)

    # Decrement the position of each column directly — this internal
    # repositioning runs under delete_column, whose caller already
    # authorized the owner, so it must not re-enter the authorized
    # public update_column/3.
    Enum.each(columns, fn column ->
      column
      |> Column.changeset(%{position: column.position - 1})
      |> Repo.update()
    end)
  end
end
