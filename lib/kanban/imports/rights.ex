defmodule Kanban.Imports.Rights do
  @moduledoc """
  Re-reads who is acting on an import, and checks their role again, at the
  moment of the action.

  `recheck/4` is the check behind every action on a run or a connection, by a
  person or by a job acting for the run's creator: the account and the
  workspace are read from the database (`reload/2`), then
  `Kanban.Imports.Policy.authorize/4` decides.

  Someone removed from the Organization no longer reaches its workspace, and
  someone disabled has no usable account, so `reload/2` refuses them before
  their role is looked at. `recheck/4` still asks the policy about them, so
  the refusal leaves the same `import_action_refused` audit row as any other
  person who is no longer an org-admin. The error returned stays the one from
  `reload/2`.
  """

  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Imports.Policy
  alias Kanban.Organizations
  alias Kanban.Repo
  alias Kanban.Workspaces
  alias Kanban.Workspaces.Workspace

  @type unavailable :: :user_unavailable | :workspace_unreachable

  @doc """
  Re-reads the scope's user and `workspace_id` from the database for an
  action, so the decision uses the current account and role, not the ones
  captured when the page mounted. Returns `{:ok, scope, workspace}`,
  `{:error, :user_unavailable}` when the user is gone or disabled (or there is
  no user), or `{:error, :workspace_unreachable}` when the workspace is no
  longer reachable for them. Writes nothing.
  """
  @spec reload(Scope.t() | nil, integer()) ::
          {:ok, Scope.t(), Workspace.t()} | {:error, unavailable()}
  def reload(%Scope{user: %User{id: user_id}}, workspace_id) when is_integer(workspace_id) do
    with {:ok, user} <- enabled_user(user_id),
         {:ok, workspace} <- reachable_workspace(workspace_id, user) do
      scope =
        user
        |> Scope.for_user()
        |> Scope.put_organization_membership(Organizations.get_membership(user))

      {:ok, scope, workspace}
    end
  end

  def reload(_scope, _workspace_id), do: {:error, :user_unavailable}

  @doc """
  `reload/2`, then `Kanban.Imports.Policy.authorize/4` for `action`: returns
  `{:ok, scope, workspace}` as they are now, or `{:error, reason}`. A refusal
  because the person is not, or is no longer, an enabled org-admin writes the
  `import_action_refused` audit row, whichever of the two refused.

  Options: those of `authorize/4`, `:surface` and `:run_id`; others are
  ignored.
  """
  @spec recheck(Scope.t() | nil, integer(), Policy.action(), keyword()) ::
          {:ok, Scope.t(), Workspace.t()} | {:error, unavailable() | Policy.refusal()}
  def recheck(scope, workspace_id, action, opts \\ []) do
    case reload(scope, workspace_id) do
      {:ok, fresh, workspace} ->
        with :ok <- Policy.authorize(fresh, workspace, action, opts), do: {:ok, fresh, workspace}

      {:error, _unavailable} = refused ->
        record_refusal(scope, workspace_id, action, opts)
        refused
    end
  end

  # The policy reads the role from the database, so asking it with the scope
  # the caller came with cannot let anyone in; its answer is not used. With
  # the import flag off it writes nothing, as for everyone.
  defp record_refusal(%Scope{user: %User{}} = scope, workspace_id, action, opts) do
    with %Workspace{} = workspace <- Repo.get(Workspace, workspace_id),
         do: Policy.authorize(scope, workspace, action, opts)
  end

  defp record_refusal(_no_user, _workspace_id, _action, _opts), do: :ok

  defp enabled_user(user_id) do
    case Accounts.get_user(user_id) do
      %User{disabled_at: nil} = user -> {:ok, user}
      _gone_or_disabled -> {:error, :user_unavailable}
    end
  end

  defp reachable_workspace(workspace_id, user) do
    case Workspaces.get_workspace(workspace_id, user) do
      %Workspace{} = workspace -> {:ok, workspace}
      _unreachable -> {:error, :workspace_unreachable}
    end
  end
end
