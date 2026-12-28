defmodule Kanban.Imports.Workers.CleanupWorker do
  @moduledoc """
  Daily housekeeping for Jira imports
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 5.3 and 17), run by the
  Oban Cron plugin on the `:maintenance` queue.

  Each run, through `Kanban.Imports.Retention`:

    * purges the staged items of every run imported more than
      `:staging_keep_days` (default 14) ago, keeping what its report counts,
      and of every failed, cancelled or undone run;
    * deletes what the report of a failed run counts once that is as old;
    * deletes the Jira data archive of every failed, cancelled or undone run
      that still has one;
    * deletes the stored API token of every connection not used for
      `:credential_idle_days` (default 30), writing an
      `import_connection_deleted` audit event with reason `expired` and no
      user for each.

  Then, through `Kanban.Imports.Importing.give_up_stranded/0`, it gives up
  every board of an importing run whose job is gone, so the run settles
  instead of staying importing for good, and through
  `Kanban.Imports.Fetch.give_up_stranded/0` every fetching run whose job is
  gone.

  Last, through `Kanban.Imports.Rewrite.FileCopy.requeue_stranded/1`, it
  enqueues again the file copy of every rewrite left `preparing` whose job is
  gone, so its bundle is still frozen, and through
  `Kanban.Imports.Rewrite.TaskFiles.requeue_stranded/1` the copy onto tasks
  of every signed-off rewrite that still holds files. Through
  `Kanban.Imports.Attachments.Stranded.requeue/1` it does the same for every
  imported board with a file neither copied nor listed with a reason.

  Its one log line counts what each step did. Settings come from
  `config :kanban, Kanban.Imports.Workers.CleanupWorker`. A `"now"` ISO 8601
  job argument replaces the current time, for tests.
  """

  # A run that fails is simply re-run by the next daily tick.
  use Oban.Worker, queue: :maintenance, max_attempts: 1

  alias Kanban.Imports.Attachments.Stranded
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Importing
  alias Kanban.Imports.Retention
  alias Kanban.Imports.Rewrite.FileCopy
  alias Kanban.Imports.Rewrite.TaskFiles

  require Logger

  @default_staging_keep_days 14
  @default_credential_idle_days 30

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    now = run_time(args)
    settings = Application.get_env(:kanban, __MODULE__, [])

    {purged, reports} = purge_staging(now, settings)
    archives = Retention.purge_archives()
    expired = expire_credentials(now, settings)
    stranded = Importing.give_up_stranded()
    fetches = Fetch.give_up_stranded()

    requeued =
      FileCopy.requeue_stranded(now) + TaskFiles.requeue_stranded(now) + Stranded.requeue(now)

    Logger.info(
      "Jira import cleanup: #{purged} staged items purged, " <>
        "#{reports} report rows of failed runs deleted, #{archives} archives deleted, " <>
        "#{expired} credentials expired, " <>
        "#{stranded} stranded boards and #{fetches} stranded fetches given up, " <>
        "#{requeued} file copies enqueued again"
    )

    :ok
  end

  # With what the reports of failed runs keep of theirs.
  defp purge_staging(now, settings) do
    keep_days = Keyword.get(settings, :staging_keep_days, @default_staging_keep_days)
    {Retention.purge_staging(now, keep_days), Retention.purge_failed_reports(now, keep_days)}
  end

  defp expire_credentials(now, settings) do
    idle_days = Keyword.get(settings, :credential_idle_days, @default_credential_idle_days)
    Retention.expire_credentials(now, idle_days)
  end

  defp run_time(%{"now" => iso}) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, datetime, _offset} -> DateTime.truncate(datetime, :second)
      _error -> DateTime.utc_now(:second)
    end
  end

  defp run_time(_args), do: DateTime.utc_now(:second)
end
