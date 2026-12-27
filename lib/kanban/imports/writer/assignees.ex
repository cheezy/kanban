defmodule Kanban.Imports.Writer.Assignees do
  @moduledoc """
  The Stride users the goals and tasks of one imported board are assigned to
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 13.2 and 15.1).

    * `match/3` matches the Jira assignees of a board plan by the rules of
      `Kanban.Imports.People.match/3`, before the board's transaction opens.
    * `add_to_board/4` adds them to the new board inside the transaction,
      through `Kanban.Imports.People.add_to_board/4`, which checks each one
      again. **Only somebody who passed is assigned anything**: `user_id/2`
      gives nobody for a person who was not matched or not added, and their
      tasks are written unassigned.
    * `record_unassigned/4` keeps which issues those are, for the report.

  The names, addresses and account ids are untrusted Jira text: an address is
  only compared with those of members, and an account id is only a map key.
  """

  alias Kanban.Accounts.User
  alias Kanban.Imports.Item
  alias Kanban.Imports.People
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.Writer.BoardPlan
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  @typedoc "The Stride user to assign, by Jira account id."
  @type user_ids :: %{optional(String.t()) => integer()}

  @doc """
  The assignees of `plan`'s goals and tasks who are Stride users the import
  may name in `run`'s workspace, with `importer` the user who imports.
  """
  @spec match(BoardPlan.t(), Run.t(), User.t()) :: [People.match()]
  def match(%BoardPlan{} = plan, %Run{workspace_id: workspace_id}, %User{} = importer) do
    people = plan |> assigned_items() |> People.collect()

    case Repo.get(Workspace, workspace_id) do
      %Workspace{} = workspace -> People.match(workspace, people, importer).matched
      nil -> []
    end
  end

  # The plan's assignees alone, in the shape People.collect/1 reads.
  defp assigned_items(plan) do
    for entry <- plan.goals ++ plan.tasks,
        do: %Item{
          external_id: entry.external_id,
          external_key: entry.external_key,
          assignee: entry.assignee
        }
  end

  @doc """
  Adds the people of `matches` to the board `board_id` with `:modify` access,
  on `repo`. Call it inside the board's transaction. Always returns
  `{:ok, user_ids}`, with only those who passed the checks.
  """
  @spec add_to_board(Ecto.Repo.t(), integer(), [People.match()], integer()) :: {:ok, user_ids()}
  def add_to_board(repo, board_id, matches, importer_id) do
    {:ok, %{added: added}} = People.add_to_board(repo, board_id, matches, importer_id)

    {:ok, Map.new(added, &{&1.person.account_id, &1.user_id})}
  end

  @doc """
  Keeps on `run_board` which of `entries` have a Jira assignee that
  `user_ids` gives nobody for, on `repo`. The import report reads them
  (`Kanban.Imports.Report.UnmatchedPeople`): matching the people again would
  say that somebody who joined later was assigned their work.
  """
  @spec record_unassigned(Ecto.Repo.t(), RunBoard.t(), [map()], user_ids()) ::
          {:ok, RunBoard.t()} | {:error, Ecto.Changeset.t()}
  def record_unassigned(repo, %RunBoard{} = run_board, entries, user_ids) do
    ids =
      for %{assignee: %{account_id: _id}} = entry <- entries,
          user_id(entry, user_ids) == nil,
          do: entry.external_id

    run_board |> Ecto.Changeset.change(unassigned_ids: ids) |> repo.update()
  end

  @doc """
  The user `entry` is assigned to, or nil.

      iex> alias Kanban.Imports.Writer.Assignees
      iex> Assignees.user_id(%{assignee: %{account_id: "a1"}}, %{"a1" => 7})
      7
      iex> Assignees.user_id(%{assignee: nil}, %{"a1" => 7})
      nil
  """
  @spec user_id(map(), user_ids()) :: integer() | nil
  def user_id(%{assignee: %{account_id: account_id}}, user_ids), do: Map.get(user_ids, account_id)
  def user_id(_entry, _user_ids), do: nil
end
