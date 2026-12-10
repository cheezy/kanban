defmodule Kanban.Retention.PurgeWorker do
  @moduledoc """
  Daily cron job (`Oban.Plugins.Cron`, every day at 03:47 UTC, on the
  `:maintenance` queue) that applies the data retention settings:

    0. **Legal hold releases** (`Kanban.Retention.LegalHoldSteps`), first, so
       the same run applies retention to what is no longer held: every open
       release request whose `effective_at` has passed is applied, each in
       its own transaction with `legal_hold_released` and the took-effect
       email. One that fails rolls back, emails nobody, is named
       `legal_hold_release:<hold id>` in `failed_steps`, and is tried again
       the next night.
    1. **Organization audit events.** For each Organization whose security
       policy sets `audit_retention_days`
       (`Kanban.Organizations.SecurityPolicies.list_audit_retention/0`), removes
       its audit events older than that through
       `Kanban.AuditLog.purge_organization_before/3`. Organizations without a
       retention period keep everything. For an Organization with audit
       stream destinations the purge runs inside
       `Kanban.AuditStream.Retention.purge/4`, which takes each
       destination's lease first and records as a gap every event a
       destination loses before receiving it. When a lease can't be taken
       within 30 seconds, that Organization's purge is skipped for the day
       and named in `audit_stream_skipped`; the other Organizations and steps
       still run. While an active Organization-wide legal hold pauses audit
       retention, `purge_organization_before/3` deletes nothing for that
       Organization, so its stream destinations record no gap (§6.8).
    2. **Site-level audit events** (rows with no Organization), only when
       `site_audit_retention_days` is set. `config/config.exs` sets 90, the
       period `/privacy` promises; unset keeps them all.
    3. **Archived tasks**, per Organization
       (`Kanban.Organizations.ArchivedTaskCutoffs`), through
       `Kanban.Archives.purge_archived_before/3` with each set of boards and
       its own cutoff (`Kanban.Retention.ArchivedTasks`):
         * first, before anything is deleted, every waiting archived task
           retention change whose date has come is applied, each in its own
           transaction with `archived_task_retention_change_applied` and the
           took-effect email
           (`Kanban.Organizations.ArchivedTaskRetention.apply_due/2`); one
           that fails rolls back, is named
           `archived_task_retention_change:<id>` in `failed_steps`, and is
           tried again the next night;
         * then each Organization's boards use its period in force: `site`
           follows `archived_task_retention_days`, `forever` deletes nothing
           and `days` keeps that many days. A board that joined the
           Organization less than 7 days ago keeps whichever of the site
           setting and the Organization's period is longer. An Organization
           with no policy row follows the site setting. Each Organization is
           its own step, named `archived_tasks:<id>` when it fails, so the
           others still run. A step that fails after some batches still
           counts the rows those batches removed;
         * boards outside every Organization keep `archived_task_retention_days`
           (step `archived_tasks`);
         * a task on a board under an active legal hold is never deleted.
           A hold placed during the run makes the database refuse that
           Organization's next batch; its step ends for the night with what
           it already deleted, and the other Organizations continue.
       Unset, the default, the site setting keeps everything it covers.
       `archived_task_count` is the total removed, `nil` when no board had a
       period (or when the step that reads the Organizations' periods failed
       and no site setting is set), and `archived_task_counts` lists `organization_id`,
       `archived_count` and `held_count` (the archived tasks past the cutoff
       kept because a hold covers their board) for each Organization that
       had tasks removed or kept. While any board had a period, the step
       emits one `[:kanban, :retention, :archived_tasks_purged]` event, with
       `tasks` the total, `held` the total kept by holds, and no
       Organization id. Then the legal hold revisions whose holds were all
       released more than 30 days ago are deleted (§6.5), in batches; a
       failure is named `legal_hold_revisions`.
    4. **Expired SAML sign-in state** (W2246), always: SAML requests and
       replay-cache assertion IDs whose `expires_at` has passed, through
       `Kanban.SSO.SAMLLogin.purge_expired/2`. An assertion ID is kept until
       its assertion has expired, so removing it cannot re-open a replay.
    5. **Unconfirmed release-list signups** (W2905), always: pending
       subscribers whose confirmation link has expired, with their consent
       record and tokens, through `Kanban.Subscribers.purge_unconfirmed/2`.
       The confirmation email promises an unconfirmed address is not added.

  Settings are read at run time from

      config :kanban, Kanban.Retention.PurgeWorker,
        site_audit_retention_days: 90,
        archived_task_retention_days: nil,
        batch_size: 1_000

  An audit retention below the 90-day floor, or a setting that is not a
  positive whole number of days, removes nothing for that step and logs a
  warning, so a mistake can never empty a table; the database purge function
  refuses a cutoff inside the floor as well. Audit cutoffs are taken a few
  minutes further back than the retention period, so a retention of exactly
  the floor is not refused when the app's clock runs ahead of the database's. Every purge removes `batch_size`
  rows per statement and loops until a batch comes back short, so it never
  holds one long lock. Running the job twice removes nothing the second time.

  A step that fails (for example, an Organization purge function the database
  refuses because hardening has not been re-run since it was installed) is
  logged and named in `failed_steps`, and the remaining steps still run.

  Each run records one `retention_purge` audit event with the rows removed per
  Organization, for site-level events, for archived tasks, for SAML
  sign-in state (`saml_count`) and for unconfirmed release-list signups
  (`release_signup_count`), and the ids of the Organizations whose purge
  was skipped for a held lease (`audit_stream_skipped`).
  """

  # A run that fails is simply re-run by the next day's cron tick.
  use Oban.Worker, queue: :maintenance, max_attempts: 1

  alias Kanban.AuditLog
  alias Kanban.AuditLog.Hardening.Purge
  alias Kanban.AuditStream
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Retention.ArchivedTasks
  alias Kanban.Retention.LegalHoldSteps
  alias Kanban.Retention.Step
  alias Kanban.SSO.SAMLLogin
  alias Kanban.Subscribers

  require Logger

  @default_batch_size 1_000
  @seconds_per_day 24 * 60 * 60
  # How far an audit cutoff is moved back, so clock skew between the app and
  # the database cannot put a cutoff at the 90-day floor inside it.
  @clock_skew_allowance_seconds 5 * 60

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    settings = Application.get_env(:kanban, __MODULE__, [])
    now = run_time(args)
    batch_size = batch_size(settings)

    settings
    |> run_steps(now, batch_size)
    |> Enum.reduce(%{failed_steps: [], audit_stream_skipped: []}, &summarize_step/2)
    |> report()

    :ok
  end

  defp run_steps(settings, now, batch_size) do
    # In order: releases first, so the steps after them see what is no
    # longer held.
    [
      {:failures, LegalHoldSteps.apply_due_releases(now)},
      {:organization_counts, purge_organizations(now, batch_size)},
      {:site_count, purge_site(settings, now, batch_size)},
      {:archived_task_count, purge_archived(settings, now, batch_size)},
      {:failures, LegalHoldSteps.purge_revisions(now, batch_size)},
      saml_count: purge_saml(now, batch_size),
      release_signup_count: purge_release_signups(now, batch_size)
    ]
  end

  # A step that adds only failed_steps entries, never a key of its own.
  defp summarize_step({:failures, failures}, summary),
    do: Map.update!(summary, :failed_steps, &(&1 ++ failures))

  defp summarize_step({:archived_task_count, {{total, by_organization}, failures}}, summary) do
    {:archived_task_count, {total, failures}}
    |> summarize_step(summary)
    |> Map.put(:archived_task_counts, ArchivedTasks.counts(by_organization))
  end

  defp summarize_step({key, {count, failures, skipped}}, summary) do
    {key, {count, failures}}
    |> summarize_step(summary)
    |> Map.update!(:audit_stream_skipped, &(&1 ++ skipped))
  end

  defp summarize_step({key, {count, failures}}, summary) do
    summary |> Map.put(key, count) |> Map.update!(:failed_steps, &(&1 ++ failures))
  end

  # --- steps -----------------------------------------------------------------

  defp purge_organizations(now, batch_size) do
    Enum.reduce(SecurityPolicies.list_audit_retention(), {%{}, [], []}, fn policy, acc ->
      policy |> purge_organization(now, batch_size) |> collect_organization(policy, acc)
    end)
  end

  defp purge_organization(%{organization_id: id, audit_retention_days: days}, now, batch_size) do
    case audit_days(days) do
      {:ok, days} ->
        cutoff = audit_cutoff(now, days)

        run_step({:organization, id}, fn ->
          AuditStream.Retention.purge(id, cutoff, &purge_audit(id, cutoff, batch_size, &1))
        end)

      :error ->
        warn_invalid("audit_retention_days for organization #{id}", days)
        :skipped
    end
  end

  defp collect_organization({:ok, removed}, %{organization_id: id}, {counts, failures, skipped}),
    do: {Map.put(counts, to_string(id), removed), failures, skipped}

  defp collect_organization(:error, %{organization_id: id}, {counts, failures, skipped}),
    do: {counts, failures ++ ["organization:#{id}"], skipped}

  defp collect_organization(:lease_held, %{organization_id: id}, {counts, failures, skipped}) do
    Logger.warning(
      "retention purge skipped organization_id=#{id}: an audit stream lease could not be taken"
    )

    {counts, failures, skipped ++ [id]}
  end

  defp collect_organization(:skipped, _policy, acc), do: acc

  defp purge_site(settings, now, batch_size) do
    case Keyword.get(settings, :site_audit_retention_days) do
      nil -> {nil, []}
      value -> purge_site_days(audit_days(value), value, now, batch_size)
    end
  end

  defp purge_site_days({:ok, days}, _value, now, batch_size) do
    case run_step(:site, fn -> purge_audit(nil, audit_cutoff(now, days), batch_size) end) do
      {:ok, removed} -> {removed, []}
      :error -> {nil, ["site"]}
    end
  end

  defp purge_site_days(:error, value, _now, _batch_size) do
    warn_invalid("site_audit_retention_days", value)
    {nil, []}
  end

  defp purge_archived(settings, now, batch_size) do
    settings
    |> Keyword.get(:archived_task_retention_days)
    |> site_archived_days()
    |> ArchivedTasks.run(now, batch_size)
  end

  defp site_archived_days(nil), do: nil
  defp site_archived_days(days) when is_integer(days) and days > 0, do: days

  defp site_archived_days(invalid) do
    warn_invalid("archived_task_retention_days", invalid)
    nil
  end

  defp purge_saml(now, batch_size) do
    case run_step(:saml, fn -> {:ok, SAMLLogin.purge_expired(now, batch_size)} end) do
      {:ok, removed} -> {removed, []}
      :error -> {nil, ["saml"]}
    end
  end

  defp purge_release_signups(now, batch_size) do
    case run_step(:release_signups, fn ->
           {:ok, Subscribers.purge_unconfirmed(now, batch_size)}
         end) do
      {:ok, removed} -> {removed, []}
      :error -> {nil, ["release_signups"]}
    end
  end

  # `keep_alive` runs before each batch: it renews the audit stream leases
  # an Organization's purge holds.
  defp purge_audit(organization_id, cutoff, batch_size, keep_alive \\ &no_op/0, removed \\ 0) do
    keep_alive.()

    organization_id
    |> AuditLog.purge_organization_before(cutoff, batch_size)
    |> purged({organization_id, cutoff, batch_size, keep_alive, removed})
  end

  defp purged({:ok, count}, {_id, _cutoff, batch_size, _keep_alive, removed})
       when count < batch_size,
       do: {:ok, removed + count}

  defp purged({:ok, count}, {id, cutoff, batch_size, keep_alive, removed}),
    do: purge_audit(id, cutoff, batch_size, keep_alive, removed + count)

  defp purged({:error, :cutoff_too_recent}, {id, _cutoff, _batch_size, _keep_alive, removed}),
    do: refused(id, removed)

  defp no_op, do: :ok

  # The database measures the floor from its own clock. audit_cutoff/2 leaves
  # room for clock skew; a refusal beyond that removes nothing, which is safe,
  # and the warning makes it visible.
  defp refused(organization_id, removed) do
    Logger.warning(
      "retention purge refused a cutoff inside the floor organization_id=#{inspect(organization_id)}"
    )

    {:ok, removed}
  end

  defp run_step(step, fun), do: Step.run(step, fun)

  # --- settings --------------------------------------------------------------

  defp audit_days(days) when is_integer(days) do
    if days >= Purge.retention_floor_days(), do: {:ok, days}, else: :error
  end

  defp audit_days(_days), do: :error

  defp cutoff(now, days), do: DateTime.add(now, -days * @seconds_per_day, :second)

  defp audit_cutoff(now, days),
    do: now |> cutoff(days) |> DateTime.add(-@clock_skew_allowance_seconds, :second)

  defp batch_size(settings) do
    case Keyword.get(settings, :batch_size) do
      size when is_integer(size) and size > 0 -> size
      _other -> @default_batch_size
    end
  end

  defp warn_invalid(setting, value) do
    Logger.warning(
      "retention purge skipped: #{setting} must be a whole number of days " <>
        "(at least #{Purge.retention_floor_days()} for audit events), got #{inspect(value)}"
    )
  end

  # "now" (ISO 8601) is a test seam; cron jobs carry empty args.
  defp run_time(%{"now" => iso}) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, datetime, _offset} -> datetime
      _error -> DateTime.utc_now()
    end
  end

  defp run_time(_args), do: DateTime.utc_now()

  defp report(result) do
    AuditLog.event(:retention_purge, Map.to_list(result))

    Logger.info(
      "retention purge: organizations=#{map_size(result.organization_counts)} " <>
        "site=#{inspect(result.site_count)} archived_tasks=#{inspect(result.archived_task_count)} " <>
        "saml=#{inspect(result.saml_count)} " <>
        "release_signups=#{inspect(result.release_signup_count)} " <>
        "audit_stream_skipped=#{length(result.audit_stream_skipped)} " <>
        "failed=#{length(result.failed_steps)}"
    )
  end
end
