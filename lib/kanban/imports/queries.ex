defmodule Kanban.Imports.Queries do
  @moduledoc """
  The import's connection and run queries and writes, and the task view's
  read of a task's import link
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4, 5.3, 12, 16.1 and 16.3).

  A run's status changes only through `transition_run/2`, and a rewrite's
  only through `transition_rewrite/3`: each a compare-and-set update on the
  status the caller expects, never a read followed by a write.

  This is the only module that loads a connection's `api_token`.
  `list_connections/2` selects named columns, so the token never leaves the
  database there; it reports only whether one is saved, in the virtual
  `token_saved`. `load_credential/2` loads the token, for the moment a request
  to Jira is made, and nothing else should.

  Every query is scoped to a workspace passed in by the caller, who has
  already authorized the action (`Kanban.Imports.authorize/4`). None of these
  functions checks rights, logs, or emits telemetry, so none can leak the
  token or the account email.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.User
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.TaskLink
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  # Every column but api_token.
  @list_fields [
    :id,
    :workspace_id,
    :source,
    :site_url,
    :email,
    :created_by_id,
    :last_used_at,
    :inserted_at,
    :updated_at
  ]

  @doc """
  The workspace's connections, oldest first, without their tokens.

  `api_token` is never selected and stays `nil`; `token_saved` says whether a
  token is stored. Pass `source: :jira_cloud` to list one source only.
  """
  @spec list_connections(Workspace.t(), keyword()) :: [Connection.t()]
  def list_connections(%Workspace{id: workspace_id}, opts \\ []) when is_list(opts) do
    Connection
    |> where([c], c.workspace_id == ^workspace_id)
    |> filter_source(Keyword.get(opts, :source))
    |> order_by([c], asc: c.inserted_at, asc: c.id)
    |> select([c], struct(c, ^@list_fields))
    |> select_merge([c], %{token_saved: not is_nil(c.api_token)})
    |> Repo.all()
  end

  @doc """
  Loads the workspace's connection `connection_id` with its token, for a
  request to Jira.

  Returns `{:ok, connection}`, `{:error, :not_found}` when the workspace has
  no such connection, or `{:error, :token_missing}` when the token has been
  deleted or cannot be decrypted (written under a lost or replaced
  `ENCRYPTION_KEY`): the import then asks for it again.
  """
  @spec load_credential(Workspace.t(), integer()) ::
          {:ok, Connection.t()} | {:error, :not_found | :token_missing}
  def load_credential(%Workspace{id: workspace_id}, connection_id)
      when is_integer(connection_id) do
    Connection
    |> where([c], c.workspace_id == ^workspace_id and c.id == ^connection_id)
    |> Repo.one()
    |> credential_result()
  end

  @doc """
  Inserts a connection for the workspace from the Connect page's `attrs`
  (source, site, email and token), recording `creator` as its creator.
  `workspace_id` and `created_by_id` are set here, never cast.
  """
  @spec insert_connection(Workspace.t(), User.t() | nil, map()) ::
          {:ok, Connection.t()} | {:error, Ecto.Changeset.t()}
  def insert_connection(%Workspace{id: workspace_id}, creator, attrs) when is_map(attrs) do
    %Connection{workspace_id: workspace_id, created_by_id: creator_id(creator)}
    |> Connection.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Deletes the workspace's connection `connection_id`, its token with it.
  Returns `:ok`, or `{:error, :not_found}` when the workspace has no such
  connection (another tab deleted it first).
  """
  @spec delete_connection(Workspace.t(), integer()) :: :ok | {:error, :not_found}
  def delete_connection(%Workspace{id: workspace_id}, connection_id)
      when is_integer(connection_id) do
    Connection
    |> where([c], c.workspace_id == ^workspace_id and c.id == ^connection_id)
    |> Repo.delete_all()
    |> case do
      {0, _rows} -> {:error, :not_found}
      {_count, _rows} -> :ok
    end
  end

  @doc """
  Deletes every connection of the workspace, tokens included, and returns how
  many it deleted. Archiving a workspace calls it in the archive's own
  transaction (`Kanban.Organizations.OrgWorkspaces.archive_workspace/2`).
  """
  @spec delete_workspace_connections(integer()) :: non_neg_integer()
  def delete_workspace_connections(workspace_id) when is_integer(workspace_id) do
    {count, _rows} =
      Connection
      |> where([c], c.workspace_id == ^workspace_id)
      |> Repo.delete_all()

    count
  end

  @doc """
  Inserts a `draft` run into the workspace from `attrs` (the chosen
  connection, scope and options), recording `creator` as its creator.

  In one transaction it first takes a share lock on the workspace row,
  provided it is not archived, so an archive that is committing in parallel
  either finishes first (and the run is refused) or waits for the insert.
  The connection must belong to the workspace.

  Returns `{:ok, run}`, `{:error, changeset}`, or
  `{:error, :workspace_archived}`.
  """
  @spec insert_run(Workspace.t(), User.t() | nil, map()) ::
          {:ok, Run.t()} | {:error, Ecto.Changeset.t() | :workspace_archived}
  def insert_run(%Workspace{id: workspace_id}, creator, attrs) when is_map(attrs) do
    Repo.transact(fn ->
      with :ok <- lock_live_workspace(workspace_id) do
        %Run{workspace_id: workspace_id, created_by_id: creator_id(creator)}
        |> Run.create_changeset(attrs)
        |> validate_workspace_connection(workspace_id)
        |> Repo.insert()
      end
    end)
  end

  @doc "The workspace's run `run_id`, or nil."
  @spec get_run(Workspace.t(), integer()) :: Run.t() | nil
  def get_run(%Workspace{id: workspace_id}, run_id) when is_integer(run_id) do
    Run
    |> where([r], r.workspace_id == ^workspace_id and r.id == ^run_id)
    |> Repo.one()
  end

  @doc """
  Changes the `options` of a `fetched` run with `fun`, which gets the stored
  options and returns `{:ok, options}` or `{:error, reason}`. Locks and
  returns as `update_fetched_run/2` does.
  """
  @spec update_fetched_options(Run.t(), (map() -> {:ok, map()} | {:error, term()})) ::
          {:ok, Run.t()} | {:error, term()}
  def update_fetched_options(%Run{} = run, fun) when is_function(fun, 1) do
    update_fetched_run(run, fn locked ->
      with {:ok, options} <- fun.(locked.options || %{}), do: {:ok, [options: options]}
    end)
  end

  @doc """
  Changes a `fetched` run with `fun`, which gets the run as it is now and
  returns `{:ok, changes}`, a keyword list of fields (`[]` to change
  nothing), or `{:error, reason}`.

  In one transaction it takes the share lock on the workspace row (refusing
  an archived workspace), then locks the run row, so two changes to the same
  run happen one after the other and neither is lost. Returns `{:ok, run}`,
  `{:error, :stale}` when the run is gone, `{:error, :not_fetched}` when it is
  no longer `fetched`, `{:error, :workspace_archived}`, or `fun`'s error.
  """
  @spec update_fetched_run(Run.t(), (Run.t() -> {:ok, keyword()} | {:error, term()})) ::
          {:ok, Run.t()} | {:error, term()}
  def update_fetched_run(%Run{id: id, workspace_id: workspace_id}, fun)
      when is_function(fun, 1) do
    update_locked_run(workspace_id, fun, fn ->
      case lock_run(workspace_id, id) do
        %Run{status: :fetched} = run -> {:ok, run}
        %Run{} -> {:error, :not_fetched}
        nil -> {:error, :stale}
      end
    end)
  end

  @doc """
  Changes a `draft` run with `fun`, as `update_fetched_run/2` changes a
  `fetched` one. `{:error, :not_draft}` when the run has left `draft` or is
  gone, as from `update_draft_scope/2`.
  """
  @spec update_draft_run(Run.t(), (Run.t() -> {:ok, keyword()} | {:error, term()})) ::
          {:ok, Run.t()} | {:error, term()}
  def update_draft_run(%Run{id: id, workspace_id: workspace_id}, fun)
      when is_function(fun, 1) do
    update_locked_run(workspace_id, fun, fn ->
      case lock_run(workspace_id, id) do
        %Run{status: :draft} = run -> {:ok, run}
        _moved_or_gone -> {:error, :not_draft}
      end
    end)
  end

  defp update_locked_run(workspace_id, fun, lock) do
    Repo.transact(fn ->
      with :ok <- lock_live_workspace(workspace_id),
           {:ok, run} <- lock.(),
           {:ok, changes} <- fun.(run) do
        run |> Ecto.Changeset.change(changes) |> Repo.update()
      end
    end)
  end

  @doc """
  Stores `scope` (a map `Kanban.Imports.Scope.new/1` validated) on `run`
  with one compare-and-set update: the row changes only while it is still
  `draft` and in the workspace `run` names, so a run that has moved on keeps
  the scope it was fetched with.

  In one transaction it first takes a share lock on the workspace row,
  provided it is not archived, as `insert_run/3` does. Returns `{:ok, run}`,
  `{:error, :not_draft}` when the run has left `draft` (or is gone), or
  `{:error, :workspace_archived}`.
  """
  @spec update_draft_scope(Run.t(), map()) ::
          {:ok, Run.t()} | {:error, :not_draft | :workspace_archived}
  def update_draft_scope(%Run{id: id, workspace_id: workspace_id}, scope) when is_map(scope) do
    Repo.transact(fn ->
      with :ok <- lock_live_workspace(workspace_id) do
        from(r in Run,
          where: r.id == ^id and r.workspace_id == ^workspace_id and r.status == :draft,
          select: r
        )
        |> Repo.update_all(set: [scope: scope, updated_at: DateTime.utc_now(:second)])
        |> case do
          {1, [run]} -> {:ok, run}
          {0, _rows} -> {:error, :not_draft}
        end
      end
    end)
  end

  @doc """
  Moves `run` to `to` with one compare-and-set update: the row changes only
  if it is still in `run.status` and still in the workspace `run` names, so
  of two callers holding the same run, exactly one wins.

  A move that advances a run first takes a share lock on the workspace row,
  provided it is not archived, in the same transaction. A move that settles a
  run (`Kanban.Imports.Run.settling?/1`) skips that check, so a run in an
  archived workspace can still fail or be cancelled. Entering `fetching`
  stamps `last_fetched_at`, and entering `imported` stamps `imported_at`.
  `changes` may set `:error`, the fixed code a failed run ends with,
  `:progress`, the run's progress map, and `:options` in the same update; any
  other key is ignored.

  Returns `{:ok, run}`, `{:error, :invalid_transition}` for a move not in
  `Kanban.Imports.Run.transitions/0`, `{:error, :workspace_archived}`, or
  `{:error, :stale}` when the run has already moved (or is gone).
  """
  @spec transition_run(Run.t(), Run.status(), keyword()) ::
          {:ok, Run.t()} | {:error, :invalid_transition | :workspace_archived | :stale}
  def transition_run(%Run{status: from} = run, to, changes \\ []) when is_list(changes) do
    if Run.allowed?(from, to),
      do:
        Repo.transact(fn ->
          compare_and_set(run, to, Keyword.take(changes, [:error, :progress, :options]))
        end),
      else: {:error, :invalid_transition}
  end

  @doc """
  Moves `rewrite` by one compare-and-set update on its status, run and draft
  (`draft_sha256`): of two callers holding the same rewrite exactly one wins,
  and a redraft makes a sign-off of the draft before it stale. The other
  columns written are `Kanban.Imports.Rewrite.transition_changes/4`'s (Leave
  in Jira clears the bundle, draft and coverage in this same update).

  Returns `{:ok, rewrite}`, or `{:error, reason}`: `:invalid_transition`
  (not in `Rewrite.transitions/0`), `:reason_required`, `:invalid_changes`,
  or `:stale` when the rewrite has already moved (or is gone).
  """
  @spec transition_rewrite(Rewrite.t(), Rewrite.status(), keyword()) ::
          {:ok, Rewrite.t()}
          | {:error, :invalid_transition | :reason_required | :invalid_changes | :stale}
  def transition_rewrite(%Rewrite{status: from} = rewrite, to, changes \\ [])
      when is_list(changes) do
    %Rewrite{id: id, run_id: run_id, draft_sha256: draft_sha256} = rewrite
    now = DateTime.utc_now(:second)

    with {:ok, set} <- Rewrite.transition_changes(from, to, changes, now) do
      from(r in Rewrite,
        where:
          r.id == ^id and r.run_id == ^run_id and r.status == ^from and
            fragment("? IS NOT DISTINCT FROM ?", r.draft_sha256, type(^draft_sha256, :string)),
        select: r
      )
      |> Repo.update_all(set: [status: to, updated_at: now] ++ set)
      |> case do
        {1, [moved]} -> {:ok, moved}
        {0, _rows} -> {:error, :stale}
      end
    end
  end

  @doc """
  The run `run_id`, in whatever workspace, or nil. For the fetch job only,
  which holds a run id and no user; everything else reads a run through its
  workspace (`get_run/2`).
  """
  @spec get_run_by_id(integer()) :: Run.t() | nil
  def get_run_by_id(run_id) when is_integer(run_id), do: Repo.get(Run, run_id)

  @doc """
  Replaces `run`'s progress map, whatever its status. For the import job,
  which records each board's result under the run's lock
  (`lock_run/2`). Returns `{:ok, run}`, or `{:error, :stale}` when the run is
  gone.
  """
  @spec put_progress(Run.t(), map()) :: {:ok, Run.t()} | {:error, :stale}
  def put_progress(%Run{id: id}, progress) when is_map(progress) do
    from(r in Run, where: r.id == ^id, select: r)
    |> Repo.update_all(set: [progress: progress, updated_at: DateTime.utc_now(:second)])
    |> case do
      {1, [run]} -> {:ok, run}
      {0, _rows} -> {:error, :stale}
    end
  end

  @doc """
  The id of the board the run `run_id` wrote for `container_key`, or nil
  when it wrote none (`Kanban.Imports.RunBoard`).
  """
  @spec run_board_id(integer(), String.t()) :: integer() | nil
  def run_board_id(run_id, container_key) when is_integer(run_id) and is_binary(container_key) do
    from(b in RunBoard,
      where: b.run_id == ^run_id and b.container_key == ^container_key,
      select: b.board_id
    )
    |> Repo.one()
  end

  @doc """
  The import link of the task `task_id` on the board `board_id`, or nil when
  the task was not imported or its link belongs to another board. For the
  task view, whose caller has already decided the task may be seen
  (`Kanban.Imports.TaskLink.Display.task_link_for/2`).
  """
  @spec get_task_link(integer(), integer()) :: TaskLink.t() | nil
  def get_task_link(task_id, board_id) when is_integer(task_id) and is_integer(board_id) do
    from(l in TaskLink, where: l.task_id == ^task_id and l.board_id == ^board_id)
    |> Repo.one()
  end

  @doc """
  Every run that is `importing`, in whatever workspace. For the daily
  cleanup, which looks for boards whose job is gone
  (`Kanban.Imports.Importing.give_up_stranded/0`).
  """
  @spec importing_runs() :: [Run.t()]
  def importing_runs, do: from(r in Run, where: r.status == :importing) |> Repo.all()

  @doc """
  The container keys of the run `run_id` that still have a job of `worker`
  waiting, retrying or running (an Oban job in `available`, `scheduled`,
  `retryable` or `executing`), as a `MapSet`.
  """
  @spec live_job_keys(integer(), module()) :: MapSet.t(String.t())
  def live_job_keys(run_id, worker) when is_integer(run_id) and is_atom(worker) do
    from(j in Oban.Job,
      where:
        j.worker == ^Oban.Worker.to_string(worker) and
          j.state in ["available", "scheduled", "retryable", "executing"] and
          fragment("?->>'run_id'", j.args) == ^Integer.to_string(run_id),
      select: fragment("?->>'container_key'", j.args)
    )
    |> Repo.all()
    |> MapSet.new()
  end

  @doc """
  The workspace's run `run_id`, locked `FOR UPDATE` until the caller's
  transaction ends, or nil. Cancel reads the run's current status under it,
  so a fetch that finished a moment ago is cancelled from where it is now.
  """
  @spec lock_run(integer(), integer()) :: Run.t() | nil
  def lock_run(workspace_id, run_id) when is_integer(workspace_id) and is_integer(run_id) do
    from(r in Run,
      where: r.id == ^run_id and r.workspace_id == ^workspace_id,
      lock: "FOR UPDATE"
    )
    |> Repo.one()
  end

  @doc """
  Records that the connection `connection_id` was just used for a request to
  Jira. The credential's 30 idle days (section 5.3) count from it.
  """
  @spec touch_connection(integer(), DateTime.t()) :: :ok
  def touch_connection(connection_id, %DateTime{} = now) when is_integer(connection_id) do
    Connection
    |> where([c], c.id == ^connection_id)
    |> Repo.update_all(set: [last_used_at: now])

    :ok
  end

  @doc """
  Deletes the stored credential of every connection with a token that has not
  been used since `cutoff` (or, never used, was saved before it), keeping the
  connection itself (section 5.3: expiry deletes only the credential).

  The token is never loaded. Returns the expired connections as
  `%{id, workspace_id, organization_id}`, for their audit rows.
  """
  @spec expire_idle_credentials(DateTime.t()) :: [
          %{id: integer(), workspace_id: integer(), organization_id: integer() | nil}
        ]
  def expire_idle_credentials(%DateTime{} = cutoff) do
    {_count, expired} =
      from(c in Connection,
        where: not is_nil(c.api_token),
        where: coalesce(c.last_used_at, c.inserted_at) <= ^cutoff,
        select: %{id: c.id, workspace_id: c.workspace_id}
      )
      |> Repo.update_all(set: [api_token: nil, updated_at: DateTime.utc_now(:second)])

    add_organization_ids(expired)
  end

  defp add_organization_ids([]), do: []

  defp add_organization_ids(expired) do
    ids = expired |> Enum.map(& &1.workspace_id) |> Enum.uniq()

    organizations =
      from(w in Workspace, where: w.id in ^ids, select: {w.id, w.organization_id})
      |> Repo.all()
      |> Map.new()

    expired
    |> Enum.map(&Map.put(&1, :organization_id, Map.get(organizations, &1.workspace_id)))
    |> Enum.sort_by(& &1.id)
  end

  defp compare_and_set(%Run{id: id, workspace_id: workspace_id, status: from}, to, changes) do
    with :ok <- check_workspace_for(workspace_id, to) do
      now = DateTime.utc_now(:second)

      from(r in Run,
        where: r.id == ^id and r.workspace_id == ^workspace_id and r.status == ^from,
        select: r
      )
      |> Repo.update_all(set: [status: to, updated_at: now] ++ stamp(to, now) ++ changes)
      |> case do
        {1, [moved]} -> {:ok, moved}
        {0, _rows} -> {:error, :stale}
      end
    end
  end

  defp check_workspace_for(workspace_id, to) do
    if Run.settling?(to), do: :ok, else: lock_live_workspace(workspace_id)
  end

  defp stamp(:fetching, now), do: [last_fetched_at: now]
  defp stamp(:imported, now), do: [imported_at: now]
  defp stamp(_to, _now), do: []

  @doc """
  Keeps the workspace from being archived until the caller's transaction
  ends: `:ok`, or `{:error, :workspace_archived}` when it is already.
  """
  # FOR SHARE conflicts with the FOR UPDATE that archiving takes on the
  # workspace row, so the two run one after the other.
  @spec lock_live_workspace(integer()) :: :ok | {:error, :workspace_archived}
  def lock_live_workspace(workspace_id) when is_integer(workspace_id) do
    from(w in Workspace,
      where: w.id == ^workspace_id and is_nil(w.archived_at),
      lock: "FOR SHARE",
      select: w.id
    )
    |> Repo.one()
    |> case do
      nil -> {:error, :workspace_archived}
      _id -> :ok
    end
  end

  defp validate_workspace_connection(changeset, workspace_id) do
    Ecto.Changeset.validate_change(changeset, :connection_id, fn :connection_id, id ->
      if workspace_connection?(workspace_id, id),
        do: [],
        else: [connection_id: {"does not exist", [validation: :foreign]}]
    end)
  end

  defp workspace_connection?(workspace_id, connection_id) do
    Connection
    |> where([c], c.workspace_id == ^workspace_id and c.id == ^connection_id)
    |> Repo.exists?()
  end

  defp creator_id(%User{id: id}), do: id
  defp creator_id(nil), do: nil

  defp filter_source(query, nil), do: query
  defp filter_source(query, source), do: where(query, [c], c.source == ^source)

  defp credential_result(nil), do: {:error, :not_found}
  defp credential_result(%Connection{api_token: nil}), do: {:error, :token_missing}
  defp credential_result(%Connection{api_token: :unreadable}), do: {:error, :token_missing}

  defp credential_result(%Connection{} = connection),
    do: {:ok, %{connection | token_saved: true}}
end
