defmodule Kanban.Imports.Importing do
  @moduledoc """
  Starting and running the **Import** of a fetched Jira run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4, 16.3 and 16.4).

  `start_import/3` is what the Preview page calls, through the
  `Kanban.Imports` delegate of the same name. It re-reads the person's
  account and role first (`Kanban.Imports.reload/2` and `authorize/4`, as
  the `:import` action), outside any transaction, so a refusal's audit row
  is kept. Then, in one transaction, it locks the run, builds the plan again
  on the server (`Kanban.Imports.Planner.plan/2`; a disabled button is only a
  hint to the browser), moves the run from `fetched` to `importing` with one
  progress entry per destination board, and enqueues one
  `Kanban.Imports.Workers.ImportWorker` per board with the run's id and the
  board's container key only. A job is never enqueued for a run that did not
  move, and a run never moves without its jobs. The page passes the preview it
  shows, and a run whose mapping or plan is no longer that one is not moved
  (`{:error, :plan_changed}`), so nothing is written that nobody was shown. Of
  two Import clicks, the
  second finds the run already moved and gets `{:error, :stale}`. A project
  whose every not-started group was left in Jira, with nothing else to
  write, gets no board and so no rewrites; in the same transaction each of
  its groups left in Jira gets its `import_rewrite_left_in_jira` audit row
  here, with the user who chose it and no `rewrite_id`, so the choice is
  still audited.

  The rest is for the job, which holds a run id, a container key and no
  user. `check/2` re-reads the run and re-checks the run's creator as an
  org-admin allowed to import into the workspace (the `:jira_import` flag,
  the plan and the Organization, through `Kanban.Imports.Policy`), as a job
  must. `record/3` keeps what a board's write did in the run's progress,
  under the run's row lock, so two boards that finish together are recorded
  one after the other, and the last one settles the run: `imported` when at
  least one board was written, the failed boards listed, with its
  `import_run_imported` audit row (the boards written and the tasks on them,
  as the run's creator) in the same transaction, or `failed` with
  `import_failed` when every board failed, its staging and its archive
  deleted and what its report counts kept (`Kanban.Imports.Report.Ledger`).

  A run that settles as `imported` also enqueues, in the same transaction, one
  refresh of the daily throughput of the boards it wrote done work to, from its
  oldest completion on (`Kanban.Imports.ThroughputRefresh`).

  Each board's entry in `progress["boards"]` is
  `%{"key", "status", "board_id", "error"}`: the Jira project key the run's
  scope already holds, `pending`, `written` or `failed`, the written board's
  id, and a fixed error code (`board_error_codes/0`), never text from Jira.
  `import_run_boards` stays the record of which boards were written
  (`Kanban.Imports.Writer`); a failed board has no board, so it is kept here.

  Every change is broadcast on the run's topic with
  `Kanban.Imports.Fetch.broadcast/1`.
  """

  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.Imports
  alias Kanban.Imports.Archive
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Planner
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Report.Ledger
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging
  alias Kanban.Imports.ThroughputRefresh
  alias Kanban.Imports.Undo.Changes
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.Imports.Writer
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Workspaces.Workspace

  require Logger

  @board_error_codes ~w(
    not_allowed workspace_refused connection_missing not_importable nothing_to_write
    invalid_row write_failed
  )

  # Writer's refusals that are a board's fixed code as they are.
  @writer_codes [:workspace_refused, :connection_missing, :not_importable, :nothing_to_write]

  @typedoc "Where one destination board of an import is."
  @type board_status :: :pending | :written | :failed

  @typedoc """
  One destination board of an import: its container key (the Jira project
  key), where it is, the board written, and the fixed code it failed with.
  """
  @type board_entry :: %{
          key: String.t(),
          status: board_status(),
          board_id: integer() | nil,
          error: String.t() | nil
        }

  @typedoc """
  What a board's job came to: `Kanban.Imports.Writer.write_board/3`'s
  result, or `{:fail, code}` when the job could not write it.
  """
  @type result ::
          {:ok, Writer.summary() | :already_written} | {:error, term()} | {:fail, String.t()}

  @typedoc "A preview as it was shown: its plan, and the version of the mapping behind it."
  @type shown :: %{plan: Planner.t(), mapping_version: non_neg_integer()}

  @doc "The fixed codes a failed board's `error` can hold."
  @spec board_error_codes() :: [String.t()]
  def board_error_codes, do: @board_error_codes

  @doc """
  Starts the import of a `fetched` run: see the moduledoc.

  Returns `{:ok, run}` with the run now `importing`, `{:error,
  :not_importable}` when the plan has a blocking error or no board to
  write, `{:error, :plan_changed}` when it is not the one shown, or a run
  error (`t:Kanban.Imports.run_error/0`): `:invalid_transition` for a run that
  is not fetched, `:stale` when another request started it first, or
  `:workspace_archived`. Options: `:surface` (default `:context`) and `:shown`,
  the preview the person was shown (`t:shown/0`); without it nothing is
  compared.
  """
  @spec start_import(Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, Run.t()} | {:error, Imports.run_error() | :not_importable | :plan_changed}
  def start_import(scope, %Run{} = run, opts \\ []) do
    with :ok <- fetched(run),
         {:ok, workspace} <- rights(scope, run, opts),
         {:ok, moved} <- in_transaction(fn -> begin_import(run, workspace, opts) end) do
      Fetch.broadcast(moved)
      {:ok, moved}
    end
  end

  defp fetched(%Run{status: :fetched}), do: :ok
  defp fetched(_run), do: {:error, :invalid_transition}

  defp rights(scope, run, opts) do
    with {:ok, fresh, workspace} <- Imports.reload(scope, run.workspace_id),
         :ok <-
           Imports.authorize(fresh, workspace, :import,
             surface: Keyword.get(opts, :surface, :context),
             run_id: run.id
           ) do
      {:ok, workspace}
    end
  end

  # The plan is built under the run's lock, so a Leave in Jira saved on
  # another page cannot change it between the plan and the move.
  defp begin_import(run, workspace, opts) do
    with {:ok, locked} <- lock_unmoved(run),
         {:ok, planned} <- plan_to_write(locked, opts[:shown]),
         {:ok, moved} <- move_and_enqueue(locked, planned),
         :ok <- audit_unwritten_left(moved, planned, workspace) do
      {:ok, moved}
    end
  end

  defp plan_to_write(run, shown) do
    with {:ok, plan, keys} <- board_keys(run),
         :ok <- as_shown(shown, run, plan) do
      {:ok, {plan, keys}}
    end
  end

  # The mapping's version is compared too: a label's new name changes what is
  # written, but the plan only when one of its sample cards carries the label.
  defp as_shown(nil, _run, _plan), do: :ok

  defp as_shown(%{mapping_version: version, plan: plan}, %Run{mapping_version: version}, plan),
    do: :ok

  defp as_shown(_older, _run, _plan), do: {:error, :plan_changed}

  defp move_and_enqueue(locked, {plan, keys}) do
    changes = [progress: importing(locked, keys), options: without_lapsed(locked, plan)]

    with {:ok, moved} <- Queries.transition_run(locked, :importing, changes),
         :ok <- enqueue(moved, keys) do
      {:ok, moved}
    end
  end

  # A Leave in Jira whose row has nothing left to leave, as a changed mapping
  # can make it, is dropped: once staging is purged the report could not tell
  # it from one that was carried out.
  defp without_lapsed(run, plan) do
    left = for board <- plan.boards, group <- board.left_in_jira, do: group.id
    Paths.put_back(run.options, Map.keys(Paths.left_choices(run)) -- left)
  end

  # A project whose every not-started group was left in Jira, with no
  # started or done work, is an empty board that is never written, so the
  # writer never creates its rewrites nor their audit rows. Its choices are
  # audited here instead, with the user who made each, and no rewrite_id.
  defp audit_unwritten_left(run, {plan, _keys}, workspace) do
    empty = for %{empty?: true, left_in_jira: [_ | _], project: key} <- plan.boards, do: key

    left =
      for row <- unwritten_left_rows(run, empty),
          do: row.left_in_jira

    choosers = existing_user_ids(Enum.map(left, & &1.by_id))

    Enum.each(left, fn choice ->
      :ok =
        AuditLog.event(:import_rewrite_left_in_jira,
          user_id: if(MapSet.member?(choosers, choice.by_id), do: choice.by_id),
          organization_id: workspace.organization_id,
          workspace_id: workspace.id,
          run_id: run.id,
          left_in_jira_reason: choice.reason
        )
    end)
  end

  defp unwritten_left_rows(_run, []), do: []

  defp unwritten_left_rows(run, projects) do
    run
    |> Paths.split_rows(Staging.split_items(run))
    |> Enum.filter(&(&1.project in projects and &1.left_in_jira != nil))
  end

  defp existing_user_ids(ids) do
    ids
    |> Enum.filter(&is_integer/1)
    |> Enum.uniq()
    |> Accounts.list_users_by_ids()
    |> MapSet.new(& &1.id)
  end

  defp lock_unmoved(%Run{workspace_id: workspace_id, id: id, status: status}) do
    case Queries.lock_run(workspace_id, id) do
      %Run{status: ^status} = locked -> {:ok, locked}
      _gone_or_moved -> {:error, :stale}
    end
  end

  # The boards the plan writes, in its order; an empty board is skipped,
  # as the writer would skip it.
  defp board_keys(run) do
    plan = Planner.plan(run, Staging.plan_items(run))
    keys = for %{empty?: false, project: key} <- plan.boards, do: key

    if plan.importable? and keys != [],
      do: {:ok, plan, keys},
      else: {:error, :not_importable}
  end

  defp importing(%Run{progress: progress}, keys) do
    boards =
      Enum.map(keys, &%{"key" => &1, "status" => "pending", "board_id" => nil, "error" => nil})

    Map.merge(progress || %{}, %{"phase" => "boards", "boards" => boards})
  end

  # One insert per job: a bulk insert would skip the uniqueness check.
  defp enqueue(run, keys) do
    Enum.reduce_while(keys, :ok, fn key, :ok ->
      %{run_id: run.id, container_key: key}
      |> ImportWorker.new()
      |> Oban.insert()
      |> case do
        {:ok, _job} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  # -- the job ------------------------------------------------------------------

  @doc """
  The job's check before it writes the board `key` of the run `run_id`:
  re-reads the run and, while it is `importing` with that board still
  pending, re-checks its creator's rights.

  Returns `{:ok, run, user}`, the user being the creator as just re-read;
  `:stop` when the run is gone or no longer importing, or the board is
  unknown or already recorded; or `{:fail, run, "not_allowed"}` when the
  creator may no longer import.
  """
  @spec check(integer(), String.t()) ::
          {:ok, Run.t(), User.t()} | :stop | {:fail, Run.t(), String.t()}
  def check(run_id, key) when is_integer(run_id) and is_binary(key) do
    with %Run{status: :importing} = run <- Queries.get_run_by_id(run_id),
         %{status: :pending} <- run |> board_entries() |> Enum.find(&(&1.key == key)) do
      check_rights(run)
    else
      _gone_moved_or_recorded -> :stop
    end
  end

  defp check_rights(%Run{created_by_id: nil} = run), do: {:fail, run, "not_allowed"}

  defp check_rights(%Run{} = run) do
    creator = Scope.for_user(%User{id: run.created_by_id})

    with {:ok, scope, workspace} <- Imports.reload(creator, run.workspace_id),
         :ok <- Imports.authorize(scope, workspace, :import, surface: :oban, run_id: run.id) do
      {:ok, run, scope.user}
    else
      _refused -> {:fail, run, "not_allowed"}
    end
  end

  @doc """
  Records what the job for the board `key` of `run` came to (`result`), and
  settles the run when it was the last board: see the moduledoc. A board
  already written stays written. A run no longer importing is left as it is.

  Returns the run's status after the record, or `:skipped`.
  """
  @spec record(Run.t(), String.t(), result()) :: Run.status() | :skipped
  def record(%Run{} = run, key, result) when is_binary(key) do
    outcome = outcome(run, key, result)
    log(run, outcome)

    case in_transaction(fn -> record_locked(run, key, outcome) end) do
      {:ok, %Run{} = recorded} ->
        Fetch.broadcast(recorded)
        recorded.status

      _skipped ->
        :skipped
    end
  end

  @doc """
  Records the board `key` of the run `run_id` as failed with `write_failed`,
  for a job that crashed on its last attempt, so its run is not left
  importing. Returns what `record/3` returns, or `:skipped`.
  """
  @spec give_up(integer(), String.t()) :: Run.status() | :skipped
  def give_up(run_id, key) when is_integer(run_id) and is_binary(key) do
    case Queries.get_run_by_id(run_id) do
      %Run{status: :importing} = run -> record(run, key, {:fail, "write_failed"})
      _gone_or_moved -> :skipped
    end
  end

  @doc """
  Gives up every board still pending in an `importing` run whose job is
  gone, so the run does not stay importing for good: a job Oban discarded
  after a timeout on its last attempt (a timeout is an exit, which the job's
  own last-attempt `rescue` cannot see), or one Lifeline discarded when it
  was left executing with its attempts used up, never running it again.
  Each such board is recorded as failed with `write_failed` (`give_up/2`),
  and the run settles as for any other last board. A board whose job is
  still waiting, retrying or running is left alone. For the daily
  `Kanban.Imports.Workers.CleanupWorker`.

  Returns how many boards it gave up.
  """
  @spec give_up_stranded() :: non_neg_integer()
  def give_up_stranded do
    for run <- Queries.importing_runs(), key <- stranded_keys(run), reduce: 0 do
      count -> if give_up(run.id, key) == :skipped, do: count, else: count + 1
    end
  end

  defp stranded_keys(run) do
    live = Queries.live_job_keys(run.id, ImportWorker)
    for %{status: :pending, key: key} <- board_entries(run), key not in live, do: key
  end

  defp outcome(_run, _key, {:ok, %{board: %{id: board_id}}}), do: {:written, board_id}

  # An earlier attempt committed and the job did not hear: its board is in
  # import_run_boards.
  defp outcome(run, key, {:ok, :already_written}) do
    case Queries.run_board_id(run.id, key) do
      nil -> {:failed, "write_failed"}
      board_id -> {:written, board_id}
    end
  end

  defp outcome(_run, _key, {:error, reason}) when reason in @writer_codes,
    do: {:failed, Atom.to_string(reason)}

  defp outcome(_run, _key, {:error, {:invalid_row, _step, _row_key, _changeset}}),
    do: {:failed, "invalid_row"}

  defp outcome(_run, _key, {:fail, code}) when code in @board_error_codes, do: {:failed, code}
  defp outcome(_run, _key, _unknown), do: {:failed, "write_failed"}

  # The run and the code only: never the key, which comes from Jira.
  defp log(run, {:failed, code}),
    do: Logger.info("Jira import run #{run.id}: a board failed: #{code}")

  defp log(_run, {:written, _board_id}), do: :ok

  defp record_locked(run, key, outcome) do
    case Queries.lock_run(run.workspace_id, run.id) do
      %Run{status: :importing} = locked -> settle_board(locked, key, outcome)
      _gone_or_moved -> {:error, :skipped}
    end
  end

  defp settle_board(run, key, outcome) do
    boards = run.progress |> Map.get("boards", []) |> Enum.map(&put_outcome(&1, key, outcome))

    with {:ok, run} <- Queries.put_progress(run, Map.put(run.progress, "boards", boards)) do
      settle_run(run, Enum.map(boards, & &1["status"]))
    end
  end

  defp put_outcome(%{"key" => key, "status" => status} = entry, key, outcome)
       when status != "written",
       do: Map.merge(entry, outcome_fields(outcome))

  defp put_outcome(entry, _key, _outcome), do: entry

  defp outcome_fields({:written, board_id}),
    do: %{"status" => "written", "board_id" => board_id, "error" => nil}

  defp outcome_fields({:failed, code}),
    do: %{"status" => "failed", "board_id" => nil, "error" => code}

  defp settle_run(run, statuses) do
    cond do
      "pending" in statuses -> {:ok, run}
      "written" in statuses -> imported(run)
      true -> failed(run, "import_failed")
    end
  end

  # Asked before the move: a move refused for the archived workspace would
  # roll back this transaction, and the run could never settle.
  defp imported(run) do
    case Queries.lock_live_workspace(run.workspace_id) do
      :ok -> move_to_imported(run)
      {:error, :workspace_archived} -> failed(run, "workspace_archived")
    end
  end

  defp move_to_imported(run) do
    with {:ok, moved} <- Queries.transition_run(run, :imported) do
      audit_imported(moved)
      :ok = ThroughputRefresh.enqueue(moved)
      {:ok, moved}
    end
  end

  # The run reached imported: its written boards and the tasks on them, as
  # the run's creator, as whom the job wrote them. In the record's
  # transaction, so a rollback takes the row and its telemetry with it.
  defp audit_imported(%Run{} = run) do
    boards = Changes.boards(run)

    :ok =
      AuditLog.event(:import_run_imported,
        user_id: run.created_by_id,
        organization_id: organization_id(run.workspace_id),
        workspace_id: run.workspace_id,
        run_id: run.id,
        board_count: length(boards),
        task_count: boards |> Enum.map(& &1.task_count) |> Enum.sum()
      )
  end

  defp organization_id(workspace_id) do
    case Repo.get(Workspace, workspace_id) do
      %Workspace{organization_id: organization_id} -> organization_id
      nil -> nil
    end
  end

  # The run ends here, so nothing needs the staged issues or the archive again.
  # Its report still has to say what became of each issue.
  defp failed(run, code) do
    with {:ok, failed} <- Queries.transition_run(run, :failed, error: code),
         {:ok, _kept} <- Ledger.write(failed),
         {:ok, _count} <- Staging.purge(failed),
         {:ok, _archives} <- Archive.delete(failed) do
      {:ok, failed}
    end
  end

  # -- reading ------------------------------------------------------------------

  @doc """
  The destination boards of an import, in plan order, from the run's
  progress (`%{progress: map}`, a run or a run broadcast merged into one).
  Empty before Import is pressed. An entry that is not in the shape
  `start_import/3` writes is left out.
  """
  @spec board_entries(%{progress: map() | nil}) :: [board_entry()]
  def board_entries(%{progress: %{"boards" => boards}}) when is_list(boards),
    do: Enum.flat_map(boards, &entry/1)

  def board_entries(_run), do: []

  defp entry(%{"key" => key, "status" => status} = entry) when is_binary(key) do
    case board_status(status) do
      nil -> []
      status -> [%{key: key, status: status, board_id: board_id(entry), error: error(entry)}]
    end
  end

  defp entry(_entry), do: []

  defp board_status("pending"), do: :pending
  defp board_status("written"), do: :written
  defp board_status("failed"), do: :failed
  defp board_status(_other), do: nil

  defp board_id(%{"board_id" => id}) when is_integer(id), do: id
  defp board_id(_entry), do: nil

  defp error(%{"error" => code}) when code in @board_error_codes, do: code
  defp error(_entry), do: nil

  # Telemetry from the run's move waits for the commit, so a rolled-back
  # start emits nothing. A run at the staging limits can take longer than the 15
  # seconds a transaction gets by default, to plan as it starts or to keep what
  # its report counts as it fails, so there is no timeout, like the board's write.
  defp in_transaction(fun),
    do: AfterCommit.after_commit(fn -> Repo.transact(fun, timeout: :infinity) end)
end
