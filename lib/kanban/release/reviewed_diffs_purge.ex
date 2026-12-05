defmodule Kanban.Release.ReviewedDiffsPurge do
  @moduledoc """
  The release path behind `Kanban.Release.purge_reviewed_diffs/1` (W2990): the
  counterpart of `mix kanban.purge_reviewed_diffs`, which a release cannot run.

  It lives in its own module so `Kanban.Release`, already past 500 lines,
  only delegates to it.
  """

  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.ChangedFilesPurge

  require Logger

  @doc """
  Runs `Kanban.Tasks.purge_reviewed_diffs/1` with `opts` through the app Repo,
  logs one line of counts and returns its result. See
  `Kanban.Tasks.ChangedFilesPurge.purge/1` for the options.
  """
  @spec run(keyword()) :: {:ok, ChangedFilesPurge.result()}
  def run(opts \\ []) do
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(:kanban)

    {:ok, {:ok, counts} = result, _} =
      Ecto.Migrator.with_repo(Repo, fn _repo -> Tasks.purge_reviewed_diffs(opts) end)

    Logger.info(
      "reviewed_diffs_purged dry_run=#{Keyword.get(opts, :dry_run, false)} " <>
        "matched=#{counts.matched} cleared=#{counts.cleared}"
    )

    result
  end
end
