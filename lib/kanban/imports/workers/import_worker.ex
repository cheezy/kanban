defmodule Kanban.Imports.Workers.ImportWorker do
  @moduledoc """
  Writes one destination board of a Jira import run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 16.3, 16.4 and 16.5),
  on the `imports` queue.

  Enqueued by `Kanban.Imports.Importing.start_import/3`, one job per board,
  with the run's id and the board's container key (its Jira project key) and
  nothing else: the job reads the rest from the database. It:

    1. re-reads the run and re-checks its creator's rights
       (`Kanban.Imports.Importing.check/2`: the `:jira_import` flag, the plan
       and the Organization, as an org-admin who may import), and stops when
       the run is no longer importing or this board is already recorded;
    2. writes the board in one transaction
       (`Kanban.Imports.Writer.write_board/3`), which, after commit, sends
       the board and column telemetry, the access signal and one board
       reload; this job sends nothing more than its own
       `[:kanban, :import, :write]` span around the attempt, with the counts
       it wrote and the outcome, never the key;
    3. builds and freezes the bundles of the board's rewrites, moving each
       from `preparing` to `pending`, or, for one whose issues have files to
       copy, enqueues `Kanban.Imports.Workers.RewriteFileWorker`, which
       freezes it after the copy (`Kanban.Imports.Rewrite.Freeze.after_write/3`;
       a retry whose board is already written does this for what is left);
    4. enqueues `Kanban.Imports.Workers.AttachmentWorker` when an imported
       issue on the board has files, which copies them onto the tasks
       (`Kanban.Imports.Attachments.after_write/3`; a retry whose board is
       already written does the same);
    5. records what the write came to and, for the last board, settles the
       run (`Kanban.Imports.Importing.record/3`), whose broadcast tells the
       run page. The run does not wait for the files. Settling also enqueues
       one refresh of the daily throughput of every board the run wrote done
       work to (`Kanban.Imports.ThroughputRefresh`).

  A refused re-check or a write the writer refuses records the board as
  failed at once: retrying would not help. A write that raises is retried,
  and on its last attempt the board is recorded as failed (`write_failed`)
  before the exception goes on to Oban. A job that never gets that far —
  one that times out on its last attempt (an exit, which `rescue` does not
  catch), or one Lifeline discards after it was left executing — leaves its
  board pending; the daily `Kanban.Imports.Workers.CleanupWorker` gives such
  a board up (`Kanban.Imports.Importing.give_up_stranded/0`), so its run
  settles.

  **A retry never writes a second board.** The job is unique on its run and
  container key over the waiting states, so a second Import cannot queue a
  second job for a board; `executing` is left out so a job orphaned by a
  killed node never blocks it. Before its transaction the writer looks for
  the run's `import_run_boards` row for the container, and that row is
  unique on the run and the container key, so a job whose earlier attempt
  committed writes nothing. `max_attempts` is 3, and the job's timeout stays
  well under Lifeline's 60-minute `rescue_after`, so Lifeline never starts a
  second copy of a long write.
  """

  use Oban.Worker,
    queue: :imports,
    max_attempts: 3,
    unique: [
      period: :infinity,
      fields: [:worker, :args],
      keys: [:run_id, :container_key],
      states: [:available, :scheduled, :retryable]
    ]

  alias Kanban.Imports.Attachments
  alias Kanban.Imports.Importing
  alias Kanban.Imports.Rewrite.Freeze
  alias Kanban.Imports.Writer

  @source :jira_cloud

  @impl Oban.Worker
  def timeout(_job), do: to_timeout(minute: 45)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"run_id" => run_id, "container_key" => key}} = job)
      when is_integer(run_id) and is_binary(key) do
    # Written out in full: the emit-site scan finds a span by its
    # Kanban.Telemetry.span call (test/support/telemetry_source_scan.ex).
    # Counts and ids only: never the container key, which comes from Jira,
    # nor a refusal's changeset.
    Kanban.Telemetry.span(
      [:kanban, :import, :write],
      %{source: @source, run_id: run_id},
      fn ->
        {outcome, measurements, board_id} = run_id |> Importing.check(key) |> write(key)

        {:ok, measurements,
         %{source: @source, run_id: run_id, board_id: board_id, outcome: outcome}}
      end
    )
  rescue
    exception ->
      settle_after_crash(job, run_id, key)
      reraise exception, __STACKTRACE__
  end

  def perform(%Oban.Job{}), do: :ok

  @none %{tasks: 0, comments: 0, warnings: 0}

  defp write({:ok, run, actor}, key) do
    result = Writer.write_board(run, key, actor)
    :ok = Freeze.after_write(run, key, result)
    :ok = Attachments.after_write(run, key, result)
    Importing.record(run, key, result)
    written(result)
  end

  defp write({:fail, run, code}, key) do
    Importing.record(run, key, {:fail, code})
    {:failed, @none, nil}
  end

  defp write(:stop, _key), do: {:skipped, @none, nil}

  # The span's outcome, measurements and board for a result of
  # Kanban.Imports.Writer.write_board/3. tasks counts every task row written,
  # goals included, as task_count does on the run's audit row; warnings
  # counts the comments the write shortened or skipped (restricted or blank
  # after conversion).
  defp written({:ok, %{board: %{id: board_id}} = summary}) do
    %{restricted: restricted, empty: empty} = summary.skipped_comments

    {:written,
     %{
       tasks: summary.goals + summary.tasks,
       comments: summary.comments,
       warnings: summary.shortened_comments + restricted + empty
     }, board_id}
  end

  defp written({:ok, :already_written}), do: {:already_written, @none, nil}
  defp written({:error, _reason}), do: {:failed, @none, nil}

  # A job that raises on its last attempt is discarded; without this its
  # board would stay pending and its run importing.
  defp settle_after_crash(%Oban.Job{attempt: attempt, max_attempts: max}, run_id, key)
       when attempt >= max,
       do: Importing.give_up(run_id, key)

  defp settle_after_crash(_job, _run_id, _key), do: :ok
end
