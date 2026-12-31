defmodule Kanban.Imports.Workers.FetchWorker do
  @moduledoc """
  Fetches a run's issues from Jira into staging
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 16.3), on the `imports`
  queue.

  Enqueued by `Kanban.Imports.Fetch.start_fetch/3` with the run's id and
  nothing else: the scope, the connection and the credential are read from
  the database by `Kanban.Imports.Fetch.check/1` before the first page and
  before every page after it, which also re-checks the run's creator. Only one
  fetch runs in a workspace at a time: a job that finds another one running,
  or waiting for longer (`Kanban.Imports.FetchTurn.take/2`), asks Jira for
  nothing and is snoozed until its turn comes, however long that takes, while
  its run page says **Queued**. The job:

    1. reads the plan (`Kanban.Imports.Sources.JiraCloud.Issues.plan/3`) and,
       on its first attempt, the total for the progress bar;
    2. reads each page after the run's stored `page_token`, completes the
       comments and changelog Jira cut short, and stages the page with the
       next page's token and the new progress in one transaction
       (`Kanban.Imports.Fetch.stage/4`), so a retried or rescued job resumes
       after the last page that committed and an upsert on
       `(run_id, external_id)` never duplicates an issue;
    3. after the last page, stores the archive of everything fetched and
       moves the run to `fetched` (`Kanban.Imports.Fetch.finish/1`). When that
       fails the job tries again, and asks Jira for nothing. Its last attempt
       hands the archive to a job of its own
       (`Kanban.Imports.Fetch.retry_archive/1`), so the tries Jira's errors
       used up are not missing here; the last attempt of that job fails the
       run as `archive_failed`.

  A `429` snoozes the job for the seconds Jira asked (`{:snooze, seconds}`),
  never sleeping in the worker; past 20 snoozes the run fails as
  `rate_limited`; the snoozes spent waiting for another fetch are not counted.
  A transport error or a `5xx` returns an error, so Oban
  retries it, and fails the run as `jira_unavailable` on the last attempt.
  The staging limit, a refused credential, a refused query and an answer
  that is not what Jira sends fail the run at once with a fixed code and
  purge its staging (`Kanban.Imports.Fetch.fail/2`); retrying would not
  help. A run that was cancelled, or finished by an earlier attempt, ends the
  job with `:ok`. A job that raises, exits or throws on its last attempt fails
  its run as `jira_unavailable`, or `archive_failed` once every page is staged,
  before the crash goes on to Oban; one killed by its timeout or with its node is
  not caught here, and `Kanban.Imports.Fetch.give_up_stranded/0` fails its run
  within a day.

  Unique per run over the waiting states, so a second **Fetch** cannot queue
  a second job; `executing` is left out so a job orphaned by a killed node
  never blocks the run (Lifeline puts it back after an hour, and it resumes
  from the stored token). The job's timeout stays under Lifeline's hour.

  Each attempt is one `[:kanban, :import, :fetch]` span, with the issues and
  comments staged, the requests made and the `429`s met, and its outcome. Its
  one log line names the run and the fixed code, never Jira's text.
  """

  use Oban.Worker,
    queue: :imports,
    max_attempts: 10,
    unique: [
      period: :infinity,
      fields: [:worker, :args],
      keys: [:run_id],
      states: [:available, :scheduled, :retryable]
    ]

  alias Kanban.Imports.Fetch
  alias Kanban.Imports.FetchTurn
  alias Kanban.Imports.Sources.JiraCloud.Issues
  alias Kanban.Imports.Staging

  @max_snoozes 20
  # A query that keeps returning pages stops here: 100,000 issues, five
  # times the per-run limit.
  @max_pages 1_000

  @impl Oban.Worker
  def timeout(_job), do: to_timeout(minute: 30)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"run_id" => run_id}} = job) when is_integer(run_id) do
    # Written out in full: the emit-site scan finds a span by its
    # Kanban.Telemetry.span call (test/support/telemetry_source_scan.ex).
    Kanban.Telemetry.span(
      [:kanban, :import, :fetch],
      %{source: :jira_cloud, run_id: run_id},
      fn ->
        {result, stats} = fetch(run_id, job)
        {outcome, measurements} = Map.pop(stats, :outcome)
        {result, measurements, %{source: :jira_cloud, run_id: run_id, outcome: outcome}}
      end
    )
  catch
    # Oban discards a job that raises, exits or throws alike.
    kind, reason ->
      settle_after_crash(job, run_id)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  def perform(%Oban.Job{}), do: :ok

  # A job that crashes on its last attempt is discarded; without this its run
  # would stay fetching, with its staging, until someone pressed Cancel.
  defp settle_after_crash(%Oban.Job{attempt: attempt, max_attempts: max}, run_id)
       when attempt >= max,
       do: Fetch.give_up(run_id)

  defp settle_after_crash(_job, _run_id), do: :ok

  # The job's state between pages: the run as last read, the connection
  # with its credential, the plan, the job, and the span's counts.
  defp fetch(run_id, job) do
    stats = %{items: 0, comments: 0, api_calls: 0, rate_limited: 0, outcome: :skipped}

    state = %{run: nil, conn: nil, plan: nil, job: job, stats: stats}

    case Fetch.check(run_id) do
      {:ok, run, conn} ->
        take_turn(%{state | run: run, conn: conn})

      :stop ->
        done(state, :skipped)

      staged_or_failed ->
        checked(staged_or_failed, state)
    end
  end

  # Nothing is asked of Jira before the job has its workspace's turn.
  defp take_turn(%{run: run, conn: conn, job: job} = state) do
    case FetchTurn.take(run, job) do
      {:ok, run} ->
        Fetch.touch(conn)
        plan(%{state | run: run})

      :queued ->
        done(state, :queued, {:snooze, FetchTurn.wait_seconds()})
    end
  end

  # The total is counted once, on the attempt that starts the fetch.
  defp plan(%{run: run} = state) do
    state.conn
    |> Issues.plan(run.scope, count?: not is_integer(run.progress["total"]))
    |> planned(state)
  end

  defp planned({:ok, plan, total, calls}, state),
    do: state |> Map.put(:plan, plan) |> add(:api_calls, calls) |> start(total)

  defp planned({:error, reason}, state), do: error(state, reason)

  # The first attempt records the total; a resumed one keeps what it had.
  defp start(state, nil), do: loop(state)

  defp start(%{run: run} = state, total) do
    progress = Map.merge(initial_progress(), Map.put(run.progress, "total", total))

    case Fetch.stage(run, [], run.page_token, progress) do
      {:ok, run} -> loop(%{state | run: run})
      {:error, _moved} -> done(state, :cancelled)
    end
  end

  defp loop(%{run: run} = state) do
    if Map.get(run.progress, "pages", 0) >= @max_pages,
      do: error(state, :invalid_response),
      else: page(state)
  end

  defp page(state) do
    state.conn
    |> Issues.page(state.plan, state.run.page_token)
    |> paged(state)
  end

  defp paged({:ok, items, next, page_stats}, state) do
    state
    |> add(:api_calls, page_stats.api_calls)
    |> add(:comments, page_stats.comments)
    |> stage(Enum.map(items, &Staging.item_row/1), next)
  end

  defp paged({:error, reason}, state), do: error(state, reason)

  defp stage(%{run: run} = state, rows, next) do
    run
    |> Fetch.stage(rows, next, progress(run, length(rows)))
    |> staged(state, length(rows), next)
  end

  defp staged({:ok, run}, state, count, next),
    do: %{state | run: run} |> add(:items, count) |> next_page(next)

  defp staged({:error, :staging_limit}, state, _count, _next),
    do: done(state, Fetch.fail(state.run, "staging_limit"))

  defp staged({:error, _not_fetching}, state, _count, _next), do: done(state, :cancelled)

  defp next_page(state, nil), do: finish(state)

  defp next_page(state, _next), do: state.run.id |> Fetch.check() |> checked(state)

  defp checked({:ok, run, conn}, state), do: loop(%{state | run: run, conn: conn})
  # Another attempt staged the last page: only the archive is left.
  defp checked({:staged, run}, state), do: finish(%{state | run: run})
  defp checked({:fail, run, code}, state), do: done(state, Fetch.fail(run, code))
  defp checked(:stop, state), do: done(state, :cancelled)

  defp finish(state) do
    case Fetch.finish(state.run) do
      {:error, reason} -> error(state, reason)
      outcome -> done(state, outcome)
    end
  end

  defp error(state, {:retry_after, seconds}) do
    state = add(state, :rate_limited, 1)

    if FetchTurn.other_snoozes(state.job) >= @max_snoozes,
      do: done(state, Fetch.fail(state.run, "rate_limited")),
      else: done(state, :snoozed, {:snooze, seconds})
  end

  defp error(%{job: job} = state, reason) do
    if retryable?(reason) and job.attempt < job.max_attempts,
      do: done(state, :retry, {:error, reason}),
      else: out_of_attempts(state, reason)
  end

  defp out_of_attempts(%{job: %{args: args}} = state, :archive_unavailable = reason)
       when not is_map_key(args, "archive") do
    case Fetch.retry_archive(state.run) do
      {:ok, _job} -> done(state, :retry)
      {:error, _reason} -> done(state, Fetch.fail(state.run, code(reason)))
    end
  end

  defp out_of_attempts(state, reason), do: done(state, Fetch.fail(state.run, code(reason)))

  defp done(state, outcome, result \\ :ok), do: {result, %{state.stats | outcome: outcome}}

  defp retryable?(:archive_unavailable), do: true
  defp retryable?({:transport, _reason}), do: true
  defp retryable?({:http_status, status}) when status >= 500, do: true
  defp retryable?(_reason), do: false

  # Client, source and archive errors to the run's fixed error code.
  defp code(:archive_unavailable), do: "archive_failed"
  defp code(:unauthorized), do: "unauthorized"
  defp code(:forbidden), do: "forbidden"
  defp code(:token_missing), do: "token_missing"
  defp code(:not_found), do: "not_found"
  defp code(:invalid_jql), do: "invalid_query"
  defp code(:invalid_scope), do: "invalid_scope"
  defp code(:invalid_response), do: "invalid_response"
  defp code(:unsafe_url), do: "unsafe_site"
  defp code({:redirect, _status}), do: "unsafe_site"
  defp code({:http_status, status}) when status in 400..499, do: "jira_refused"
  defp code(_unavailable), do: "jira_unavailable"

  defp initial_progress, do: %{"phase" => "issues", "done" => 0, "total" => nil, "pages" => 0}

  defp progress(run, count) do
    progress = Map.merge(initial_progress(), run.progress)

    %{
      progress
      | "done" => progress["done"] + count,
        "pages" => progress["pages"] + 1
    }
  end

  defp add(state, key, count), do: update_in(state, [:stats, key], &(&1 + count))
end
