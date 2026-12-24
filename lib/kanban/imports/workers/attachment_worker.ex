defmodule Kanban.Imports.Workers.AttachmentWorker do
  @moduledoc """
  Copies the Jira files of one imported board's issues onto their tasks
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 14.3, 16.3 and 20), on
  the `imports` queue.

  Enqueued with `enqueue/2` by `Kanban.Imports.Attachments.after_write/3` once
  the board's transaction has committed, one job per board that has a file to
  settle, with the run's and the board's ids and nothing else. One job, not
  several, copies a board's files, so that a task over its file limit keeps
  the oldest. Each attempt is one `Kanban.Imports.Attachments.run/3`, which
  reads the rest from the database, re-checks the run's creator before every
  file, and is where the copying is described.

  A `429` snoozes the job for the seconds Jira asked, never sleeping in the
  worker, and an attempt that has worked for ten minutes snoozes too, so a
  large board does not hold a place in the queue. Past 200 snoozes, some 33
  hours of copying, the attempt is retried or settled as a failed one is. A
  transport error, a `5xx`, a body cut short or storage that is unavailable
  returns an error, so Oban retries it, and on the last attempt those files
  are recorded as failed. Any redirect, a refused credential, and a file the
  store refuses are settled at once: retrying would not help. A job that
  raises on its last attempt records what is left as failed before the
  exception goes on to Oban. One killed then, by its timeout or with its node,
  records nothing: `Kanban.Imports.Attachments.Stranded` enqueues the board
  again the next day.

  **A retry copies nothing twice.** A file whose link exists is not asked for
  again, and the unique index on the links settles two jobs copying at the
  same time.

  Unique on its run and board over the waiting states; `executing` is left
  out so a job orphaned by a killed node never blocks the board. The job's
  timeout stays under Lifeline's 60-minute `rescue_after`.

  An attempt that settled a file, or crashed as the last one, broadcasts the
  run (`Kanban.Imports.Fetch.broadcast_by_id/1`), so an open run page builds
  its report again. **Retry failed files** there enqueues the board once more
  (`Kanban.Imports.Attachments.Retry`). A job that gives up leaves the files
  asked for there that it did not come to as they are.

  Each attempt is one `[:kanban, :import, :attachments]` span, with counts,
  ids and an outcome, never a file name, an issue key or a URL.
  """

  use Oban.Worker,
    queue: :imports,
    max_attempts: 10,
    unique: [
      period: :infinity,
      fields: [:worker, :args],
      keys: [:run_id, :board_id],
      states: [:available, :scheduled, :retryable]
    ]

  alias Kanban.Imports.Attachments
  alias Kanban.Imports.Fetch

  @source :jira_cloud
  @max_snoozes 200

  @doc """
  Enqueues the copy of the files of the board `board_id` the run `run_id`
  wrote. A board whose job still waits gets no second one.
  """
  @spec enqueue(integer(), integer()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue(run_id, board_id) when is_integer(run_id) and is_integer(board_id),
    do: %{run_id: run_id, board_id: board_id} |> new() |> Oban.insert()

  @impl Oban.Worker
  def timeout(_job), do: to_timeout(minute: 30)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"run_id" => run_id, "board_id" => board_id}} = job)
      when is_integer(run_id) and is_integer(board_id) do
    # Written out in full: the emit-site scan finds a span by its
    # Kanban.Telemetry.span call (test/support/telemetry_source_scan.ex).
    Kanban.Telemetry.span(
      [:kanban, :import, :attachments],
      %{source: @source, run_id: run_id, board_id: board_id},
      fn -> attempt(job, %{source: @source, run_id: run_id, board_id: board_id}) end
    )
  rescue
    exception ->
      if last?(job) do
        Attachments.give_up(run_id, board_id)
        Fetch.broadcast_by_id(run_id)
      end

      reraise exception, __STACKTRACE__
  end

  def perform(%Oban.Job{}), do: :ok

  defp attempt(job, %{run_id: run_id, board_id: board_id} = ids) do
    {result, outcome, stats} =
      Attachments.run(run_id, board_id,
        attempt: job.attempt,
        last?: last?(job),
        may_snooze?: may_snooze?(job)
      )

    # The report on the run's page counts the files.
    if stats.copied + stats.linked + stats.failed > 0, do: Fetch.broadcast_by_id(run_id)
    {result, stats, Map.put(ids, :outcome, outcome)}
  end

  defp last?(%Oban.Job{attempt: attempt, max_attempts: max}), do: attempt >= max
  defp may_snooze?(%Oban.Job{meta: meta}), do: Map.get(meta, "snoozed", 0) < @max_snoozes
end
