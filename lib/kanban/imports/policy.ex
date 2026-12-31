defmodule Kanban.Imports.Policy do
  @moduledoc """
  Decides who may act on a Jira import, read at the moment of use.

  Only an enabled org-admin of the destination workspace's Organization may
  act (`Kanban.Workspaces.Policy.can_manage_workspace?/2`). Rights are read
  from the database on every call and never cached: `created_by_id` on a run
  or a connection grants nothing, so someone who has left the Organization,
  been disabled or stopped being an org-admin is refused, even for a run they
  started (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 19).

  Nobody may import into a personal workspace, its owner included, whether or
  not plans are enforced: it has no org-admins. With plans enforced step 2
  below refuses it, and otherwise step 3 does.

  `authorize/4` checks in a fixed order:

    1. The `:jira_import` feature flag, through `Kanban.FeatureFlags` with the
       caller's scope. Off, the import is hidden: `{:error, :not_found}`, with
       no audit row and no telemetry.
    2. The plan gate, `Kanban.Plans.check_workspace/3` on the destination
       workspace: `{:error, {:plan_required, :imports}}`, which emits
       `[:kanban, :plan, :feature_refused]`.
    3. The role. A refusal writes the `import_action_refused` audit event
       with the fixed names of the action and of the `:surface` it came from,
       and returns `{:error, :forbidden}`.

  `can_import?/2` asks the same three questions with no side effects, for
  deciding what to show. The flag only hides and never grants: the plan gate
  and the role check still run when it is on.

  Workers and the rewrite API have no signed-in user; they pass the scope of
  the run's creator (`Scope.for_user(creator)`), so a run stops when its
  creator loses the role (`docs/feature-flags.md`). The audit row of such a stop
  names the creator, who may have done nothing: another org-admin can have
  pressed Fetch. Its `surface` is `"oban"`, which tells it from a person's own
  attempt.

  The decision trusts the `%Workspace{}` it is given, so callers pass one
  loaded from the database by the target's id, never one built from request
  params.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Plans
  alias Kanban.Workspaces.Workspace

  @actions [
    :view,
    :manage_connection,
    :start_run,
    :fetch,
    :choose_paths,
    :import,
    :sign_off,
    :resync,
    :undo,
    :rewrite_api
  ]

  @type action ::
          :view
          | :manage_connection
          | :start_run
          | :fetch
          | :choose_paths
          | :import
          | :sign_off
          | :resync
          | :undo
          | :rewrite_api

  @type refusal :: :not_found | {:plan_required, :imports} | :forbidden

  @doc """
  The import actions `authorize/4` accepts; the audit row records one of
  these names, never free text.
  """
  @spec actions() :: [action()]
  def actions, do: @actions

  @doc """
  Returns true when the flag is on for the scope, the workspace is on a paid
  plan (or plans are not enforced) and the scope's user is an enabled
  org-admin of the workspace's Organization. Writes nothing and emits nothing.
  """
  @spec can_import?(Scope.t() | nil, Workspace.t()) :: boolean()
  def can_import?(scope, %Workspace{} = workspace) do
    FeatureFlags.enabled?(scope, :jira_import) and Plans.workspace_unlocked?(workspace) and
      org_admin?(scope, workspace)
  end

  @doc """
  Returns `:ok` when the scope may perform `action` on an import into
  `workspace`, checking the flag, then the plan gate, then the role.

  Options: `:surface`, the entry point, for the plan gate's telemetry and the
  audit row (one of `Kanban.Plans.surfaces/0`, default `:context`), and
  `:run_id`, recorded on the audit row when the action is on a run.

  Raises `ArgumentError` for an action outside `actions/0`, or a `:run_id`
  that is not an integer or nil.
  """
  @spec authorize(Scope.t() | nil, Workspace.t(), action(), keyword()) ::
          :ok | {:error, refusal()}
  def authorize(scope, %Workspace{} = workspace, action, opts \\ []) do
    validate_action!(action)
    run_id = validate_run_id!(Keyword.get(opts, :run_id))
    surface = Keyword.get(opts, :surface, :context)

    cond do
      not FeatureFlags.enabled?(scope, :jira_import) ->
        {:error, :not_found}

      Plans.check_workspace(workspace, :imports, surface: surface) != :ok ->
        {:error, {:plan_required, :imports}}

      org_admin?(scope, workspace) ->
        :ok

      true ->
        refuse(scope, workspace, action, run_id: run_id, surface: surface)
    end
  end

  defp org_admin?(%Scope{user: %User{} = user}, workspace),
    do: Kanban.Workspaces.Policy.can_manage_workspace?(user, workspace)

  defp org_admin?(_scope, _workspace), do: false

  defp refuse(scope, workspace, action, where) do
    who = [
      user_id: user_id(scope),
      organization_id: workspace.organization_id,
      workspace_id: workspace.id,
      action: Atom.to_string(action)
    ]

    where = Keyword.update!(where, :surface, &Atom.to_string/1)
    :ok = AuditLog.event(:import_action_refused, who ++ where)

    {:error, :forbidden}
  end

  defp user_id(%Scope{user: %User{id: id}}), do: id
  defp user_id(_scope), do: nil

  defp validate_action!(action) when action in @actions, do: :ok

  defp validate_action!(action) do
    raise ArgumentError,
          "unknown import action #{inspect(action)}; expected one of #{inspect(@actions)}"
  end

  # The audit row records ids only, so a run id is an integer or absent.
  defp validate_run_id!(run_id) when is_nil(run_id) or is_integer(run_id), do: run_id

  defp validate_run_id!(_run_id),
    do: raise(ArgumentError, ":run_id must be an integer run id or nil")
end
