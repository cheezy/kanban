defmodule Kanban.Archives.Retention.Links do
  @moduledoc """
  Which archived tasks the retention purge keeps, or deletes together,
  because one task points at another. Used by `Kanban.Archives.Retention` and
  `Kanban.Archives.RetentionStatus`, so what the purge does and what the
  Archive page says follow one definition.

  A task points at:

    * its goal (`parent_id`), on any board;
    * the original it duplicates (`duplicate_of_id`), on any board of the same
      Organization (or of the same workspace, outside one), so nobody can keep
      another Organization's task by naming it. A task on a board under a legal
      hold points at its original wherever it is, since clearing the link would
      change a held row;
    * each task its `dependencies` list, on its own board, since identifiers
      are only unique there.

  Deleting a task that a surviving task points at would clear the first two
  links and leave the third naming a task that is gone. So a task is kept
  while a kept task points at it, through a chain of any length. Only a task
  the purge keeps for a reason of its own starts a chain, so archived tasks
  that point at each other never keep each other forever.

  Every function returns a query and runs none. They share two common table
  expressions:

    * `"linked_boards"`: the given boards, and each board with a task that
      points at an archived task of one of them, through a chain of any
      length, with whether an active legal hold covers it (`held`) and its
      Organization's id, or its workspace's negated (`owner`);
    * `"links"`: one row for each link from a task on those boards to a task
      archived before the cutoff, with `source_kept` saying that the purge
      keeps the source for a reason of its own.

  The links are read as one set and joined, never looked up task by task,
  because the purge reads them again for every batch.
  """

  import Ecto.Query, warn: false

  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Workspace

  # Every archived task is archived before this.
  @any_time ~U[9999-12-31 23:59:59Z]

  @doc """
  Adds the common table expression `"kept"` (one `id` column) to `query`: the
  tasks archived before `cutoff` that a kept task points at.

  A chain starts at a task that is not archived, or was archived at or after
  `cutoff`. With `holds: true` it also starts at a task on a board under an
  active legal hold.
  """
  @spec with_kept(Ecto.Queryable.t(), DateTime.t(), [pos_integer()], holds: boolean()) ::
          Ecto.Query.t()
  def with_kept(query, %DateTime{} = cutoff, board_ids, holds: holds?) do
    first = from(l in "links", where: l.source_kept, select: %{id: l.target_id})

    next =
      from(k in "kept",
        join: l in "links",
        on: l.source_id == k.id,
        select: %{id: l.target_id}
      )

    query
    |> with_links(cutoff, board_ids, holds?)
    |> with_cte("kept", as: ^union(first, ^next))
  end

  @doc """
  The ids of one batch: at most `batch_size` of the tasks `deletable`
  selects, and every task on `board_ids` that points at one of them, however
  long the chain. `deletable` binds the task as `:task` and may read
  `"kept"`, which this adds with the holds.

  Tasks nothing points at are taken first, so a batch rarely grows past
  `batch_size`.
  """
  @spec batch(Ecto.Query.t(), DateTime.t(), pos_integer(), [pos_integer()]) :: Ecto.Query.t()
  def batch(deletable, %DateTime{} = cutoff, batch_size, board_ids) do
    # Not a join either: see sources/1.
    targets = from(l in "links", distinct: true, select: l.target_id)

    seeds =
      from([task: t] in deletable,
        order_by: [asc: t.id in subquery(targets), asc: t.id],
        limit: ^batch_size,
        select: %{id: t.id}
      )

    first = from(s in subquery(seeds), select: %{id: s.id})

    next =
      from(b in "batch",
        join: l in "links",
        on: l.target_id == b.id,
        where: l.source_board_id in ^board_ids,
        select: %{id: l.source_id}
      )

    from(b in "batch", select: b.id)
    |> with_kept(cutoff, board_ids, holds: true)
    |> with_cte("batch", as: ^union(first, ^next))
  end

  @doc """
  For each task in `ids`, all on `board_id`, one row per task that points at
  it through a chain of any length, itself included: `%{row_id, id, kept}`.
  `kept` says that the task is not archived, or is on a board under a legal
  hold; it is false for the task itself. A chain stops at a task that is not
  archived, since that task is kept whatever points at it.
  """
  @spec referrers_of([pos_integer()], pos_integer()) :: Ecto.Query.t()
  def referrers_of(ids, board_id) do
    first =
      from(t in Task, where: t.id in ^ids, select: %{row_id: t.id, id: t.id, kept: false})

    next =
      from(r in "referrers",
        join: l in "links",
        on: l.target_id == r.id,
        select: %{row_id: r.row_id, id: l.source_id, kept: l.source_kept}
      )

    from(r in "referrers", select: %{row_id: r.row_id, id: r.id, kept: r.kept})
    |> with_links(@any_time, [board_id], true)
    |> with_cte("referrers", as: ^union(first, ^next))
  end

  defp with_links(query, cutoff, board_ids, holds?) do
    query
    |> recursive_ctes(true)
    |> with_cte("linked_boards", as: ^linked_boards(cutoff, board_ids, holds?))
    |> with_cte("links", as: ^links(cutoff))
  end

  defp linked_boards(cutoff, board_ids, holds?) do
    first =
      from(b in Board,
        join: w in Workspace,
        on: w.id == b.workspace_id,
        where: b.id in ^board_ids,
        select: %{
          id: b.id,
          owner: fragment("COALESCE(?, -?)", w.organization_id, w.id),
          held: type(^holds?, :boolean) and fragment("public.board_legal_hold_active(?)", b.id)
        }
      )

    next =
      from(p in subquery(pointing_boards(cutoff)),
        join: b in Board,
        on: b.id == p.board_id,
        join: w in Workspace,
        on: w.id == b.workspace_id,
        select: %{
          id: b.id,
          owner: fragment("COALESCE(?, -?)", w.organization_id, w.id),
          held: type(^holds?, :boolean) and fragment("public.board_legal_hold_active(?)", b.id)
        }
      )

    union(first, ^next)
  end

  # The other boards with a task that points at an archived task of a linked
  # board. The two links are one list joined on equality: joined on `parent_id`
  # or `duplicate_of_id`, Postgres compares every pair of tasks.
  defp pointing_boards(cutoff) do
    to_goals =
      from(s in Task,
        where: not is_nil(s.parent_id),
        select: %{target_id: s.parent_id, column_id: s.column_id}
      )

    to_originals =
      from(s in Task,
        where: not is_nil(s.duplicate_of_id),
        select: %{target_id: s.duplicate_of_id, column_id: s.column_id}
      )

    from(b in "linked_boards",
      join: tc in Column,
      on: tc.board_id == b.id,
      join: t in Task,
      on: t.column_id == tc.id and t.archived_at < ^cutoff,
      join: s in subquery(union_all(to_goals, ^to_originals)),
      on: s.target_id == t.id,
      join: sc in Column,
      on: sc.id == s.column_id and sc.board_id != b.id,
      distinct: true,
      select: %{board_id: sc.board_id}
    )
  end

  defp links(cutoff) do
    to_goals =
      from([source: s] in sources(cutoff),
        join: t in Task,
        on: t.id == s.parent_id and t.archived_at < ^cutoff,
        select_merge: %{target_id: t.id}
      )

    to_originals =
      from([source: s, column: sc] in sources(cutoff),
        join: t in Task,
        on: t.id == s.duplicate_of_id and t.archived_at < ^cutoff,
        join: tc in Column,
        on: tc.id == t.column_id,
        where:
          tc.board_id == sc.board_id or
            fragment(
              """
              EXISTS (
                SELECT 1 FROM linked_boards s JOIN linked_boards t ON t.owner = s.owner OR s.held
                WHERE s.id = ? AND t.id = ?
              )
              """,
              sc.board_id,
              tc.board_id
            ),
        select_merge: %{target_id: t.id}
      )

    named =
      from([source: t, column: c] in on_linked_boards(),
        where: t.archived_at < ^cutoff,
        select: %{id: t.id, identifier: t.identifier, board_id: c.board_id}
      )

    to_dependencies =
      from([source: s, column: sc] in sources(cutoff),
        inner_lateral_join: d in fragment("SELECT unnest(?) AS identifier", s.dependencies),
        on: true,
        join: t in subquery(named),
        on: t.identifier == d.identifier and t.board_id == sc.board_id,
        select_merge: %{target_id: t.id}
      )

    to_goals |> union_all(^to_originals) |> union_all(^to_dependencies)
  end

  # The linked boards' columns are an array, not a join: Postgres guesses far
  # too many rows for a recursive expression. Joined, that guess reads every
  # board's tasks, and gives every later join a plan that takes minutes on a
  # large board.
  defp on_linked_boards do
    from(s in Task,
      as: :source,
      join: c in Column,
      as: :column,
      on: c.id == s.column_id,
      where:
        s.column_id in fragment(
          "ARRAY(SELECT c.id FROM columns c JOIN linked_boards b ON b.id = c.board_id)"
        )
    )
  end

  defp sources(cutoff) do
    from([source: s, column: c] in on_linked_boards(),
      select: %{
        source_id: s.id,
        source_board_id: c.board_id,
        source_kept:
          is_nil(s.archived_at) or s.archived_at >= ^cutoff or
            fragment(
              "EXISTS (SELECT 1 FROM linked_boards b WHERE b.held AND b.id = ?)",
              c.board_id
            )
      }
    )
  end
end
