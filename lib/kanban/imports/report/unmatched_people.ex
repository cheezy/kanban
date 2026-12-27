defmodule Kanban.Imports.Report.UnmatchedPeople do
  @moduledoc """
  The people the issues of a run name who matched no Stride user, for
  `Kanban.Imports.Report.Sources`.

  Import matches the assignees once, as it writes a board, and assigns nothing
  afterwards. So for them the report goes by what was written then, not by who
  is a member today: somebody who accepted an invitation later is still listed,
  since their work is still unassigned, and somebody who has left since is not,
  since theirs was assigned.

    * Whoever is the assignee of an issue some board wrote unassigned
      (`unassigned_ids` of `Kanban.Imports.RunBoard`) is listed.
    * Whoever is only the assignee of issues that were written assigned is not.
    * Anyone else (a reporter, a comment author, the assignee of an issue not
      written, or one on a board written before the ids were kept) is matched
      now, by `Kanban.Imports.People.match/3`.

  Nothing here authorizes. No Jira email address or account id leaves this
  module.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.User
  alias Kanban.Imports.Item
  alias Kanban.Imports.People
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  @typedoc "A person the issues name who matched no Stride user."
  @type person :: %{name: String.t() | nil, roles: [People.role()], issues: pos_integer()}

  @doc "The unmatched people of `run`, most issues first."
  @spec list(Run.t()) :: [person()]
  def list(%Run{} = run) do
    case Repo.get(Workspace, run.workspace_id) do
      nil -> []
      workspace -> list(run, workspace)
    end
  end

  defp list(run, workspace) do
    items = Staging.people_items(run)
    people = People.collect(items)
    unmatched = run |> unmatched_now(workspace, people) |> as_written(run, items)

    for person <- people,
        person.account_id in unmatched,
        do: Map.take(person, [:name, :roles, :issues])
  end

  # What the boards say of an assignee goes before what a match says now.
  defp as_written(unmatched_now, run, items) do
    unassigned = unassigned_ids(run)
    assigned = run |> written_ids() |> MapSet.difference(unassigned)

    unmatched_now
    |> MapSet.difference(accounts(items, assigned))
    |> MapSet.union(accounts(items, unassigned))
  end

  defp unmatched_now(run, workspace, people) do
    importer = (is_integer(run.created_by_id) && Repo.get(User, run.created_by_id)) || %User{}

    workspace
    |> People.match(people, importer)
    |> Map.fetch!(:unmatched)
    |> MapSet.new(& &1.account_id)
  end

  # The Jira accounts the issues with these ids are assigned to.
  defp accounts(items, ids) do
    for %Item{assignee: %{account_id: account_id}} = item <- items,
        item.external_id in ids,
        into: MapSet.new(),
        do: account_id
  end

  defp unassigned_ids(%Run{id: run_id}) do
    from(b in RunBoard,
      where: b.run_id == ^run_id and not is_nil(b.unassigned_ids),
      select: b.unassigned_ids
    )
    |> Repo.all()
    |> Enum.concat()
    |> MapSet.new()
  end

  # Every issue on a board that kept its unassigned ones.
  defp written_ids(%Run{id: run_id}) do
    from(l in TaskLink,
      join: b in RunBoard,
      on: b.run_id == l.run_id and b.board_id == l.board_id,
      where: l.run_id == ^run_id and not is_nil(b.unassigned_ids),
      select: l.external_id
    )
    |> Repo.all()
    |> MapSet.new()
  end
end
