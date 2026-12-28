defmodule Kanban.Imports.RunDownload do
  @moduledoc """
  Who may download a file of a Jira import run: its data archive
  (`Kanban.Imports.Archive`) or its report (`Kanban.Imports.Report`).

  The person's account and role are read again from the database on every
  request, and `Kanban.Imports.Policy` is asked; having started the import
  gives nobody a right to it.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Imports
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Workspaces.Workspace

  @typedoc "A run, and who may download from it for which workspace."
  @type access :: %{run: Run.t(), user: User.t(), workspace: Workspace.t()}

  @doc """
  The run `run_id` for a download by the scope's user.

  The run must be in the scope's destination workspace and in one of
  `statuses`, and the user must be allowed to see it there (the `:view`
  action). Everything else is `{:error, :not_found}`, so a refused person
  cannot tell whether a run exists. A person who still reaches the workspace
  but may not import into it leaves an audit row of the refusal.
  """
  @spec authorize(Scope.t() | nil, integer(), [Run.status()]) ::
          {:ok, access()} | {:error, :not_found}
  def authorize(scope, run_id, statuses) when is_integer(run_id) and is_list(statuses) do
    with %Run{} = run <- destination_run(scope, run_id, statuses),
         {:ok, user, workspace} <- viewer(scope, run) do
      {:ok, %{run: run, user: user, workspace: workspace}}
    else
      _refused -> {:error, :not_found}
    end
  end

  defp destination_run(scope, run_id, statuses) do
    with %Workspace{} = destination <- Imports.destination_workspace(scope),
         %Run{status: status} = run <- Queries.get_run(destination, run_id),
         true <- status in statuses do
      run
    else
      _none_or_other_status -> nil
    end
  end

  defp viewer(scope, run) do
    with {:ok, fresh, workspace} <- Imports.reload(scope, run.workspace_id),
         :ok <-
           Imports.authorize(fresh, workspace, :view, surface: :controller, run_id: run.id),
         do: {:ok, fresh.user, workspace}
  end
end
