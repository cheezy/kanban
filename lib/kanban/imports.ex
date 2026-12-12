defmodule Kanban.Imports do
  @moduledoc """
  The Jira import context (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`).

  Every public function takes the caller's `current_scope` first, and the
  import pages, workers and rewrite API call only this module. Each action
  that starts or advances an import checks `authorize/4` first: the
  `:jira_import` flag, then the plan gate on the destination workspace, then
  the caller's org-admin role, read at the moment of use
  (`Kanban.Imports.Policy`).
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Imports.Policy
  alias Kanban.Workspaces.Workspace

  @doc "See `Kanban.Imports.Policy.can_import?/2`."
  @spec can_import?(Scope.t() | nil, Workspace.t()) :: boolean()
  defdelegate can_import?(scope, workspace), to: Policy

  @doc "See `Kanban.Imports.Policy.authorize/4`."
  @spec authorize(Scope.t() | nil, Workspace.t(), Policy.action(), keyword()) ::
          :ok | {:error, Policy.refusal()}
  defdelegate authorize(scope, workspace, action, opts \\ []), to: Policy
end
