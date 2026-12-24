defmodule Kanban.Imports do
  @moduledoc """
  The Jira import context (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`).

  Every public function takes the caller's `current_scope` first, and the
  import pages, workers and rewrite API call only this module, which
  delegates to the focused modules beside it (`Kanban.Imports.Page`,
  `Kanban.Imports.Fetch`, `Kanban.Imports.Paths`,
  `Kanban.Imports.Importing`, `Kanban.Imports.Rewrites`,
  `Kanban.Imports.Review`, `Kanban.Imports.Attachments.Retry`,
  `Kanban.Imports.Undo`). Each action
  that starts or advances an import checks `authorize/4` first: the
  `:jira_import` flag, then the plan gate on the destination workspace, then
  the caller's org-admin role, read at the moment of use
  (`Kanban.Imports.Policy`). Rendering decisions use the side-effect-free
  `can_import?/2` and `page_state/2`, so viewing a page never writes an audit
  row.
  """

  alias Ecto.Changeset
  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports.Attachments.Retry
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.FileChoice
  alias Kanban.Imports.Importing
  alias Kanban.Imports.Page
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Planner
  alias Kanban.Imports.Policy
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Report
  alias Kanban.Imports.Review
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrites
  alias Kanban.Imports.Run
  alias Kanban.Imports.SourceLink
  alias Kanban.Imports.Sources.JiraCloud
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.TaskLink.Display
  alias Kanban.Imports.Undo
  alias Kanban.Organizations
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Workspaces
  alias Kanban.Workspaces.Workspace

  @type page_state :: Page.page_state()

  @typedoc """
  Why a connection action did not happen. The first five are refusals
  (`authorize/4` and `reload/2`); `:connection_not_found` means the
  connection is gone (deleted in another tab); `{:source, reason}` carries a
  Jira client error (`Kanban.Imports.Sources.JiraCloud.Client.error/0` or
  `:not_cloud`), which never holds a credential.
  """
  @type connection_error ::
          Policy.refusal()
          | :user_unavailable
          | :workspace_unreachable
          | :connection_not_found
          | {:source, term()}

  @typedoc """
  Why a run action did not happen: a refusal (`authorize/4` and `reload/2`),
  an archived destination workspace, a move not in
  `Kanban.Imports.Run.transitions/0`, or a run that another caller has
  already moved (`:stale`).
  """
  @type run_error ::
          Policy.refusal()
          | :user_unavailable
          | :workspace_unreachable
          | :workspace_archived
          | :invalid_transition
          | :stale

  @doc """
  Whether the `:jira_import` flag is on for the scope (`Kanban.FeatureFlags`).
  The import pages and the SideNav entry ask this; with it off they are hidden.
  """
  @spec enabled?(Scope.t() | nil) :: boolean()
  def enabled?(scope), do: FeatureFlags.enabled?(scope, :jira_import)

  @doc "See `Kanban.Imports.Policy.can_import?/2`."
  @spec can_import?(Scope.t() | nil, Workspace.t()) :: boolean()
  defdelegate can_import?(scope, workspace), to: Policy

  @doc "See `Kanban.Imports.Policy.authorize/4`."
  @spec authorize(Scope.t() | nil, Workspace.t(), Policy.action(), keyword()) ::
          :ok | {:error, Policy.refusal()}
  defdelegate authorize(scope, workspace, action, opts \\ []), to: Policy

  @doc """
  The workspace an import from this scope would write to: the current
  workspace, or, for someone with no current workspace (no Organization), their
  personal workspace. `nil` when there is neither.
  """
  @spec destination_workspace(Scope.t() | nil) :: Workspace.t() | nil
  def destination_workspace(%Scope{workspace: %Workspace{} = workspace}), do: workspace

  def destination_workspace(%Scope{user: %User{} = user}),
    do: Workspaces.get_personal_workspace(user)

  def destination_workspace(_scope), do: nil

  @doc "See `Kanban.Imports.Page.page_state/2`."
  @spec page_state(Scope.t() | nil, Workspace.t() | nil) :: page_state()
  defdelegate page_state(scope, workspace), to: Page

  @doc "See `Kanban.Imports.Page.org_admin_names/2`."
  @spec org_admin_names(Scope.t() | nil, Workspace.t() | nil) :: [String.t()]
  defdelegate org_admin_names(scope, workspace), to: Page

  @doc "See `Kanban.Imports.Fetch.start_fetch/3`."
  @spec start_fetch(Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, Run.t()} | {:error, run_error() | :invalid_scope}
  defdelegate start_fetch(scope, run, opts \\ []), to: Fetch

  @doc "See `Kanban.Imports.Fetch.cancel_run/3`."
  @spec cancel_run(Scope.t() | nil, Run.t(), keyword()) :: {:ok, Run.t()} | {:error, run_error()}
  defdelegate cancel_run(scope, run, opts \\ []), to: Fetch

  @doc "See `Kanban.Imports.Paths.list_paths/2`."
  @spec list_paths(Scope.t() | nil, integer()) ::
          {:ok, %{run: Run.t(), rows: [Paths.row()]}} | {:error, :not_found}
  defdelegate list_paths(scope, run_id), to: Paths

  @doc "See `Kanban.Imports.Paths.leave_in_jira/5`."
  @spec leave_in_jira(Scope.t() | nil, Run.t(), String.t(), String.t() | nil, keyword()) ::
          {:ok, Run.t()} | {:error, Paths.error()}
  defdelegate leave_in_jira(scope, run, group, reason, opts \\ []), to: Paths

  @doc "See `Kanban.Imports.Paths.undo_leave/4`."
  @spec undo_leave(Scope.t() | nil, Run.t(), String.t(), keyword()) ::
          {:ok, Run.t()} | {:error, run_error() | :not_fetched}
  defdelegate undo_leave(scope, run, group, opts \\ []), to: Paths

  @doc "See `Kanban.Imports.FileChoice.choose/4`."
  @spec choose_files(Scope.t() | nil, Run.t(), FileChoice.choice(), keyword()) ::
          {:ok, Run.t()} | {:error, run_error() | :not_fetched}
  defdelegate choose_files(scope, run, choice, opts \\ []), to: FileChoice, as: :choose

  @doc "See `Kanban.Imports.FileChoice.link_only?/1`."
  @spec link_only?(Run.t()) :: boolean()
  defdelegate link_only?(run), to: FileChoice

  @doc "See `Kanban.Imports.Planner.preview/2`."
  @spec preview(Scope.t() | nil, integer()) ::
          {:ok, %{run: Run.t(), plan: Planner.t()}} | {:error, :not_found}
  defdelegate preview(scope, run_id), to: Planner

  @doc "See `Kanban.Imports.Importing.start_import/3`."
  @spec start_import(Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, Run.t()} | {:error, run_error() | :not_importable}
  defdelegate start_import(scope, run, opts \\ []), to: Importing

  @doc "See `Kanban.Imports.Importing.board_entries/1`."
  @spec import_boards(%{progress: map() | nil}) :: [Importing.board_entry()]
  defdelegate import_boards(run), to: Importing, as: :board_entries

  @doc "See `Kanban.Imports.Rewrites.list_rewrites/3`."
  @spec list_rewrites(Scope.t() | nil, integer(), %{String.t() => Rewrites.group()}) ::
          {:ok, %{rewrites: [Rewrites.view()], groups: %{String.t() => Rewrites.group()}}}
          | {:error, :not_found}
  defdelegate list_rewrites(scope, run_id, known \\ %{}), to: Rewrites

  @doc "See `Kanban.Imports.Report.run_report/2`."
  @spec run_report(Scope.t() | nil, integer()) :: {:ok, Report.t()} | {:error, :not_found}
  defdelegate run_report(scope, run_id), to: Report

  @doc "See `Kanban.Imports.Attachments.Retry.retry_failed_files/3`."
  @spec retry_failed_files(Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, non_neg_integer()} | {:error, Retry.error()}
  defdelegate retry_failed_files(scope, run, opts \\ []), to: Retry

  @doc "See `Kanban.Imports.Rewrites.leave_rewrite_in_jira/5`."
  @spec leave_rewrite_in_jira(Scope.t() | nil, Run.t(), integer(), String.t() | nil, keyword()) ::
          {:ok, Rewrite.t()} | {:error, Rewrites.error()}
  defdelegate leave_rewrite_in_jira(scope, run, rewrite_id, reason, opts \\ []), to: Rewrites

  @doc "See `Kanban.Imports.Review.rewrite_page/3`."
  @spec rewrite_page(Scope.t() | nil, integer(), integer()) ::
          {:ok, Review.View.t()} | {:error, :not_found}
  defdelegate rewrite_page(scope, run_id, rewrite_id), to: Review

  @doc "See `Kanban.Imports.Review.tick/5`."
  @spec tick(Scope.t() | nil, Rewrite.t(), String.t(), boolean(), keyword()) ::
          {:ok, Rewrite.t()} | {:error, Review.error()}
  defdelegate tick(scope, rewrite, key, reviewed?, opts \\ []), to: Review

  @doc "See `Kanban.Imports.Review.mark_dropped/6`."
  @spec mark_dropped(
          Scope.t() | nil,
          Rewrite.t(),
          String.t(),
          String.t() | nil,
          term(),
          keyword()
        ) ::
          {:ok, Rewrite.t()} | {:error, Review.error()}
  defdelegate mark_dropped(scope, rewrite, key, id, reason, opts \\ []), to: Review

  @doc "See `Kanban.Imports.Review.leave_out_task/5`."
  @spec leave_out_task(Scope.t() | nil, Rewrite.t(), integer(), boolean(), keyword()) ::
          {:ok, Rewrite.t()} | {:error, Review.error()}
  defdelegate leave_out_task(scope, rewrite, index, left_out?, opts \\ []), to: Review

  @doc "See `Kanban.Imports.Review.send_back/4`."
  @spec send_back(Scope.t() | nil, Rewrite.t(), term(), keyword()) ::
          {:ok, Rewrite.t()} | {:error, Review.error()}
  defdelegate send_back(scope, rewrite, note, opts \\ []), to: Review

  @doc "See `Kanban.Imports.Review.retry_files/3`."
  @spec retry_files(Scope.t() | nil, Rewrite.t(), keyword()) ::
          {:ok, non_neg_integer()} | {:error, run_error()}
  defdelegate retry_files(scope, rewrite, opts \\ []), to: Review

  @doc "See `Kanban.Imports.Rewrite.Writer.sign_off/3`."
  @spec sign_off(Scope.t() | nil, Rewrite.t(), keyword()) ::
          {:ok, Rewrite.Writer.summary()} | {:error, Rewrite.Writer.error()}
  defdelegate sign_off(scope, rewrite, opts \\ []), to: Rewrite.Writer

  @doc "See `Kanban.Imports.Undo.preview/2`."
  @spec undo_preview(Scope.t() | nil, Run.t()) ::
          {:ok, Undo.preview()} | {:error, :invalid_transition | :not_found}
  defdelegate undo_preview(scope, run), to: Undo, as: :preview

  @doc "See `Kanban.Imports.Undo.undo/3`."
  @spec undo_run(Scope.t() | nil, Run.t(), keyword()) :: {:ok, Run.t()} | {:error, Undo.error()}
  defdelegate undo_run(scope, run, opts \\ []), to: Undo, as: :undo

  @doc "See `Kanban.Imports.TaskLink.Display.task_link_for/2`."
  @spec task_link_for(Scope.t() | nil, term()) :: TaskLink.t() | nil
  defdelegate task_link_for(scope, task), to: Display

  @doc "See `Kanban.Imports.SourceLink.Display.source_links_for/2`."
  @spec source_links_for(Scope.t() | nil, term()) :: [SourceLink.Display.source()]
  defdelegate source_links_for(scope, task), to: SourceLink.Display

  @doc """
  Subscribes the caller to the run `run_id`'s changes
  (`Kanban.Imports.Fetch.subscribe/1`), only once `get_run/2` has found the
  run for this scope: anyone else gets `{:error, :not_found}` and no
  subscription.
  """
  @spec subscribe_run(Scope.t() | nil, integer()) :: :ok | {:error, :not_found | term()}
  def subscribe_run(scope, run_id) when is_integer(run_id) do
    with {:ok, run} <- get_run(scope, run_id), do: Fetch.subscribe(run.id)
  end

  @doc """
  Re-reads the scope's user and `workspace_id` from the database for an
  action, so the decision uses the current account and role, not the ones
  captured when the page mounted. Returns `{:ok, scope, workspace}`,
  `{:error, :user_unavailable}` when the user is gone or disabled (or there is
  no user), or `{:error, :workspace_unreachable}` when the workspace is no
  longer reachable for them.
  """
  @spec reload(Scope.t() | nil, integer()) ::
          {:ok, Scope.t(), Workspace.t()}
          | {:error, :user_unavailable | :workspace_unreachable}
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
  The Jira connections saved in `workspace`, oldest first, without their
  tokens (`token_saved` says whether one is stored). An empty list for
  anyone who cannot import into it (`can_import?/2`). Writes nothing.
  """
  @spec list_connections(Scope.t() | nil, Workspace.t() | nil) :: [Connection.t()]
  def list_connections(scope, %Workspace{} = workspace) do
    if can_import?(scope, workspace),
      do: Queries.list_connections(workspace, source: :jira_cloud),
      else: []
  end

  def list_connections(_scope, _workspace), do: []

  @doc """
  Saves a Jira Cloud connection (site, email and API token from `attrs`) in
  the scope's destination workspace, and writes the
  `import_connection_created` audit event.

  The caller's org-admin role is read again first (`reload/2`, then
  `authorize/4` with `:manage_connection`), so someone demoted since the
  page opened is refused. Returns `{:ok, connection}` with `api_token`
  cleared and `token_saved: true`, so the token never leaves this module,
  `{:error, changeset}` for invalid attrs, or `{:error, reason}`
  (`t:connection_error/0`). Options: `:surface` for the plan gate's
  telemetry (default `:context`).
  """
  @spec create_connection(Scope.t() | nil, map(), keyword()) ::
          {:ok, Connection.t()} | {:error, Changeset.t() | connection_error()}
  def create_connection(scope, attrs, opts \\ []) when is_map(attrs) do
    with_connection_rights(scope, opts, fn actor, workspace ->
      in_transaction(fn ->
        with {:ok, connection} <- Queries.insert_connection(workspace, actor, attrs) do
          :ok =
            AuditLog.event(
              :import_connection_created,
              connection_audit(actor, workspace, connection.id)
            )

          {:ok, %{connection | api_token: nil, token_saved: true}}
        end
      end)
    end)
  end

  @doc """
  Tests a Jira connection without saving anything
  (`Kanban.Imports.Sources.JiraCloud.test_connection/1`).

  `attrs_or_id` is either the Connect form's attrs (site, email and token),
  validated as for a save, or the id of a connection saved in the scope's
  destination workspace, whose stored token is used. The role is checked
  first, so a refused caller never makes a request.

  Returns `{:ok, %{site: title, account: display_name}}`, `{:error,
  changeset}` for invalid attrs, `{:error, :connection_not_found}`, or
  `{:error, {:source, reason}}` when Jira or the client refuses (a saved
  connection with no usable token gives `{:source, :token_missing}`).
  """
  @spec test_connection(Scope.t() | nil, map() | integer(), keyword()) ::
          {:ok, %{site: String.t(), account: String.t()}}
          | {:error, Changeset.t() | connection_error()}
  def test_connection(scope, attrs_or_id, opts \\ [])
      when is_map(attrs_or_id) or is_integer(attrs_or_id) do
    with_connection_rights(scope, opts, fn _actor, workspace ->
      with {:ok, connection} <- connection_to_test(workspace, attrs_or_id) do
        connection
        |> JiraCloud.test_connection()
        |> source_result()
      end
    end)
  end

  @doc """
  Deletes the connection `connection_id` of the scope's destination
  workspace, and its stored credential with it, writing the
  `import_connection_deleted` audit event with reason `by_user`.

  Returns `:ok`, `{:error, :connection_not_found}` when it is already gone
  (no audit row is written then), or a refusal (`t:connection_error/0`).
  """
  @spec delete_connection(Scope.t() | nil, integer(), keyword()) ::
          :ok | {:error, connection_error()}
  def delete_connection(scope, connection_id, opts \\ []) when is_integer(connection_id) do
    with_connection_rights(scope, opts, fn actor, workspace ->
      # Deleting the row nilifies connection_id on the runs that used it.
      # Keeping the row of a connection a run still uses and deleting only
      # its token (design section 5.3) is left to the credential-deletion work.
      with {:ok, :deleted} <-
             in_transaction(fn -> delete_and_audit(actor, workspace, connection_id) end) do
        :ok
      end
    end)
  end

  @doc """
  Starts a `draft` run in the scope's destination workspace, reading from
  the connection `attrs` names (`connection_id`) with the run's `scope` and
  `options` maps.

  The caller's org-admin role is read again first (`reload/2`, then
  `authorize/4` with `:start_run`). The run records the caller as its
  creator, which grants nothing. Returns `{:ok, run}`, `{:error, changeset}`
  (a connection that is not the workspace's, or invalid attrs),
  `{:error, :workspace_archived}`, or a refusal (`t:run_error/0`). Options:
  `:surface` for the plan gate's telemetry (default `:context`).
  """
  @spec create_run(Scope.t() | nil, map(), keyword()) ::
          {:ok, Run.t()} | {:error, Changeset.t() | run_error()}
  def create_run(scope, attrs, opts \\ []) when is_map(attrs) do
    with_rights(reload_destination(scope), :start_run, opts, fn actor, workspace ->
      Queries.insert_run(workspace, actor, attrs)
    end)
  end

  @doc """
  The run `run_id` of the scope's destination workspace. `{:error,
  :not_found}` when there is no such run, or for anyone who cannot import
  into the workspace (`can_import?/2`), so a refused caller cannot tell
  whether a run exists. Writes nothing.
  """
  @spec get_run(Scope.t() | nil, integer()) :: {:ok, Run.t()} | {:error, :not_found}
  def get_run(scope, run_id) when is_integer(run_id) do
    with %Workspace{} = workspace <- destination_workspace(scope),
         true <- can_import?(scope, workspace),
         %Run{} = run <- Queries.get_run(workspace, run_id) do
      {:ok, run}
    else
      _none -> {:error, :not_found}
    end
  end

  @doc """
  Moves `run` from the status it holds to `to`, with a compare-and-set update
  (`Kanban.Imports.Queries.transition_run/2`): of two callers holding the
  same run, exactly one wins and the other gets `{:error, :stale}`.

  A move not in `Kanban.Imports.Run.transitions/0` is refused with
  `{:error, :invalid_transition}` before anything is read. Otherwise the
  caller's role is read again for the run's workspace and checked as the
  move's action (`Kanban.Imports.Run.edge/2`), with the run's id on any
  refusal's audit row. A move that advances a run in an archived workspace
  is refused with `{:error, :workspace_archived}`; failing or cancelling it
  is not. Options: `:surface` (default `:context`).
  """
  @spec transition_run(Scope.t() | nil, Run.t(), Run.status(), keyword()) ::
          {:ok, Run.t()} | {:error, run_error()}
  def transition_run(scope, %Run{} = run, to, opts \\ []) do
    case Run.edge(run.status, to) do
      {:ok, action} ->
        with_rights(reload(scope, run.workspace_id), action, [run_id: run.id] ++ opts, fn _, _ ->
          Queries.transition_run(run, to)
        end)

      :error ->
        {:error, :invalid_transition}
    end
  end

  @doc """
  Saves the projects and epics a `draft` run will fetch (`attrs` with
  `projects` and `epics` keys, validated by `Kanban.Imports.Scope.new/1`).

  The caller's role is read again for the run's workspace and checked as
  `:start_run`, with the run's id on any refusal's audit row. The scope is
  written only while the run is still `draft`. Returns `{:ok, run}`,
  `{:error, changeset}` for an invalid selection, `{:error, :not_draft}`,
  `{:error, :workspace_archived}`, or a refusal (`t:run_error/0`). Options:
  `:surface` (default `:context`).
  """
  @spec save_scope(Scope.t() | nil, Run.t(), map(), keyword()) ::
          {:ok, Run.t()} | {:error, Changeset.t() | run_error() | :not_draft}
  def save_scope(scope, %Run{} = run, attrs, opts \\ []) when is_map(attrs) do
    with_run_rights(scope, run, opts, fn _actor, _workspace ->
      with {:ok, stored} <- Kanban.Imports.Scope.new(attrs) do
        Queries.update_draft_scope(run, stored)
      end
    end)
  end

  @doc """
  The Jira projects the run's connection can read, each with its count of
  open, unrestricted issues (`Kanban.Imports.Sources.JiraCloud.list_projects/1`),
  for the Scope page.

  The role is checked as for `save_scope/4` before any request. Returns
  `{:ok, projects}`, `{:error, :connection_not_found}` when the run has no
  connection or its connection is gone, `{:error, {:source, reason}}` when
  Jira or the client refuses (no usable token gives `{:source,
  :token_missing}`), or a refusal.
  """
  @spec list_scope_projects(Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, [JiraCloud.project()]} | {:error, connection_error() | run_error()}
  def list_scope_projects(scope, %Run{} = run, opts \\ []),
    do: with_run_source(scope, run, opts, &JiraCloud.list_projects/1)

  @doc """
  What the Scope page shows for the chosen projects: their epics with open
  counts, and how many of their issues are restricted (skipped by the MVP).
  Returns `{:ok, %{epics: epics, restricted_count: count}}`, or an error as
  for `list_scope_projects/3` (a key that is not a project key gives
  `{:source, :invalid_key}`, and nothing is sent).
  """
  @spec scope_choices(Scope.t() | nil, Run.t(), [String.t()], keyword()) ::
          {:ok, %{epics: [JiraCloud.epic()], restricted_count: non_neg_integer()}}
          | {:error, connection_error() | run_error()}
  def scope_choices(scope, %Run{} = run, project_keys, opts \\ []) when is_list(project_keys) do
    with_run_source(scope, run, opts, fn connection ->
      with {:ok, epics} <- JiraCloud.list_epics(connection, project_keys),
           {:ok, count} <- JiraCloud.restricted_count(connection, project_keys) do
        {:ok, %{epics: epics, restricted_count: count}}
      end
    end)
  end

  defp delete_and_audit(actor, workspace, connection_id) do
    case Queries.delete_connection(workspace, connection_id) do
      :ok ->
        :ok =
          AuditLog.event(
            :import_connection_deleted,
            connection_audit(actor, workspace, connection_id) ++ [reason: "by_user"]
          )

        {:ok, :deleted}

      {:error, :not_found} ->
        {:error, :connection_not_found}
    end
  end

  # Re-reads the actor and the destination workspace, then checks the role
  # for :manage_connection, before running `fun` with the fresh actor and
  # workspace. The workspace id comes from the caller's scope; the reloaded
  # scope carries none.
  defp with_connection_rights(scope, opts, fun),
    do: with_rights(reload_destination(scope), :manage_connection, opts, fun)

  # Checks the role for `action` on the freshly reloaded actor and workspace,
  # then runs `fun` with them. `:run_id` in `opts` goes on a refusal's audit
  # row.
  defp with_rights(reloaded, action, opts, fun) do
    with {:ok, fresh_scope, workspace} <- reloaded,
         :ok <-
           authorize(fresh_scope, workspace, action,
             surface: surface(opts),
             run_id: Keyword.get(opts, :run_id)
           ) do
      fun.(fresh_scope.user, workspace)
    end
  end

  # Re-reads the actor and the run's workspace, then checks the role for
  # :start_run (the run's draft is still being set up), with the run's id on
  # a refusal's audit row.
  defp with_run_rights(scope, %Run{} = run, opts, fun) do
    with_rights(reload(scope, run.workspace_id), :start_run, [run_id: run.id] ++ opts, fun)
  end

  # Checks the role, loads the run's connection with its token, and calls
  # `fun` with it; the token never leaves this call. Jira and client errors
  # come back as {:source, reason}.
  defp with_run_source(scope, run, opts, fun) do
    with_run_rights(scope, run, opts, fn _actor, workspace ->
      with {:ok, connection} <- run_connection(workspace, run) do
        connection |> fun.() |> source_result()
      end
    end)
  end

  defp run_connection(_workspace, %Run{connection_id: nil}), do: {:error, :connection_not_found}
  defp run_connection(workspace, %Run{connection_id: id}), do: connection_to_test(workspace, id)

  defp reload_destination(scope) do
    case destination_workspace(scope) do
      %Workspace{id: workspace_id} -> reload(scope, workspace_id)
      nil -> {:error, :workspace_unreachable}
    end
  end

  defp surface(opts), do: Keyword.get(opts, :surface, :context)

  defp connection_to_test(%Workspace{} = workspace, attrs) when is_map(attrs) do
    %Connection{workspace_id: workspace.id}
    |> Connection.changeset(attrs)
    |> Changeset.apply_action(:validate)
  end

  defp connection_to_test(%Workspace{} = workspace, connection_id) do
    case Queries.load_credential(workspace, connection_id) do
      {:ok, connection} -> {:ok, connection}
      {:error, :not_found} -> {:error, :connection_not_found}
      {:error, :token_missing} -> {:error, {:source, :token_missing}}
    end
  end

  defp source_result({:ok, result}), do: {:ok, result}
  defp source_result({:error, reason}), do: {:error, {:source, reason}}

  # The audit metadata of a connection event: ids only, so the site, the
  # account email and the token never reach the audit row or its telemetry.
  defp connection_audit(%User{id: user_id}, workspace, connection_id) do
    [
      user_id: user_id,
      organization_id: workspace.organization_id,
      workspace_id: workspace.id,
      connection_id: connection_id
    ]
  end

  # Audit telemetry waits for the commit, so a rolled-back write emits nothing.
  defp in_transaction(fun), do: AfterCommit.after_commit(fn -> Repo.transact(fun) end)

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
