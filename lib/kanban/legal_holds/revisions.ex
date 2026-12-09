defmodule Kanban.LegalHolds.Revisions do
  @moduledoc """
  Reads the revisions the database keeps for held boards
  (`Kanban.LegalHolds.Revision`, design §6.5 and §9.3). The revision purge
  comes later (H7).
  """

  import Ecto.Query, warn: false

  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.Revision
  alias Kanban.Repo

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
end
