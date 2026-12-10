defmodule Kanban.LegalHolds.Revisions do
  @moduledoc """
  Reads the revisions the database keeps for held boards
  (`Kanban.LegalHolds.Revision`, design §6.5 and §9.3), and purges them 30
  days after the last hold they were kept for is released (`purge_released/2`,
  D4), for the nightly `Kanban.Retention.PurgeWorker`.
  """

  import Ecto.Query, warn: false

  alias Kanban.LegalHolds.Coverage
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.Revision
  alias Kanban.Repo

  @keep_after_release_days 30

  @doc """
  The number of revisions kept for `hold`: those whose `hold_ids` name it.

  It takes no scope, so call it only after the caller's own org-admin check.
  It returns a number, never a revision's content.

  ## Examples

      iex> count_for_hold(hold)
      3

  """
  @spec count_for_hold(LegalHold.t() | pos_integer()) :: non_neg_integer()
  def count_for_hold(%LegalHold{id: id}), do: count_for_hold(id)

  def count_for_hold(hold_id) when is_integer(hold_id) do
    Revision
    |> where([r], fragment("? @> ?::bigint[]", r.hold_ids, ^[hold_id]))
    |> select([r], count(r.id))
    |> Repo.one()
  end

  @doc """
  The number of revisions kept for each of `hold_ids`, in one query:
  `%{hold_id => count}`, with every id present (`0` when none). Like
  `count_for_hold/1` it takes no scope.

  ## Examples

      iex> counts_for_holds([1, 2])
      %{1 => 3, 2 => 0}

  """
  @spec counts_for_holds([pos_integer()]) :: %{pos_integer() => non_neg_integer()}
  def counts_for_holds([]), do: %{}

  def counts_for_holds(hold_ids) when is_list(hold_ids) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT h.id, count(*)
        FROM legal_hold_revisions r
        CROSS JOIN LATERAL unnest(r.hold_ids) AS h(id)
        WHERE r.hold_ids && $1::bigint[] AND h.id = ANY($1::bigint[])
        GROUP BY h.id
        """,
        [hold_ids]
      )

    found = Map.new(rows, fn [id, count] -> {id, count} end)
    Map.new(hold_ids, &{&1, Map.get(found, &1, 0)})
  end

  @doc """
  Adds `hold`'s id to every revision already kept on a board its scope
  covers, so a hold placed after an edit keeps that edit's earlier version
  too: its count and its export include it, and releasing an earlier hold
  can't let the purge remove it. Run it in the transaction that inserts the
  hold. Returns how many revisions it added the hold to.

  ## Examples

      iex> keep_for_hold(organization_id, hold)
      2

  """
  @spec keep_for_hold(pos_integer(), LegalHold.t()) :: non_neg_integer()
  def keep_for_hold(organization_id, %LegalHold{id: hold_id} = hold) do
    board_ids = Coverage.covered_board_ids(organization_id, hold)

    {count, _rows} =
      from(r in Revision,
        where: r.board_id in ^board_ids,
        where: not fragment("? @> ?::bigint[]", r.hold_ids, ^[hold_id]),
        update: [set: [hold_ids: fragment("array_append(?, ?::bigint)", r.hold_ids, ^hold_id)]]
      )
      |> Repo.update_all([])

    count
  end

  @doc """
  Deletes the revisions whose holds are all released, the latest of those
  releases more than 30 days before `now`, `batch_size` at a time, and
  returns how many it deleted. A revision kept for any active hold, for a
  hold released within the last 30 days, or on a board an active hold covers
  now, stays. Holds are never deleted, so
  that is the same as: its `hold_ids` overlap the holds released before the
  cutoff and none of the others, which the GIN index on `hold_ids` serves.
  """
  @spec purge_released(DateTime.t(), pos_integer()) :: non_neg_integer()
  def purge_released(%DateTime{} = now, batch_size)
      when is_integer(batch_size) and batch_size > 0 do
    cutoff =
      now |> DateTime.truncate(:second) |> DateTime.add(-@keep_after_release_days, :day)

    {old, kept} = holds_by_release(cutoff)
    delete_revisions(old, kept, batch_size, 0)
  end

  defp holds_by_release(cutoff) do
    from(h in LegalHold, select: {h.id, not is_nil(h.released_at) and h.released_at < ^cutoff})
    |> Repo.all()
    |> Enum.split_with(&elem(&1, 1))
    |> then(fn {old, kept} -> {Enum.map(old, &elem(&1, 0)), Enum.map(kept, &elem(&1, 0))} end)
  end

  defp delete_revisions([], _kept, _batch_size, removed), do: removed

  defp delete_revisions(old, kept, batch_size, removed) do
    ids =
      from(r in Revision,
        where: fragment("? && ?::bigint[]", r.hold_ids, ^old),
        where: not fragment("? && ?::bigint[]", r.hold_ids, ^kept),
        where: not fragment("public.board_legal_hold_active(?)", r.board_id),
        order_by: r.id,
        limit: ^batch_size,
        select: r.id
      )

    {count, _rows} = from(r in Revision, where: r.id in subquery(ids)) |> Repo.delete_all()

    if count < batch_size,
      do: removed + count,
      else: delete_revisions(old, kept, batch_size, removed + count)
  end
end
