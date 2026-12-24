defmodule Kanban.Imports.Workers.TaskFileWorker do
  @moduledoc """
  Copies the source files of one signed-off rewrite onto the tasks that cite
  them (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.7 and 16.4), on
  the `imports` queue.

  Enqueued with `enqueue/1` inside the sign-off transaction, one job per
  rewrite that has a file to copy, with the run's and the rewrite's ids and
  nothing else. Each attempt is one `Kanban.Imports.Rewrite.TaskFiles.copy/2`,
  where the copying is described.

  Storage that is unavailable returns an error, so Oban retries it; a retry
  copies only what is still pending. A file the board's plan or a limit
  refuses is settled at once. What is left when the job gives up is tried
  again by the daily `Kanban.Imports.Workers.CleanupWorker`, or at once when
  a person presses **Retry files** on the rewrite's page (`enqueue_now/1`).

  Unique on its run and rewrite over the waiting states; `executing` is left
  out so a job orphaned by a killed node never blocks the rewrite. The job's
  timeout stays under Lifeline's 60-minute `rescue_after`.

  Each copy emits the attachment events with `source: :import`
  (`Kanban.Attachments.Pipeline`).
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
  alias Kanban.Imports.Rewrite.TaskFiles

  @doc """
  Enqueues the copy of the files of `rewrite` onto its tasks. A rewrite whose
  job still waits gets no second one.
  """
  @spec enqueue(Rewrite.t()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue(%Rewrite{id: rewrite_id, run_id: run_id}),
    do: %{run_id: run_id, rewrite_id: rewrite_id} |> new() |> Oban.insert()

  @doc """
  Enqueues the copy as `enqueue/1` does, for a person who asked for it now: a
  job already waiting for a later time, scheduled or between two attempts, is
  made available instead of adding a second one.

  A running job is no conflict, so one more is added then: the running
  attempt may already have passed the file the person made room for.
  """
  @spec enqueue_now(Rewrite.t()) :: :ok
  def enqueue_now(%Rewrite{} = rewrite) do
    case enqueue(rewrite) do
      {:ok, %Oban.Job{conflict?: false}} -> :ok
      {:ok, %Oban.Job{conflict?: true}} -> run_waiting_now(rewrite)
    end
  end

  # Found by its args: a conflict met at Oban's insert lock carries no job id.
  defp run_waiting_now(%Rewrite{id: rewrite_id, run_id: run_id}) do
    {:ok, _count} =
      [
        worker: __MODULE__,
        args: %{run_id: run_id, rewrite_id: rewrite_id},
        state: [:scheduled, :retryable]
      ]
      |> Oban.Job.query()
      |> Oban.retry_all_jobs()

    :ok
  end

  @impl Oban.Worker
  def timeout(_job), do: to_timeout(minute: 30)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"run_id" => run_id, "rewrite_id" => rewrite_id}})
      when is_integer(run_id) and is_integer(rewrite_id),
      do: TaskFiles.copy(run_id, rewrite_id)

  def perform(%Oban.Job{}), do: :ok
end
