defmodule Kanban.Archives.Retention do
  @moduledoc """
  Removes archived tasks older than a cutoff on a given set of boards, in
  batches, for `Kanban.Retention.PurgeWorker`. Reached through
  `Kanban.Archives.purge_archived_before/3`. The worker passes each
  Organization's boards, and the boards outside any Organization, with their
  own cutoffs, so a purge never reaches a board it was not given.

  A task is removed when its column is on one of the given boards and its
  `archived_at` is strictly older than the cutoff, except:

    * a task on a board under an active legal hold (an Organization,
      workspace or board hold), through `Kanban.LegalHolds.Coverage`
      (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §5.2);
    * a goal, duplicate original or dependency that a kept task points at: one
      that is not archived, was archived at or after the cutoff, is on a held
      board, or is itself kept by this rule. No such task then loses its goal,
      its original or a task it waits for. The cutoff is this purge's, also
      for a task on a board with a longer period.
      `Kanban.Archives.Retention.Links` defines the links.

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
  fewer rows than the batch size. A task goes no later than the tasks it
  points at, so a run that stops between batches, or a task restored between
  them, leaves no task whose goal, original or dependency is gone. Tasks that
  nothing points at go first, and a batch takes in every remaining task that
  points at one of its own, so it can be larger than `batch_size`. It
  deliberately does not call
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
  the other side, the tasks past the cutoff kept only because of a hold.
  """
  import Ecto.Query, warn: false

  alias Kanban.Archives.Retention.Links
  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.LegalHolds.Coverage
  alias Kanban.LegalHolds.Enforcement
  alias Kanban.Push.GoalProgressQueue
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

    batch = cutoff |> deletable(board_ids) |> Links.batch(cutoff, batch_size, board_ids)

    # A row that changed after the statement began is checked again by this
    # query's own conditions only, so the age is repeated: a task restored
    # meanwhile stays.
    {count, goal_ids} =
      from(t in Task,
        where: t.id in subquery(batch) and t.archived_at < ^cutoff,
        select: t.parent_id
      )
      |> Repo.delete_all(opts)

    # An archived task that was completed counted as done work of its goal.
    GoalProgressQueue.goals_changed(goal_ids)
    count
  end

  @doc """
  Counts the archived tasks on `board_ids` that `purge_archived_before/3`
  would remove with `cutoff` if no legal hold were active: archived before it,
  less those a kept task points at. Returns 0 for no boards.
  """
  @spec count_archived_before(DateTime.t(), [pos_integer()]) :: non_neg_integer()
  def count_archived_before(%DateTime{}, []), do: 0

  def count_archived_before(%DateTime{} = cutoff, board_ids) when is_list(board_ids) do
    cutoff = DateTime.truncate(cutoff, :second)

    cutoff
    |> selection(board_ids)
    |> Links.with_kept(cutoff, board_ids, holds: false)
    |> count()
  end

  @doc """
  Counts the archived tasks on `board_ids` past `cutoff` that the purge would
  remove but for a legal hold: `count_archived_before/2` less what the purge
  removes now. That is the tasks on held boards and the tasks only a held
  board's task keeps, on any board. Returns 0 for no boards.
  """
  @spec count_held_before(DateTime.t(), [pos_integer()]) :: non_neg_integer()
  def count_held_before(%DateTime{}, []), do: 0

  def count_held_before(%DateTime{} = cutoff, board_ids) when is_list(board_ids) do
    cutoff = DateTime.truncate(cutoff, :second)

    removed_now =
      cutoff
      |> deletable(board_ids)
      |> Links.with_kept(cutoff, board_ids, holds: true)
      |> count()

    count_archived_before(cutoff, board_ids) - removed_now
  end

  # The tasks the purge removes with `cutoff`, for a query with `"kept"`.
  defp deletable(cutoff, board_ids) do
    from([column: c] in selection(cutoff, board_ids),
      join: b in Board,
      as: :held_board,
      on: b.id == c.board_id,
      join: w in Workspace,
      as: :held_workspace,
      on: w.id == b.workspace_id,
      where: not exists(Coverage.covering_hold_subquery())
    )
  end

  # The tasks on `board_ids` past `cutoff` that no kept task points at, for a
  # query with the `"kept"` of `Links.with_kept/4`.
  defp selection(cutoff, board_ids) do
    from(t in Task,
      as: :task,
      join: c in Column,
      as: :column,
      on: c.id == t.column_id,
      where: c.board_id in ^board_ids and t.archived_at < ^cutoff,
      where: not exists(from(k in "kept", where: k.id == parent_as(:task).id, select: 1))
    )
  end

  defp count(query), do: query |> select([task: t], count(t.id)) |> Repo.one()
end
