defmodule Kanban.LegalHolds.HeldBoard do
  @moduledoc """
  What a board page needs to disable its Delete actions under a legal hold
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §10.4), read once per page
  rather than once per row.

  On a held board every task, comment and attachment Delete is disabled, and
  so are the Delete of a column that holds any task (open or archived) and
  the Delete of a label a task carries: an empty column and an unused label
  can still be deleted (D16). The column and label sets are read only when
  the board is held.

  This only drives what the page shows. The contexts still refuse a delete on
  a held board, because a stale page can still send the event (§7.1).

  Takes a board id the caller has already authorized the viewer for, and
  says nothing about the hold itself: never its matter, reason or id (D3).
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Columns.Column
  alias Kanban.Labels.Label
  alias Kanban.Labels.TaskLabel
  alias Kanban.LegalHolds.Coverage
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @typedoc "A board's hold state as its page uses it."
  @type t :: %{
          held?: boolean(),
          used_column_ids: MapSet.t(pos_integer()),
          carried_label_ids: MapSet.t(pos_integer())
        }

  @doc "The hold state of a board nothing holds."
  @spec not_held() :: t()
  def not_held,
    do: %{held?: false, used_column_ids: MapSet.new(), carried_label_ids: MapSet.new()}

  @doc """
  The hold state of the board with id `board_id`. When no active hold covers
  it, `not_held/0`; otherwise `held?: true` with the ids of its columns that
  hold a task and of its labels a task carries.
  """
  @spec state(term()) :: t()
  def state(board_id) do
    if Coverage.held_board?(board_id) do
      %{
        held?: true,
        used_column_ids: used_column_ids(board_id),
        carried_label_ids: carried_label_ids(board_id)
      }
    else
      not_held()
    end
  end

  defp used_column_ids(board_id) do
    from(c in Column,
      join: t in Task,
      on: t.column_id == c.id,
      where: c.board_id == ^board_id,
      distinct: true,
      select: c.id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  defp carried_label_ids(board_id) do
    from(l in Label,
      join: tl in TaskLabel,
      on: tl.label_id == l.id,
      where: l.board_id == ^board_id,
      distinct: true,
      select: l.id
    )
    |> Repo.all()
    |> MapSet.new()
  end
end
