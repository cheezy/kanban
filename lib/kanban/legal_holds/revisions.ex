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
end
