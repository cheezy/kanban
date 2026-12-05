defmodule Mix.Tasks.Kanban.PurgeReviewedDiffs do
  @shortdoc "Clears stored diffs on tasks that are not awaiting review"

  @moduledoc """
  Clears `changed_files` on every task that holds a diff and is not awaiting
  review, through `Kanban.Tasks.purge_reviewed_diffs/1` (W2990). A task still
  waiting in Review for a human decision keeps its diff.

  The clearing rules in `Kanban.Tasks.ChangedFilesRetention` only stop new
  diffs from outliving a review; this removes the ones stored before them. It
  is idempotent: a second run finds nothing to clear.

  ## Usage

      mix kanban.purge_reviewed_diffs --dry-run
      mix kanban.purge_reviewed_diffs
      mix kanban.purge_reviewed_diffs --batch-size 200

  Always run `--dry-run` first: it prints how many tasks the real run would
  clear and changes nothing. The real run prints that count before it clears,
  then how many it cleared. It clears in batches (`--batch-size`, default
  500, at most 10,000), one short `UPDATE` each, so it never locks the tasks
  table for long.
  It prints counts only, never a diff, a task title or a file path.

  The purge is destructive and cannot be undone. Database backups taken
  before the run still contain the diffs until they expire.

  It starts only the database connection (`Ecto.Migrator.with_repo/2`), not
  the application. In a production release, where Mix is not available, run
  `Kanban.Release.purge_reviewed_diffs/1` with `bin/kanban eval` instead.
  """
  use Mix.Task

  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.ChangedFilesPurge

  @switches [dry_run: :boolean, batch_size: :integer]
  @max_batch_size ChangedFilesPurge.max_batch_size()

  @impl Mix.Task
  def run(args) do
    opts = parse!(args)
    Mix.Task.run("app.config")

    {:ok, :ok, _apps} = Ecto.Migrator.with_repo(Repo, fn _repo -> purge(opts) end)
    :ok
  end

  # The count is printed before anything is cleared, so an operator sees it
  # even if the run is interrupted.
  defp purge(opts) do
    case {ChangedFilesPurge.count(), opts[:dry_run]} do
      {0, _dry_run} ->
        Mix.shell().info("No task holds a diff outside review. Nothing to clear.")

      {matched, true} ->
        Mix.shell().info(
          "Dry run: #{matched} task(s) hold a diff and are not awaiting review. Nothing was changed."
        )

      {matched, false} ->
        Mix.shell().info("#{matched} task(s) hold a diff and are not awaiting review.")
        {:ok, %{cleared: cleared}} = Tasks.purge_reviewed_diffs(opts)
        Mix.shell().info("Cleared the diff on #{cleared} task(s).")
    end
  end

  defp parse!(args) do
    case OptionParser.parse(args, strict: @switches) do
      {opts, [], []} -> validate_batch_size!(Keyword.put_new(opts, :dry_run, false))
      {_opts, rest, invalid} -> fail!("unexpected arguments: #{describe(rest, invalid)}")
    end
  end

  defp validate_batch_size!(opts) do
    case Keyword.fetch(opts, :batch_size) do
      {:ok, size} when size in 1..@max_batch_size//1 -> opts
      {:ok, size} -> fail!("--batch-size must be from 1 to #{@max_batch_size}, got: #{size}")
      :error -> opts
    end
  end

  defp describe(rest, invalid) do
    (Enum.map(invalid, fn {switch, _value} -> switch end) ++ rest) |> Enum.join(" ")
  end

  defp fail!(message) do
    Mix.raise(
      "mix kanban.purge_reviewed_diffs: #{message}. See mix help kanban.purge_reviewed_diffs."
    )
  end
end
