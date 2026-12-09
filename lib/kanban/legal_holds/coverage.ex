defmodule Kanban.LegalHolds.Coverage do
  @moduledoc """
  Which boards an active legal hold covers, worked out from where each board
  is now (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §6.2, §7.1).

  Nothing is stored per board: a board is held when an active hold (one with
  no `released_at`) names the board, the workspace it is in now, or that
  workspace's Organization, and the hold belongs to that same Organization.
  So a personal board moved into a held workspace is held at once, and a
  board in a personal workspace is never held.

  `held_board?/1` and `covering_hold_ids/1` take a board id only: they are the
  internal checks other contexts make before deleting, not something a person
  asks for, so they check no role.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.LegalHolds.Access
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Workspace

  @doc "Whether an active hold covers `board_id`. False for an invalid or unknown id."
  @spec held_board?(term()) :: boolean()
  def held_board?(board_id) do
    case Access.cast_id(board_id) do
      {:ok, id} -> id |> covering_query() |> Repo.exists?()
      :error -> false
    end
  end

  @doc "The ids of the active holds covering `board_id`, ascending. `[]` for an invalid id."
  @spec covering_hold_ids(term()) :: [pos_integer()]
  def covering_hold_ids(board_id) do
    case Access.cast_id(board_id) do
      {:ok, id} -> id |> covering_query() |> ordered_ids() |> Repo.all()
      :error -> []
    end
  end

  @doc """
  The ids among `board_ids` that an active hold covers, as a `MapSet`, in one
  query, for a page that lists many boards. Invalid ids are dropped.
  """
  @spec held_board_ids([term()]) :: MapSet.t(pos_integer())
  def held_board_ids(board_ids) when is_list(board_ids) do
    ids = for id <- board_ids, {:ok, cast} <- [Access.cast_id(id)], uniq: true, do: cast

    held_board_ids_query(ids)
    |> Repo.all()
    |> MapSet.new()
  end

  defp held_board_ids_query([]), do: from(b in Board, where: false, select: b.id)

  defp held_board_ids_query(ids) do
    from(b in Board,
      as: :held_board,
      join: w in Workspace,
      as: :held_workspace,
      on: w.id == b.workspace_id,
      where: b.id in ^ids,
      where: exists(covering_hold_subquery()),
      select: b.id
    )
  end

  @doc """
  A subquery of the active holds covering one board, for an `exists/1` in a
  query that binds the board `as: :held_board` and its workspace
  `as: :held_workspace`. The same rule as `held_board?/1`.
  """
  @spec covering_hold_subquery() :: Ecto.Query.t()
  def covering_hold_subquery do
    from(h in LegalHold,
      where:
        is_nil(h.released_at) and
          h.organization_id == parent_as(:held_workspace).organization_id,
      where:
        (h.scope_type == ^:board and h.scope_id == parent_as(:held_board).id) or
          (h.scope_type == ^:workspace and h.scope_id == parent_as(:held_workspace).id) or
          (h.scope_type == ^:organization and
             h.scope_id == parent_as(:held_workspace).organization_id),
      select: 1
    )
  end

  @doc """
  For each of `holds` (all of one Organization), the boards its scope covers
  now and the tasks on them, open and archived:
  `%{hold_id => %{board_count: n, task_count: n}}`.
  """
  @spec counts(pos_integer(), [LegalHold.t()]) :: %{
          pos_integer() => %{board_count: non_neg_integer(), task_count: non_neg_integer()}
        }
  def counts(_organization_id, []), do: %{}

  def counts(organization_id, holds) do
    boards = organization_boards(organization_id)
    Map.new(holds, fn hold -> {hold.id, count_for(hold, boards)} end)
  end

  @doc """
  The ids of the boards `hold` (of `organization_id`) covers now and no other
  active hold of the Organization covers, for a release's estimate: once
  `hold` is released, only these boards lose their hold.
  """
  @spec released_board_ids(pos_integer(), LegalHold.t()) :: [pos_integer()]
  def released_board_ids(organization_id, %LegalHold{id: hold_id} = hold) do
    others = from(h in covering_hold_subquery(), where: h.id != ^hold_id)

    from(b in Board,
      as: :held_board,
      join: w in Workspace,
      as: :held_workspace,
      on: w.id == b.workspace_id,
      where: w.organization_id == ^organization_id,
      where: not exists(others),
      order_by: b.id,
      select: b.id
    )
    |> scoped_to(hold)
    |> Repo.all()
  end

  @doc """
  The workspaces of `organization_id` that `hold` covers now, oldest first,
  each with the boards a hold export of it is limited to: `[board_id]` for a
  board hold (in the board's workspace now), `[]` — every board of the
  workspace — for a workspace or Organization hold. Released or not: a
  released hold can still be exported. `[]` when it covers none.
  """
  @spec covered_workspaces(pos_integer(), LegalHold.t()) :: [{Workspace.t(), [pos_integer()]}]
  def covered_workspaces(organization_id, %LegalHold{} = hold) do
    from(w in Workspace,
      as: :held_workspace,
      where: w.organization_id == ^organization_id and not w.personal,
      order_by: w.id
    )
    |> workspaces_of(hold)
    |> Repo.all()
    |> Enum.map(&{&1, export_board_ids(hold)})
  end

  defp workspaces_of(query, %LegalHold{scope_type: :organization}), do: query

  defp workspaces_of(query, %LegalHold{scope_type: :workspace, scope_id: id}),
    do: from([held_workspace: w] in query, where: w.id == ^id)

  defp workspaces_of(query, %LegalHold{scope_type: :board, scope_id: id}) do
    from([held_workspace: w] in query,
      join: b in Board,
      on: b.workspace_id == w.id,
      where: b.id == ^id
    )
  end

  defp export_board_ids(%LegalHold{scope_type: :board, scope_id: id}), do: [id]
  defp export_board_ids(%LegalHold{}), do: []

  @doc """
  The ids of every board of `organization_id` that `hold`'s scope covers now,
  ascending, released or not.
  """
  @spec covered_board_ids(pos_integer(), LegalHold.t()) :: [pos_integer()]
  def covered_board_ids(organization_id, %LegalHold{} = hold) do
    from(b in Board,
      as: :held_board,
      join: w in Workspace,
      as: :held_workspace,
      on: w.id == b.workspace_id,
      where: w.organization_id == ^organization_id and not w.personal,
      order_by: b.id,
      select: b.id
    )
    |> scoped_to(hold)
    |> Repo.all()
  end

  defp scoped_to(query, %LegalHold{scope_type: :organization}), do: query

  defp scoped_to(query, %LegalHold{scope_type: :workspace, scope_id: id}),
    do: from([held_workspace: w] in query, where: w.id == ^id)

  defp scoped_to(query, %LegalHold{scope_type: :board, scope_id: id}),
    do: from([held_board: b] in query, where: b.id == ^id)

  defp ordered_ids(query), do: from(h in query, order_by: h.id, select: h.id)

  defp covering_query(board_id) do
    from(h in LegalHold,
      join: b in Board,
      on: b.id == ^board_id,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      where: is_nil(h.released_at) and h.organization_id == w.organization_id,
      where:
        (h.scope_type == ^:board and h.scope_id == b.id) or
          (h.scope_type == ^:workspace and h.scope_id == w.id) or
          (h.scope_type == ^:organization and h.scope_id == w.organization_id)
    )
  end

  # {board_id, workspace_id, task_count} for every board in the Organization.
  defp organization_boards(organization_id) do
    from(b in Board,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      left_join: c in Column,
      on: c.board_id == b.id,
      left_join: t in Task,
      on: t.column_id == c.id,
      where: w.organization_id == ^organization_id,
      group_by: [b.id, b.workspace_id],
      select: {b.id, b.workspace_id, count(t.id)}
    )
    |> Repo.all()
  end

  defp count_for(%LegalHold{scope_type: type, scope_id: scope_id}, boards) do
    covered = Enum.filter(boards, &covers?(type, scope_id, &1))

    %{
      board_count: length(covered),
      task_count: covered |> Enum.map(&elem(&1, 2)) |> Enum.sum()
    }
  end

  defp covers?(:organization, _scope_id, _board), do: true
  defp covers?(:workspace, scope_id, {_id, workspace_id, _count}), do: workspace_id == scope_id
  defp covers?(:board, scope_id, {id, _workspace_id, _count}), do: id == scope_id
end
