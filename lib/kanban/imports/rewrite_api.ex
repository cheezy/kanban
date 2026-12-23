defmodule Kanban.Imports.RewriteApi do
  @moduledoc """
  The checks and lookup behind the rewrite API that an agent running a
  Jira import rewrite calls with its Bearer token
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 16.6):
  `GET /api/import_rewrites/:id` and `GET /api/import_rewrites/:id/bundle`
  (`KanbanWeb.API.ImportRewriteController`).

  The routes take no board selector: the destination is found from the
  rewrite. `fetch/4` checks, in this fixed order, so that no refusal ever
  confirms that a rewrite the token may not use exists (the review's M14):

    1. The `:jira_import` feature flag, through `Kanban.FeatureFlags` with the
       scope of the token's creator. Off is `:not_found`.
    2. The `:import_rewrite` rate limit (`Kanban.RateLimit`), keyed on the API
       token id only, before any lookup. It counts every request that passes
       the flag, a refused one included, and its verdict depends only on the
       token's own request count.
    3. The rewrite, with its run, workspace, board and goal. None is
       `:not_found`.
    4. The token's reach. A workspace token must be for the run's workspace;
       a board token must be for the rewrite's board. Either way the board
       must still be in the run's workspace, and that workspace must not be
       archived, as for every other workspace-token route. Otherwise
       `:not_found`.
    5. The token's creator must still be an enabled org-admin of the
       destination workspace's Organization, read from the database on every
       request (`Kanban.Workspaces.Policy.can_manage_workspace?/2`). Otherwise
       `:not_found`. Unlike `Kanban.Imports.Policy.authorize/4`, a refusal
       writes no `import_action_refused` row, which would record that the
       rewrite exists.
    6. The plan gate, `Kanban.Plans.check_workspace/3` with `:imports`:
       `{:plan_required, :imports}`. Step 5 passes only for an Organization
       workspace, which the plan gate never refuses, so this is defence in
       depth: a 403 is never reached before the reach and role checks.
    7. The status: `signed_off` and `left_in_jira` are `:rewrite_closed` for
       every purpose; for `:bundle` and `:draft`, `preparing` (or a missing
       bundle) is `:not_ready`.
    8. For `:draft` only, the run: any status but `imported` (an import in
       progress, an undone run) is `:run_not_imported`.

  `POST /api/import_rewrites/:id/draft` (W3087) runs these checks with
  `:draft`, then `Kanban.Imports.RewriteDrafts.submit/3`.

  `GET /api/import_rewrites/:id/files/:file_id` (W3193) runs them with
  `:bundle`, then `get_file/2`: a file of this rewrite that its frozen bundle
  lists. The bundle leaves out a file a restricted comment points at and the
  files of a held-out issue, so a stored file it does not list is
  `:file_not_found`, exactly like another rewrite's file or none.

  `record_bundle_fetched/1`, `record_file_downloaded/2` and
  `record_draft_submitted/2` write the `import_bundle_fetched`,
  `import_rewrite_file_downloaded` and `import_draft_submitted` audit rows
  with the token's row id, never the token.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.ApiTokens.ApiToken
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Imports.RewriteFile
  alias Kanban.Imports.Run
  alias Kanban.Plans
  alias Kanban.RateLimit
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  @typedoc """
  What the request is for: the status (`show`), the bundle bytes or one of
  the files the bundle lists, or a draft submission.
  """
  @type purpose :: :status | :bundle | :draft

  @type refusal ::
          :not_found
          | {:rate_limited, non_neg_integer()}
          | {:plan_required, :imports}
          | :not_ready
          | :rewrite_closed
          | :run_not_imported

  @typedoc "A rewrite the token may use, with what the response and audit need."
  @type access :: %{
          rewrite: Rewrite.t(),
          run: Run.t(),
          workspace: Workspace.t(),
          board: Board.t(),
          user: User.t(),
          token_id: pos_integer()
        }

  @doc """
  Runs the checks in the moduledoc for the rewrite `rewrite_id` (`nil` for an
  id that did not parse) and `purpose`. Options: `:surface`, the plan gate's
  telemetry surface (default `:rest`). Returns `{:ok, access}` or
  `{:error, refusal}`.
  """
  @spec fetch(ApiToken.t(), pos_integer() | nil, purpose(), keyword()) ::
          {:ok, access()} | {:error, refusal()}
  def fetch(%ApiToken{} = api_token, rewrite_id, purpose, opts \\ [])
      when purpose in [:status, :bundle, :draft] do
    with {:ok, access} <- authorize(api_token, rewrite_id, opts),
         :ok <- check_status(access.rewrite, purpose),
         :ok <- check_run(access.run, purpose) do
      {:ok, access}
    end
  end

  @doc """
  Steps 1 to 6 of the moduledoc, without the status check, for every rewrite
  endpoint to share.
  """
  @spec authorize(ApiToken.t(), pos_integer() | nil, keyword()) ::
          {:ok, access()}
          | {:error, :not_found | {:rate_limited, non_neg_integer()} | {:plan_required, :imports}}
  def authorize(%ApiToken{user: %User{} = user} = api_token, rewrite_id, opts \\ []) do
    with :ok <- check_flag(user),
         :ok <- rate_limit(api_token),
         {:ok, rewrite} <- get_rewrite(rewrite_id),
         :ok <- check_rights(api_token, rewrite, Keyword.get(opts, :surface, :rest)) do
      {:ok, access(api_token, rewrite)}
    end
  end

  @doc """
  The source file `file_id` (`nil` for an id that did not parse) of the
  rewrite in `access`, which `fetch/4` returned for `:bundle`. Only a file the
  rewrite holds and its bundle lists is found: an unknown id, another
  rewrite's file and a file the bundle leaves out are all
  `{:error, :file_not_found}`.
  """
  @spec get_file(access(), pos_integer() | nil) ::
          {:ok, RewriteFile.t()} | {:error, :file_not_found}
  def get_file(%{rewrite: %Rewrite{id: rewrite_id, bundle_json: bundle}}, file_id)
      when is_integer(file_id) and is_binary(bundle) do
    # The row first, so an id that is not this rewrite's never costs a decode.
    with %RewriteFile{} = file <- Repo.get_by(RewriteFile, id: file_id, rewrite_id: rewrite_id),
         true <- Bundle.lists_file?(bundle, file_id) do
      {:ok, file}
    else
      _missing_or_unlisted -> {:error, :file_not_found}
    end
  end

  def get_file(_access, _file_id), do: {:error, :file_not_found}

  @doc """
  Writes the `import_rewrite_file_downloaded` audit row for a source file
  that is being served. Records ids, never the file's name or contents.
  """
  @spec record_file_downloaded(access(), RewriteFile.t()) :: :ok
  def record_file_downloaded(
        %{rewrite: rewrite, run: run, workspace: workspace} = access,
        %RewriteFile{id: file_id}
      ) do
    AuditLog.event(:import_rewrite_file_downloaded,
      user_id: access.user.id,
      organization_id: workspace.organization_id,
      workspace_id: workspace.id,
      run_id: run.id,
      rewrite_id: rewrite.id,
      file_id: file_id,
      token_id: access.token_id
    )
  end

  @doc """
  Writes the `import_bundle_fetched` audit row for a bundle that is being
  served.
  """
  @spec record_bundle_fetched(access()) :: :ok
  def record_bundle_fetched(%{rewrite: rewrite, run: run, workspace: workspace} = access) do
    AuditLog.event(:import_bundle_fetched,
      user_id: access.user.id,
      organization_id: workspace.organization_id,
      workspace_id: workspace.id,
      run_id: run.id,
      rewrite_id: rewrite.id,
      token_id: access.token_id
    )
  end

  @doc """
  Writes the `import_draft_submitted` audit row for an accepted draft of
  `task_count` tasks. Records ids and the count, never the draft.
  """
  @spec record_draft_submitted(access(), non_neg_integer()) :: :ok
  def record_draft_submitted(
        %{rewrite: rewrite, run: run, workspace: workspace} = access,
        task_count
      )
      when is_integer(task_count) and task_count >= 0 do
    AuditLog.event(:import_draft_submitted,
      user_id: access.user.id,
      organization_id: workspace.organization_id,
      workspace_id: workspace.id,
      run_id: run.id,
      rewrite_id: rewrite.id,
      token_id: access.token_id,
      task_count: task_count
    )
  end

  defp check_flag(user) do
    if user |> Scope.for_user() |> FeatureFlags.enabled?(:jira_import),
      do: :ok,
      else: {:error, :not_found}
  end

  defp rate_limit(%ApiToken{id: id}),
    do: RateLimit.check(:import_rewrite, identity: "token:#{id}")

  # Reach, then the creator's role, then the plan: a 403 only ever answers a
  # token that may use the rewrite.
  defp check_rights(%ApiToken{user: user} = api_token, %Rewrite{run: run} = rewrite, surface) do
    with :ok <- check_reach(api_token, rewrite),
         :ok <- check_not_archived(run.workspace),
         :ok <- check_org_admin(user, run.workspace) do
      Plans.check_workspace(run.workspace, :imports, surface: surface)
    end
  end

  defp access(%ApiToken{} = api_token, %Rewrite{run: run} = rewrite) do
    %{
      rewrite: rewrite,
      run: run,
      workspace: run.workspace,
      board: rewrite.board,
      user: api_token.user,
      token_id: api_token.id
    }
  end

  defp get_rewrite(rewrite_id) when is_integer(rewrite_id) do
    from(r in Rewrite,
      join: run in assoc(r, :run),
      join: w in assoc(run, :workspace),
      join: b in assoc(r, :board),
      left_join: g in assoc(r, :goal),
      where: r.id == ^rewrite_id,
      preload: [run: {run, workspace: w}, board: b, goal: g]
    )
    |> Repo.one()
    |> case do
      %Rewrite{} = rewrite -> {:ok, rewrite}
      nil -> {:error, :not_found}
    end
  end

  defp get_rewrite(_rewrite_id), do: {:error, :not_found}

  # A workspace token for the run's workspace, or a board token for the
  # rewrite's board; the board must still be in the run's workspace.
  defp check_reach(%ApiToken{workspace_id: workspace_id}, %Rewrite{
         run: %Run{workspace_id: workspace_id},
         board: %Board{workspace_id: workspace_id}
       })
       when is_integer(workspace_id),
       do: :ok

  defp check_reach(%ApiToken{workspace_id: nil, board_id: board_id}, %Rewrite{
         board_id: board_id,
         run: %Run{workspace_id: workspace_id},
         board: %Board{workspace_id: workspace_id}
       })
       when is_integer(board_id),
       do: :ok

  defp check_reach(_api_token, _rewrite), do: {:error, :not_found}

  defp check_not_archived(%Workspace{archived_at: nil}), do: :ok
  defp check_not_archived(%Workspace{}), do: {:error, :not_found}

  defp check_org_admin(user, workspace) do
    if Kanban.Workspaces.Policy.can_manage_workspace?(user, workspace),
      do: :ok,
      else: {:error, :not_found}
  end

  # A preparing rewrite has no bundle yet; a missing bundle on any other
  # non-final status is refused the same way rather than served empty, or
  # drafted against.
  defp check_status(%Rewrite{status: status, bundle_json: bundle}, purpose) do
    cond do
      Rewrite.final?(status) -> {:error, :rewrite_closed}
      purpose == :status -> :ok
      status == :preparing or is_nil(bundle) -> {:error, :not_ready}
      true -> :ok
    end
  end

  # Only a draft needs the run to be imported: the import wrote the boards the
  # rewrite is drafted for, and a run being undone is losing them.
  defp check_run(%Run{status: :imported}, :draft), do: :ok
  defp check_run(%Run{}, :draft), do: {:error, :run_not_imported}
  defp check_run(%Run{}, _purpose), do: :ok
end
