defmodule Kanban.Imports.ThroughputRefresh do
  @moduledoc """
  Refreshes the daily throughput rollup after a Jira import or its undo
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, the review's M3).

  An import writes done work with its Jira completion dates, which can be
  years old, while the rollup's nightly run covers three days and its weekly
  one 90. So an import, once its last board is written, and an undo each
  enqueue one `Kanban.Metrics.ThroughputRollupWorker` job for the boards that
  hold the run's done work, from its oldest completion through yesterday (the
  rollup never holds today; the nightly run adds it). The boards are read from
  the run's task links, so after an undo they include a board somebody moved
  an imported task to, which keeps that task.

  A run with no done work, or with none completed before today, enqueues no
  refresh.

  Call both functions inside the transaction that settles or undoes the run,
  so the job exists only once it commits.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Forecasts
  alias Kanban.Imports.Run
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Undo.Changes
  alias Kanban.Metrics.ThroughputRollupWorker
  alias Kanban.Repo

  @doc """
  Enqueues the refresh of the throughput the import of `run` wrote. Returns
  `:ok`, whether or not there was anything to refresh.
  """
  @spec enqueue(Run.t()) :: :ok
  def enqueue(%Run{} = run) do
    case done_work(run) do
      [] -> :ok
      [_ | _] = rows -> enqueue_from(Enum.unzip(rows))
    end
  end

  @doc """
  Enqueues the refresh for an undo of `run`, before it deletes the links and
  the run's `boards`, with a recompute of the forecasts of the targets that
  have a goal on one of those boards
  (`Kanban.Forecasts.Worker.enqueue_for_boards/1`): once the goals are gone
  nothing names those targets. Returns `:ok`.
  """
  @spec enqueue_undo(Run.t(), [Changes.board()]) :: :ok
  def enqueue_undo(%Run{} = run, boards) when is_list(boards) do
    :ok = enqueue(run)
    boards |> Enum.map(& &1.id) |> Forecasts.Worker.enqueue_for_boards()
  end

  defp enqueue_from({board_ids, completions}) do
    oldest = completions |> Enum.min(DateTime) |> DateTime.to_date()
    yesterday = Date.add(Date.utc_today(), -1)

    if Date.after?(oldest, yesterday) do
      :ok
    else
      {:ok, _job} = ThroughputRollupWorker.enqueue_boards(board_ids, oldest, yesterday)
      :ok
    end
  end

  # Each board that holds done work of the run with its oldest completion,
  # counting what Kanban.Metrics.Throughput counts: never a goal.
  defp done_work(%Run{id: run_id}) do
    from(l in TaskLink,
      join: t in assoc(l, :task),
      join: c in assoc(t, :column),
      where: l.run_id == ^run_id,
      where: not is_nil(t.completed_at) and t.type != ^:goal,
      group_by: c.board_id,
      select: {c.board_id, min(t.completed_at)}
    )
    |> Repo.all()
  end
end
