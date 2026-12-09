defmodule Kanban.LegalHolds.Scopes do
  @moduledoc """
  What a legal hold can cover, and the name of what each one does cover, for
  the org-admin pages (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §6.1,
  §13).

  Everything is read from the Organization's own rows: its workspaces, and the
  boards in them. A personal workspace or a board in one has no Organization,
  so it is never offered, the same rule `Kanban.LegalHolds.Access.check_scope/3`
  applies when a hold is placed. These functions take no scope, so call them
  only after the caller's own org-admin check; `Kanban.LegalHolds` does.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Boards.Board
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.Organizations.Organization
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  @type option :: %{id: pos_integer(), name: String.t()}
  @type board_option :: %{id: pos_integer(), name: String.t(), workspace_name: String.t()}

  @doc """
  The Organization's workspaces and the boards in them, each by name, as
  `%{workspaces: [option], boards: [board_option]}`. Both lists are empty for
  an Organization with no workspace.
  """
  @spec options(pos_integer()) :: %{workspaces: [option()], boards: [board_option()]}
  def options(organization_id) when is_integer(organization_id) do
    workspaces =
      from(w in Workspace,
        where: w.organization_id == ^organization_id,
        order_by: [asc: w.name, asc: w.id],
        select: %{id: w.id, name: w.name}
      )
      |> Repo.all()

    boards =
      from(b in Board,
        join: w in Workspace,
        on: w.id == b.workspace_id,
        where: w.organization_id == ^organization_id,
        order_by: [asc: w.name, asc: b.name, asc: b.id],
        select: %{id: b.id, name: b.name, workspace_name: w.name}
      )
      |> Repo.all()

    %{workspaces: workspaces, boards: boards}
  end

  @doc """
  The name of what each of `holds` (all of one Organization) covers:
  `%{hold_id => name}`. A workspace or board that is no longer in the
  Organization has no name, so it maps to `nil`.
  """
  @spec names(pos_integer(), [LegalHold.t()]) :: %{pos_integer() => String.t() | nil}
  def names(_organization_id, []), do: %{}

  def names(organization_id, holds) do
    by_type = Enum.group_by(holds, & &1.scope_type, & &1.scope_id)

    found = %{
      organization: organization_names(organization_id),
      workspace: workspace_names(organization_id, Map.get(by_type, :workspace, [])),
      board: board_names(organization_id, Map.get(by_type, :board, []))
    }

    Map.new(holds, fn hold -> {hold.id, found[hold.scope_type][hold.scope_id]} end)
  end

  defp organization_names(organization_id) do
    from(o in Organization, where: o.id == ^organization_id, select: {o.id, o.name})
    |> Repo.all()
    |> Map.new()
  end

  defp workspace_names(_organization_id, []), do: %{}

  defp workspace_names(organization_id, ids) do
    from(w in Workspace,
      where: w.id in ^ids and w.organization_id == ^organization_id,
      select: {w.id, w.name}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp board_names(_organization_id, []), do: %{}

  defp board_names(organization_id, ids) do
    from(b in Board,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      where: b.id in ^ids and w.organization_id == ^organization_id,
      select: {b.id, b.name}
    )
    |> Repo.all()
    |> Map.new()
  end
end
