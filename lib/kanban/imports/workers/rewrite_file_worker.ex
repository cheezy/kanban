defmodule Kanban.Imports.Workers.RewriteFileWorker do
  @moduledoc """
  Copies the source files of one rewrite from Jira into Stride, then freezes
  its bundle with them listed
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5, 14.3 and 16.3), on
  the `imports` queue.

  Enqueued with `enqueue/1` by `Kanban.Imports.Rewrite.Freeze` once the
  board is written, one job per rewrite that has a file to copy, and by
  `Kanban.Imports.Rebuild` for a rewrite whose bundle is built again, with a
  file to copy or not. The job has the run's and the rewrite's ids and
  nothing else. Each attempt is one
  `Kanban.Imports.Rewrite.FileCopy.run/3`, which reads the rest from the
  database, re-checks the run's creator before every file, and is where the
  copying is described.

  A `429` snoozes the job for the seconds Jira asked, never sleeping in the
  worker, and an attempt that has worked for ten minutes snoozes too, so one
  large rewrite does not hold a place in the queue; past 20 snoozes the
  bundle is frozen with the files copied so far. A transport error, a `5xx`,
  a body cut short or storage that is unavailable returns an error, so Oban
  retries it, and on the last attempt the bundle is frozen without those
  files. Any redirect, a
  refused credential, and a file the store refuses are settled at once:
  retrying would not help. A job that raises on its last attempt freezes the
  bundle with what the rewrite holds before the exception goes on to Oban;
  one killed by its timeout then is enqueued again by the daily
  `Kanban.Imports.Workers.CleanupWorker`.

  **A retry stores nothing twice.** A file the rewrite already holds is not
  asked for again, and the unique index on the rewrite and the Jira
  attachment id settles two jobs copying at the same time.

  Unique on its run and rewrite over the waiting states; `executing` is left
  out so a job orphaned by a killed node never blocks the rewrite. The job's
  timeout stays under Lifeline's 60-minute `rescue_after`.

  Each attempt is one `[:kanban, :import, :attachments]` span, with counts,
  ids and an outcome, never a file name, an issue key or a URL.
  """

  use Oban.Worker,
    queue: :imports,
    max_attempts: 10,
    unique: [
      period: :infinity,
      fields: [:worker, :args],
      keys: [:run_id, :rewrite_id],
      states: [:available, :scheduled, :retryable]
    ]

  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.FileCopy

  @source :jira_cloud
  @max_snoozes 20

  @doc """
  Enqueues the copy of the files of `rewrite`. A rewrite whose job still
  waits gets no second one.
  """
  @spec enqueue(Rewrite.t()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue(%Rewrite{id: rewrite_id, run_id: run_id}),
    do: %{run_id: run_id, rewrite_id: rewrite_id} |> new() |> Oban.insert()

  @impl Oban.Worker
  def timeout(_job), do: to_timeout(minute: 30)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"run_id" => run_id, "rewrite_id" => rewrite_id}} = job)
      when is_integer(run_id) and is_integer(rewrite_id) do
    # Written out in full: the emit-site scan finds a span by its
    # Kanban.Telemetry.span call (test/support/telemetry_source_scan.ex).
    Kanban.Telemetry.span(
      [:kanban, :import, :attachments],
      %{source: @source, run_id: run_id, rewrite_id: rewrite_id},
      fn -> attempt(job, %{source: @source, run_id: run_id, rewrite_id: rewrite_id}) end
    )
  rescue
    exception ->
      settle_after_crash(job, run_id, rewrite_id)
      reraise exception, __STACKTRACE__
  end

  def perform(%Oban.Job{}), do: :ok

  defp attempt(job, %{run_id: run_id, rewrite_id: rewrite_id} = ids) do
    {result, outcome, stats} =
      FileCopy.run(run_id, rewrite_id,
        attempt: job.attempt,
        last?: last?(job),
        may_snooze?: may_snooze?(job)
      )

    {board_id, measurements} = Map.pop(stats, :board_id)
    {result, measurements, Map.merge(ids, %{board_id: board_id, outcome: outcome})}
  end

  defp last?(%Oban.Job{attempt: attempt, max_attempts: max}), do: attempt >= max
  defp may_snooze?(%Oban.Job{meta: meta}), do: Map.get(meta, "snoozed", 0) < @max_snoozes

  # A job that raises on its last attempt is discarded; without this its
  # rewrite would stay preparing.
  defp settle_after_crash(job, run_id, rewrite_id) do
    if last?(job), do: FileCopy.give_up(run_id, rewrite_id)
  end
end
