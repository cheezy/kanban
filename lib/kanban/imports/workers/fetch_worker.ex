defmodule Kanban.Imports.Workers.FetchWorker do
  @moduledoc """
  Fetches a run's issues from Jira into staging
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 16.3), on the `imports`
  queue.

  Enqueued by `Kanban.Imports.Fetch.start_fetch/3` with the run's id and
  nothing else: the scope, the connection and the credential are read from
  the database by `Kanban.Imports.Fetch.check/1` before the first page and
  before every page after it, which also re-checks the run's creator. The job:

    1. reads the plan (`Kanban.Imports.Sources.JiraCloud.Issues.plan/3`) and,
       on its first attempt, the total for the progress bar;
    2. reads each page after the run's stored `page_token`, completes the
       comments and changelog Jira cut short, and stages the page with the
       next page's token and the new progress in one transaction
       (`Kanban.Imports.Fetch.stage/4`), so a retried or rescued job resumes
       after the last page that committed and an upsert on
       `(run_id, external_id)` never duplicates an issue;
    3. moves the run to `fetched` after the last page.

  A `429` snoozes the job for the seconds Jira asked (`{:snooze, seconds}`),
  never sleeping in the worker; past 20 snoozes the run fails as
  `rate_limited`. A transport error or a `5xx` returns an error, so Oban
  retries it, and fails the run as `jira_unavailable` on the last attempt.
  The staging limit, a refused credential, a refused query and an answer
  that is not what Jira sends fail the run at once with a fixed code and
  purge its staging (`Kanban.Imports.Fetch.fail/2`); retrying would not
  help. A run that was cancelled, or finished by an earlier attempt, ends the
  job with `:ok`. A job that raises on its last attempt fails its run as
  `jira_unavailable` before the exception goes on to Oban; one killed by its
  timeout is not caught here, and is left for Cancel.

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
  alias Kanban.Imports.Item
  alias Kanban.Imports.Sources.JiraCloud.Issues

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
  rescue
    exception ->
      settle_after_crash(job, run_id)
      reraise exception, __STACKTRACE__
  end

  def perform(%Oban.Job{}), do: :ok

  # A job that raises on its last attempt is discarded; without this its run
  # would stay fetching, with its staging, until someone pressed Cancel.
  defp settle_after_crash(%Oban.Job{attempt: attempt, max_attempts: max}, run_id)
       when attempt >= max,
       do: Fetch.give_up(run_id)

  defp settle_after_crash(_job, _run_id), do: :ok

  # The job's state between pages: the run as last read, the connection
  # with its credential, the plan, the job, and the span's counts.
  defp fetch(run_id, job) do
    stats = %{items: 0, comments: 0, api_calls: 0, rate_limited: 0, outcome: :skipped}

    case Fetch.check(run_id) do
      {:ok, run, conn} ->
        Fetch.touch(conn)
        plan(%{run: run, conn: conn, plan: nil, job: job, stats: stats})

      {:fail, run, code} ->
        {:ok, %{stats | outcome: Fetch.fail(run, code)}}

      :stop ->
        {:ok, stats}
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
    pages = Map.get(run.progress, "pages", 0)

    cond do
      # The last page committed, but the job stopped before the run moved.
      is_nil(run.page_token) and pages > 0 -> done(state, Fetch.finish(run))
      pages >= @max_pages -> error(state, :invalid_response)
      true -> page(state)
    end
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
    |> stage(Enum.map(items, &row/1), next)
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

  defp next_page(state, nil), do: done(state, Fetch.finish(state.run))

  defp next_page(state, _next) do
    case Fetch.check(state.run.id) do
      {:ok, run, conn} -> loop(%{state | run: run, conn: conn})
      {:fail, run, code} -> done(state, Fetch.fail(run, code))
      :stop -> done(state, :cancelled)
    end
  end

  defp error(state, {:retry_after, seconds}) do
    state = add(state, :rate_limited, 1)

    if Map.get(state.job.meta, "snoozed", 0) >= @max_snoozes,
      do: done(state, Fetch.fail(state.run, "rate_limited")),
      else: done(state, :snoozed, {:snooze, seconds})
  end

  defp error(%{job: job} = state, reason) do
    if retryable?(reason) and job.attempt < job.max_attempts,
      do: done(state, :retry, {:error, reason}),
      else: done(state, Fetch.fail(state.run, code(reason)))
  end

  defp done(state, outcome, result \\ :ok), do: {result, %{state.stats | outcome: outcome}}

  defp retryable?({:transport, _reason}), do: true
  defp retryable?({:http_status, status}) when status >= 500, do: true
  defp retryable?(_reason), do: false

  # Client and source errors to the run's fixed error code.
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

  # An item in Staging's row shape. `data` is the item as JSON, so it reads
  # back the same from the jsonb column.
  defp row(%Item{} = item) do
    %{
      external_id: item.external_id,
      key: item.external_key,
      issue_type: item.source_type,
      status_category: status_category(item.status),
      epic_key: if(item.parent_kind == :epic, do: item.parent_external_key),
      parent_key: item.parent_external_key,
      data: item |> Jason.encode!() |> Jason.decode!()
    }
  end

  defp status_category(%{category: category}) when is_atom(category) and not is_nil(category),
    do: Atom.to_string(category)

  defp status_category(_status), do: nil
end
