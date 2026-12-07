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
      `Kanban.Tasks.Lifecycle.delete_task/1`.

  Rows are removed `batch_size` at a time with one `DELETE` per batch, so a
  large backlog never holds one long lock; the loop stops when a batch removes
  fewer rows than the batch size. It deliberately does not call
  `Kanban.Tasks.Lifecycle.delete_task/1`, which reorders live tasks,
  broadcasts, emits per-task telemetry and deletes a goal whose last child
  goes: none of that applies to rows already off the board. The database
  removes each task's history, comments, notifications, claim-expiry reports
  and labels with it, and clears `parent_id` and `duplicate_of_id` on any task
  that pointed at it. Running it again with the same cutoff removes nothing.

  `count_archived_before/2` counts what the purge would select on a set of
  boards, through the same board-scoped selection, so an Organization's estimate of what a
  shorter retention period would delete
  (`Kanban.Organizations.ArchivedTaskRetention`) applies the same rules.
  """
  import Ecto.Query, warn: false

  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @doc """
  Deletes the archived tasks on `board_ids` archived before `cutoff`,
  `batch_size` at a time, and returns `{tasks_removed, batches_run}`. An empty
  result returns `{0, 1}`; an empty board list deletes nothing and runs no
  statement, returning `{0, 0}`.
  """
  @spec purge_archived_before(DateTime.t(), pos_integer(), [pos_integer()]) ::
          {non_neg_integer(), non_neg_integer()}
  def purge_archived_before(%DateTime{}, batch_size, [])
      when is_integer(batch_size) and batch_size > 0,
      do: {0, 0}

  def purge_archived_before(%DateTime{} = cutoff, batch_size, board_ids)
      when is_integer(batch_size) and batch_size > 0 and is_list(board_ids) do
    delete_batches(DateTime.truncate(cutoff, :second), batch_size, board_ids, 0, 0)
  end

  defp delete_batches(cutoff, batch_size, board_ids, removed, batches) do
    {count, _rows} =
      from(t in Task, where: t.id in subquery(eligible_ids(cutoff, batch_size, board_ids)))
      |> Repo.delete_all()

    removed = removed + count
    batches = batches + 1

    if count < batch_size,
      do: {removed, batches},
      else: delete_batches(cutoff, batch_size, board_ids, removed, batches)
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

  defp eligible_ids(cutoff, batch_size, board_ids) do
    cutoff
    |> selection()
    |> on_boards(board_ids)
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
      on: c.id == t.column_id,
      where: c.board_id in ^board_ids
    )
  end

  defp kept_children(cutoff) do
    from(c in Task,
      where: c.parent_id == parent_as(:task).id,
      where: is_nil(c.archived_at) or c.archived_at >= ^cutoff,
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
