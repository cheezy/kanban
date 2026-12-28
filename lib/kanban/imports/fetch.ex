defmodule Kanban.Imports.Fetch do
  @moduledoc """
  Starting, cancelling and running a run's fetch
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4, 16.3 and 18).

  `start_fetch/3` and `cancel_run/3` are what the pages call, through the
  `Kanban.Imports` delegates of the same names (`subscribe/1` through
  `Kanban.Imports.subscribe_run/2`, which loads the run for the caller's
  scope first). Each re-reads the person's account and role first
  (`Kanban.Imports.reload/2` and `authorize/4`), outside any transaction, so
  a refusal's audit row is kept.

    * `start_fetch/3` moves a `draft` run to `fetching` with a compare-and-set
      update, fixes the date its done work goes back to
      (`Kanban.Imports.Scope.freeze/2`), checks its stored scope still makes
      a query, enqueues `Kanban.Imports.Workers.FetchWorker` with the run's id
      only, and writes the `import_run_started` audit event, all in one
      transaction: a job is never enqueued for a run that did not move, and a
      run never moves without its job.
    * `cancel_run/3` locks the run, moves it from the status it holds now to
      `cancelled` and deletes its staging and its archive
      (`Kanban.Imports.Archive`) in one transaction, then cancels its
      waiting or running job. A page the job is writing at that moment finds
      the run no longer fetching and stages nothing
      (`Kanban.Imports.Staging.upsert_page/3`).

  The rest is for the job, which holds a run id and no user. Before the
  first page and before every page after it, `check/1` re-reads the run, then
  re-checks the run's creator as an org-admin allowed to fetch into the
  workspace, as `Kanban.Imports.Policy` says a job must, and loads the
  connection's credential. When that check refuses, or the connection or its
  token is gone, the run cannot go on, and `fail/2` settles it: `failed`
  with a fixed `error` code and its staging purged. That settle is a system
  move, made without the creator's rights, because a run whose creator lost
  the role would otherwise stay `fetching` for good; settling never advances
  a run (`Kanban.Imports.Run.settling?/1`).

  Every change to a run here is broadcast on `topic/1` as
  `{:import_run_updated, %{id, status, progress, error}}`: ids, counts and a
  fixed code, never a site, an account, a key or Jira text. Once Import is
  pressed, `progress` also lists each destination board
  (`Kanban.Imports.Importing`): the Jira project key the run's scope
  already holds, its status, the board's id and a fixed code.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.Imports
  alias Kanban.Imports.Archive
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Workspaces.Workspace

  require Logger

  @error_codes ~w(
    staging_limit unauthorized forbidden token_missing connection_missing not_allowed
    rate_limited jira_unavailable jira_refused not_found unsafe_site invalid_response
    invalid_query invalid_scope workspace_archived archive_failed
  )
  @archive_retry_seconds 60

  @typedoc """
  The fixed code a failed run's `error` holds. Each names a cause the run
  page can explain; none carries text from Jira.
  """
  @type error_code :: String.t()

  @doc "The codes a failed run's `error` can hold."
  @spec error_codes() :: [error_code()]
  def error_codes, do: @error_codes

  @doc "The PubSub topic a run's changes are broadcast on."
  @spec topic(integer()) :: String.t()
  def topic(run_id) when is_integer(run_id), do: "import_run:#{run_id}"

  @doc """
  Subscribes the calling process to the run's changes. Pages reach it only
  through `Kanban.Imports.subscribe_run/2`, which loads the run with
  `Kanban.Imports.get_run/2` for the caller's scope first: that is what
  decides who may see it.
  """
  @spec subscribe(integer()) :: :ok | {:error, term()}
  def subscribe(run_id) when is_integer(run_id),
    do: Phoenix.PubSub.subscribe(Kanban.PubSub, topic(run_id))

  @doc "Broadcasts `run`'s status, progress and error code on its topic."
  @spec broadcast(Run.t()) :: :ok
  def broadcast(%Run{} = run) do
    message =
      {:import_run_updated,
       %{id: run.id, status: run.status, progress: run.progress, error: run.error}}

    Phoenix.PubSub.broadcast(Kanban.PubSub, topic(run.id), message)
  end

  @doc """
  Broadcasts the run with id `run_id` as it is now, for a job that changed
  what its report counts. Does nothing when the run is gone.
  """
  @spec broadcast_by_id(integer()) :: :ok
  def broadcast_by_id(run_id) when is_integer(run_id) do
    case Queries.get_run_by_id(run_id) do
      %Run{} = run -> broadcast(run)
      nil -> :ok
    end
  end

  @doc """
  Starts the fetch of a `draft` run: see the moduledoc.

  Returns `{:ok, run}` with the run now `fetching`, `{:error,
  :invalid_scope}` when its saved scope chooses no project, or a run error
  (`t:Kanban.Imports.run_error/0`): `:invalid_transition` for a run past its
  draft, `:stale` when another request started it first, or
  `:workspace_archived`. Options: `:surface` (default `:context`), and
  `:expected_scope`, the scope the caller saved and counted: when the run holds
  another by then, saved by another request, nothing starts and the answer is
  `{:error, :scope_changed}`.
  """
  @spec start_fetch(Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, Run.t()} | {:error, Imports.run_error() | :invalid_scope | :scope_changed}
  def start_fetch(scope, %Run{} = run, opts \\ []) do
    with {:ok, actor, workspace} <- rights(scope, run, :fetch, opts),
         {:ok, moved} <- in_transaction(fn -> begin_fetch(actor, workspace, run, opts) end) do
      broadcast(moved)
      {:ok, moved}
    end
  end

  defp begin_fetch(actor, workspace, run, opts) do
    with {:ok, moved} <- move_to_fetching(run, opts),
         {:ok, _jql} <- Imports.Scope.to_jql(moved.scope),
         {:ok, _job} <- %{run_id: moved.id} |> FetchWorker.new() |> Oban.insert() do
      :ok =
        AuditLog.event(:import_run_started,
          user_id: actor.id,
          organization_id: workspace.organization_id,
          workspace_id: workspace.id,
          run_id: moved.id
        )

      {:ok, moved}
    end
  end

  defp move_to_fetching(run, opts) do
    with {:ok, moved} <- Queries.transition_run(run, :fetching),
         :ok <- expected_scope(moved, opts[:expected_scope]),
         do: freeze_scope(moved)
  end

  defp expected_scope(_moved, nil), do: :ok
  defp expected_scope(%Run{scope: scope}, scope), do: :ok
  defp expected_scope(_moved, _another), do: {:error, :scope_changed}

  # The scope the move returned, not the caller's copy: another request may
  # have saved a new one since. The move holds the row's lock until commit.
  defp freeze_scope(%Run{} = moved) do
    moved
    |> Ecto.Changeset.change(scope: Imports.Scope.freeze(moved.scope))
    |> Repo.update()
  end

  @doc """
  Cancels a `draft`, `fetching` or `fetched` run and deletes what it fetched:
  see the moduledoc.

  The role is checked as the action of the move from the status the caller
  holds (`Kanban.Imports.Run.edge/2`); the move itself starts from the
  status the run has when locked, so a Cancel from a page that still showed
  `fetching` also cancels a run the job has just moved to `fetched`. A run
  whose import has been started meanwhile is left alone: cancelling it would
  delete its archive and leave the boards already written without an Undo.

  Returns `{:ok, run}`, `{:error, :invalid_transition}` for a run that can
  no longer be cancelled, `{:error, :stale}` when the run is gone, or a
  refusal. Options: `:surface` (default `:context`).
  """
  @spec cancel_run(Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, Run.t()} | {:error, Imports.run_error()}
  def cancel_run(scope, %Run{} = run, opts \\ []) do
    with {:ok, action} <- cancel_action(run),
         {:ok, _actor, _workspace} <- rights(scope, run, action, opts),
         {:ok, cancelled} <- in_transaction(fn -> cancel_locked(run) end) do
      after_cancel(cancelled)
    end
  end

  defp after_cancel(cancelled) do
    cancel_jobs(cancelled)
    broadcast(cancelled)
    {:ok, cancelled}
  end

  defp cancel_action(run) do
    case Run.edge(run.status, :cancelled) do
      {:ok, action} -> {:ok, action}
      :error -> {:error, :invalid_transition}
    end
  end

  defp cancel_locked(run) do
    case Queries.lock_run(run.workspace_id, run.id) do
      nil ->
        {:error, :stale}

      # Its boards may be written already, and only Undo removes those.
      %Run{status: :importing} ->
        {:error, :invalid_transition}

      %Run{} = current ->
        with {:ok, cancelled} <- Queries.transition_run(current, :cancelled),
             {:ok, _count} <- Staging.purge(cancelled),
             {:ok, _archives} <- Archive.delete(cancelled) do
          {:ok, cancelled}
        end
    end
  end

  # A job waiting to run, or retrying, would only find the run cancelled;
  # one running now is stopped rather than left to reach its next page.
  defp cancel_jobs(%Run{id: run_id}) do
    worker = inspect(FetchWorker)

    from(j in Oban.Job,
      where: j.worker == ^worker and fragment("(?->>'run_id')::bigint", j.args) == ^run_id
    )
    |> Oban.cancel_all_jobs()

    :ok
  end

  # -- the job ------------------------------------------------------------------

  @doc """
  The job's check before a page: re-reads the run and, while it is still
  `fetching`, re-checks its creator's rights and loads the connection with
  its credential.

  Returns `{:ok, run, connection}`, `{:staged, run}` when every page is staged
  and only `finish/1` is left, `:stop` when the run is gone or no longer
  fetching (cancelled, or finished by an earlier attempt), or `{:fail, run,
  code}` when the run cannot go on: the creator may no longer fetch
  (`not_allowed`), or the connection (`connection_missing`) or its token
  (`token_missing`) is gone. A run that is all staged needs nothing more from
  Jira, so its connection and token are not looked at.
  """
  @spec check(integer()) ::
          {:ok, Run.t(), Connection.t()}
          | {:staged, Run.t()}
          | :stop
          | {:fail, Run.t(), error_code()}
  def check(run_id) when is_integer(run_id) do
    case Queries.get_run_by_id(run_id) do
      %Run{status: :fetching} = run -> check_rights(run, all_staged?(run))
      _gone_or_moved -> :stop
    end
  end

  defp check_rights(run, true) do
    case creator_workspace(run, :fetch) do
      {:ok, _creator, _workspace} -> {:staged, run}
      {:error, code} -> {:fail, run, code}
    end
  end

  defp check_rights(run, false) do
    case connection_for(run, :fetch) do
      {:ok, %{connection: connection}} -> {:ok, run, connection}
      {:error, code} -> {:fail, run, code}
    end
  end

  @typedoc "Whom and what a job acts for: the run's creator, its workspace and its connection."
  @type access :: %{creator: User.t(), workspace: Workspace.t(), connection: Connection.t()}

  @doc """
  Re-checks that the run's creator may still perform `action` on its
  workspace, and loads the connection with its credential, for a job about
  to send a request to Jira.

  Returns `{:ok, access}` or `{:error, code}`: `not_allowed`,
  `connection_missing` or `token_missing`, as `check/1` does.
  """
  @spec connection_for(Run.t(), Imports.Policy.action()) ::
          {:ok, access()} | {:error, error_code()}
  def connection_for(%Run{} = run, action) do
    with {:ok, creator, workspace} <- creator_workspace(run, action),
         {:ok, connection} <- credential(workspace, run) do
      {:ok, %{creator: creator, workspace: workspace, connection: connection}}
    end
  end

  @doc """
  Whether `connection_for/2` would let a job import for `run` now, for a page
  about to enqueue one: `:ok`, or the same `{:error, code}`. It writes
  nothing. The run's creator is not the person asking, so a refusal here is
  not one of theirs to audit.
  """
  @spec check_source(Run.t()) :: :ok | {:error, error_code()}
  def check_source(%Run{} = run) do
    with {:ok, workspace} <- importable_workspace(run),
         {:ok, _connection} <- credential(workspace, run),
         do: :ok
  end

  defp importable_workspace(%Run{created_by_id: nil}), do: {:error, "not_allowed"}

  defp importable_workspace(%Run{created_by_id: id, workspace_id: workspace_id}) do
    creator = Scope.for_user(%User{id: id})

    with {:ok, scope, workspace} <- Imports.reload(creator, workspace_id),
         true <- Imports.can_import?(scope, workspace) do
      {:ok, workspace}
    else
      _refused -> {:error, "not_allowed"}
    end
  end

  defp creator_workspace(%Run{created_by_id: nil}, _action), do: {:error, "not_allowed"}

  defp creator_workspace(%Run{} = run, action) do
    creator = Scope.for_user(%User{id: run.created_by_id})

    with {:ok, scope, workspace} <- Imports.reload(creator, run.workspace_id),
         :ok <- Imports.authorize(scope, workspace, action, surface: :oban, run_id: run.id) do
      {:ok, scope.user, workspace}
    else
      _refused -> {:error, "not_allowed"}
    end
  end

  defp credential(_workspace, %Run{connection_id: nil}), do: {:error, "connection_missing"}

  defp credential(%Workspace{} = workspace, %Run{connection_id: id}) do
    case Queries.load_credential(workspace, id) do
      {:ok, connection} -> {:ok, connection}
      {:error, :not_found} -> {:error, "connection_missing"}
      {:error, :token_missing} -> {:error, "token_missing"}
    end
  end

  @doc """
  Records that the job is about to use the run's connection, for the
  credential's idle expiry (section 5.3).
  """
  @spec touch(Connection.t()) :: :ok
  def touch(%Connection{id: id}), do: Queries.touch_connection(id, DateTime.utc_now(:second))

  @doc """
  Stages one page of `items` (already in `Kanban.Imports.Staging`'s row
  shape) for `run` with the token of the next page and the new `progress`,
  in one transaction, and broadcasts the progress.

  Returns `{:ok, run}` with the new token and progress, or the staging error:
  `{:error, :staging_limit}`, or `{:error, :not_fetching | :not_found}` when
  the run was cancelled or moved meanwhile.
  """
  @spec stage(Run.t(), [Staging.item()], String.t() | nil, map()) ::
          {:ok, Run.t()} | {:error, :staging_limit | :not_fetching | :not_found}
  def stage(%Run{} = run, items, next_token, progress) when is_map(progress) do
    with {:ok, _bytes} <-
           Staging.upsert_page(run, items, %{page_token: next_token, progress: progress}) do
      run = %{run | page_token: next_token, progress: progress}
      broadcast(run)
      {:ok, run}
    end
  end

  @doc """
  Whether every page of `run`'s fetch is staged, so only `finish/1` is left:
  at least one page committed, and the last one named no next page.
  """
  @spec all_staged?(Run.t()) :: boolean()
  def all_staged?(%Run{page_token: page_token, progress: progress}),
    do: is_nil(page_token) and Map.get(progress, "pages", 0) > 0

  @doc """
  Stores the archive of everything the run fetched, moves the run to
  `fetched` in the same transaction as the archive's row
  (`Kanban.Imports.Archive.store/2`), and broadcasts it. A run another
  request moved meanwhile is left as it is, without an archive; a run whose
  workspace was archived meanwhile fails with `workspace_archived`. Returns
  the outcome, or `{:error, :archive_unavailable}` when the archive could not
  be stored: the run is still `fetching`, and calling this again may work.
  """
  @spec finish(Run.t()) :: :fetched | :failed | :cancelled | {:error, :archive_unavailable}
  def finish(%Run{} = run) do
    case Archive.store(run, fn -> Queries.transition_run(run, :fetched) end) do
      {:ok, fetched} ->
        broadcast(fetched)
        :fetched

      {:error, :archive_unavailable} = error ->
        error

      {:error, :workspace_archived} ->
        fail(run, "workspace_archived")

      {:error, _moved} ->
        :cancelled
    end
  end

  @doc """
  Settles a `fetching` run as `failed` with `code`, and purges its staging,
  in one transaction, without anyone's rights (see the moduledoc). A run
  another request moved meanwhile is left as it is. Returns the outcome.
  """
  @spec fail(Run.t(), error_code()) :: :failed | :cancelled
  def fail(%Run{} = run, code) when code in @error_codes do
    Logger.info("Jira import run #{run.id} failed: #{code}")

    result =
      Repo.transact(fn ->
        with {:ok, failed} <- Queries.transition_run(run, :failed, error: code),
             {:ok, _count} <- Staging.purge(failed) do
          {:ok, failed}
        end
      end)

    case result do
      {:ok, failed} ->
        broadcast(failed)
        :failed

      {:error, _moved} ->
        :cancelled
    end
  end

  @doc """
  Settles the run `run_id` as `failed` when it is still `fetching`: for a job
  that crashed on its last attempt, so its run is not left fetching. The code
  is `archive_failed` once every page is staged, and `jira_unavailable`
  before. Anything else is left as it is. Returns the outcome.
  """
  @spec give_up(integer()) :: :failed | :cancelled | :skipped
  def give_up(run_id) when is_integer(run_id) do
    case Queries.get_run_by_id(run_id) do
      %Run{status: :fetching} = run -> fail(run, given_up(run))
      _gone_or_moved -> :skipped
    end
  end

  defp given_up(run),
    do: if(all_staged?(run), do: "archive_failed", else: "jira_unavailable")

  @doc """
  Gives up (`give_up/1`) every run still `fetching` whose job is gone: one
  whose last attempt was killed or timed out, which the job itself cannot
  see. A run whose job waits, retries or runs is left alone. For the daily
  `Kanban.Imports.Workers.CleanupWorker`. Returns how many it gave up.
  """
  @spec give_up_stranded() :: non_neg_integer()
  def give_up_stranded do
    live =
      from(j in Oban.Job,
        where:
          j.worker == ^Oban.Worker.to_string(FetchWorker) and
            j.state in ["available", "scheduled", "retryable", "executing"] and
            fragment("(?->>'run_id')::bigint", j.args) == parent_as(:run).id
      )

    from(r in Run, as: :run, where: r.status == :fetching and not exists(live), select: r.id)
    |> Repo.all()
    |> Enum.count(&(give_up(&1) == :failed))
  end

  @doc """
  Enqueues a job of its own for the archive of `run`, all of whose pages are
  staged, for a fetch job that has no attempt left: how often Jira failed
  must not decide how often storing the file is tried. Its `archive` argument
  says it is that job, so it happens once.
  """
  @spec retry_archive(Run.t()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def retry_archive(%Run{id: run_id}) do
    %{run_id: run_id, archive: true}
    |> FetchWorker.new(schedule_in: @archive_retry_seconds)
    |> Oban.insert()
  end

  # Re-reads the person and the run's workspace, then checks the role for
  # `action` with the run's id on any refusal's audit row.
  defp rights(scope, run, action, opts) do
    with {:ok, fresh, workspace} <- Imports.reload(scope, run.workspace_id),
         :ok <-
           Imports.authorize(fresh, workspace, action,
             surface: Keyword.get(opts, :surface, :context),
             run_id: run.id
           ) do
      {:ok, fresh.user, workspace}
    end
  end

  # Audit telemetry waits for the commit, so a rolled-back write emits nothing.
  defp in_transaction(fun), do: AfterCommit.after_commit(fn -> Repo.transact(fun) end)
end
