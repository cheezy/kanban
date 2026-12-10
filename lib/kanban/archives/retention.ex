defmodule Kanban.Archives.Retention do
  @moduledoc """
  Removes archived tasks older than a cutoff on a given set of boards, in
  batches, for `Kanban.Retention.PurgeWorker`. Reached through
  `Kanban.Archives.purge_archived_before/3`. The worker passes each
  Organization's boards, and the boards outside any Organization, with their
  own cutoffs, so a purge never reaches a board it was not given.

  A task is removed when its column is on one of the given boards and its
  `archived_at` is strictly older than the cutoff, except:

    * a goal while any of its children is not archived, or was archived at or
      after the cutoff, so a goal never disappears from under live work and no
      kept child loses its goal;
    * a task that an unarchived task on the same board still lists in its
      `dependencies`, mirroring the `:has_dependents` refusal of
      `Kanban.Tasks.delete_task/2`;
    * a task on a board under an active legal hold (an Organization,
      workspace or board hold), through `Kanban.LegalHolds.Coverage`
      (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §5.2);
    * a goal or duplicate original that a task on a held board names in its
      `parent_id` or `duplicate_of_id`, which removing it would clear.

  A hold placed while the purge runs makes the database refuse the next batch
  with `KLH01` (§7.2). The purge then stops and returns
  `{:legal_hold, tasks_removed, batches_run}`, keeping what earlier batches
  removed, so the caller can end that Organization's step for the night.

  Each batch is its own statement, so a batch that fails leaves the earlier
  ones deleted. The purge then stops and returns
  `{:error, tasks_removed, batches_run, exception}`, so the caller can still
  report the rows that are gone.

  Rows are removed `batch_size` at a time with one `DELETE` per batch, so a
  large backlog never holds one long lock; the loop stops when a batch removes
  fewer rows than the batch size. It deliberately does not call
  `Kanban.Tasks.delete_task/2`, which reorders live tasks,
  broadcasts, emits per-task telemetry and deletes a goal whose last child
  goes: none of that applies to rows already off the board. The database
  removes each task's history, comments, notifications, claim-expiry reports
  and labels with it, and clears `parent_id` and `duplicate_of_id` on any task
  that pointed at it. Running it again with the same cutoff removes nothing.

  `count_archived_before/2` counts what the purge would select on a set of
  boards, through the same board-scoped selection, so an Organization's estimate of what a
  shorter retention period would delete
  (`Kanban.Organizations.ArchivedTaskRetention`) applies the same rules. It
  leaves the hold rule out on purpose: a release estimate counts what a held
  board would lose once its hold is released. `count_held_before/2` counts
  the other side, the tasks past the cutoff kept only because a hold covers
  their board.
  """
  import Ecto.Query, warn: false

  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.LegalHolds.Coverage
  alias Kanban.LegalHolds.Enforcement
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Workspace

  @doc """
  Deletes the archived tasks on `board_ids` archived before `cutoff`,
  `batch_size` at a time, and returns `{tasks_removed, batches_run}`. An empty
  result returns `{0, 1}`; an empty board list deletes nothing and runs no
  statement, returning `{0, 0}`. A task on a held board is never selected.
  When the database refuses a batch because a hold was placed during the run,
  it stops and returns `{:legal_hold, tasks_removed, batches_run}`.
  When a batch fails on any other `Postgrex.Error` or on a
  `DBConnection.ConnectionError`, it stops and returns
  `{:error, tasks_removed, batches_run, exception}`, with what the earlier
  batches removed. Log the exception by its type or SQLSTATE only, never its
  message.
  """
  @spec purge_archived_before(DateTime.t(), pos_integer(), [pos_integer()]) ::
          {non_neg_integer(), non_neg_integer()}
          | {:legal_hold, non_neg_integer(), non_neg_integer()}
          | {:error, non_neg_integer(), non_neg_integer(), Exception.t()}
  def purge_archived_before(%DateTime{}, batch_size, [])
      when is_integer(batch_size) and batch_size > 0,
      do: {0, 0}

  def purge_archived_before(%DateTime{} = cutoff, batch_size, board_ids)
      when is_integer(batch_size) and batch_size > 0 and is_list(board_ids) do
    cutoff = DateTime.truncate(cutoff, :second)
    run_batches(fn -> delete_batch(cutoff, batch_size, board_ids) end, batch_size)
  end

  @doc """
  Calls `delete`, which removes one batch and returns its row count, until a
  batch removes fewer than `batch_size` rows, and returns what
  `purge_archived_before/3` returns. A batch that raises a `Postgrex.Error`
  or a `DBConnection.ConnectionError` stops the run, which keeps the count of
  the batches before it; any other exception is raised.
  """
  @spec run_batches((-> non_neg_integer()), pos_integer()) ::
          {non_neg_integer(), non_neg_integer()}
          | {:legal_hold, non_neg_integer(), non_neg_integer()}
          | {:error, non_neg_integer(), non_neg_integer(), Exception.t()}
  def run_batches(delete, batch_size)
      when is_function(delete, 0) and is_integer(batch_size) and batch_size > 0,
      do: run_batches(delete, batch_size, 0, 0)

  defp run_batches(delete, batch_size, removed, batches) do
    case run_batch(delete) do
      {:ok, count} when count < batch_size ->
        {removed + count, batches + 1}

      {:ok, count} ->
        run_batches(delete, batch_size, removed + count, batches + 1)

      stop ->
        stopped(stop, removed, batches + 1)
    end
  end

  # A stopped purge keeps what the batches before it removed.
  defp stopped(:legal_hold, removed, batches), do: {:legal_hold, removed, batches}
  defp stopped({:error, error}, removed, batches), do: {:error, removed, batches, error}

  defp run_batch(delete) do
    {:ok, delete.()}
  rescue
    error in Postgrex.Error ->
      if Enforcement.refusal?(error), do: :legal_hold, else: {:error, error}

    error in DBConnection.ConnectionError ->
      {:error, error}
  end

  # A savepoint inside a caller's transaction keeps it usable after a refusal.
  defp delete_batch(cutoff, batch_size, board_ids) do
    opts = if Repo.in_transaction?(), do: [mode: :savepoint], else: []

    {count, _rows} =
      from(t in Task, where: t.id in subquery(eligible_ids(cutoff, batch_size, board_ids)))
      |> Repo.delete_all(opts)

    count
  end

  @doc """
  Counts the archived tasks on `board_ids` that `purge_archived_before/3`
  would remove with `cutoff`: archived before it, less kept goals and tasks an
  unarchived task depends on. Returns 0 for no boards.
  """
  @spec count_archived_before(DateTime.t(), [pos_integer()]) :: non_neg_integer()
  def count_archived_before(%DateTime{}, []), do: 0

  def count_archived_before(%DateTime{} = cutoff, board_ids) when is_list(board_ids) do
    cutoff
    |> DateTime.truncate(:second)
    |> selection()
    |> on_boards(board_ids)
    |> select([t], count(t.id))
    |> Repo.one()
  end

  @doc """
  Counts the archived tasks on `board_ids` past `cutoff` that the purge would
  remove but for a legal hold covering their board: the same selection as
  `count_archived_before/2`, on held boards only. Returns 0 for no boards.
  """
  @spec count_held_before(DateTime.t(), [pos_integer()]) :: non_neg_integer()
  def count_held_before(%DateTime{}, []), do: 0

  def count_held_before(%DateTime{} = cutoff, board_ids) when is_list(board_ids) do
    cutoff
    |> DateTime.truncate(:second)
    |> selection()
    |> on_boards(board_ids)
    |> with_board_and_workspace()
    |> where(exists(Coverage.covering_hold_subquery()))
    |> select([t], count(t.id))
    |> Repo.one()
  end

  defp eligible_ids(cutoff, batch_size, board_ids) do
    cutoff
    |> selection()
    |> on_boards(board_ids)
    |> with_board_and_workspace()
    |> where(not exists(Coverage.covering_hold_subquery()))
    |> where(not exists(held_referrers()))
    |> order_by([t], t.id)
    |> limit(^batch_size)
    |> select([t], t.id)
  end

  # The tasks the purge removes with `cutoff`, shared by the purge and the count.
  defp selection(cutoff) do
    from(t in Task,
      as: :task,
      where: not is_nil(t.archived_at) and t.archived_at < ^cutoff,
      where: not exists(kept_children(cutoff)),
      where: not exists(unarchived_dependents())
    )
  end

  defp on_boards(query, board_ids) do
    from(t in query,
      join: c in Column,
      as: :column,
      on: c.id == t.column_id,
      where: c.board_id in ^board_ids
    )
  end

  # The bindings Coverage.covering_hold_subquery/0 reads.
  defp with_board_and_workspace(query) do
    from([column: c] in query,
      join: b in Board,
      as: :held_board,
      on: b.id == c.board_id,
      join: w in Workspace,
      as: :held_workspace,
      on: w.id == b.workspace_id
    )
  end

  defp kept_children(cutoff) do
    from(c in Task,
      where: c.parent_id == parent_as(:task).id,
      where: is_nil(c.archived_at) or c.archived_at >= ^cutoff,
      select: 1
    )
  end

  # A task on a held board whose parent or duplicate original is this task:
  # deleting it would clear that link on a held row.
  defp held_referrers do
    from(r in Task,
      join: rc in Column,
      on: rc.id == r.column_id,
      where: r.parent_id == parent_as(:task).id or r.duplicate_of_id == parent_as(:task).id,
      where: fragment("public.board_legal_hold_active(?)", rc.board_id),
      select: 1
    )
  end

  defp unarchived_dependents do
    from(d in Task,
      join: dc in Column,
      on: dc.id == d.column_id,
      join: tc in Column,
      on: tc.id == parent_as(:task).column_id,
      where: dc.board_id == tc.board_id and is_nil(d.archived_at),
      where: fragment("? && ARRAY[?]::varchar[]", d.dependencies, parent_as(:task).identifier),
      select: 1
    )
  end
end
