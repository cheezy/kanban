defmodule Kanban.Repo.Migrations.EnqueueThroughputBackfill do
  use Ecto.Migration

  alias Kanban.Metrics.ThroughputRollupWorker

  # Fills the board_daily_throughputs rollup on deploy (W2982), so stored
  # forecasts sample real history without a manual remote-console step. Oban
  # is not running during bin/migrate, so the first backfill chunk is inserted
  # straight into oban_jobs; a running node picks it up, and the chunk that
  # ends the chain enqueues a recompute of every forecast. A database with no
  # completed task gets no job.
  #
  # This calls application code (ThroughputRollupWorker and Throughput), so a
  # later rename of those modules or of the columns they read must keep this
  # migration compiling and replayable on a fresh database.
  def up do
    case ThroughputRollupWorker.insert_deploy_backfill(repo()) do
      {:ok, _job} -> :ok
      :skipped -> :ok
      {:error, changeset} -> raise "backfill job insert failed: #{inspect(changeset.errors)}"
    end
  end

  # Nothing to undo: the job runs once, and the rows it writes are a rebuildable
  # rollup.
  def down, do: :ok
end
