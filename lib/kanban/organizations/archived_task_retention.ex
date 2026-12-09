defmodule Kanban.Organizations.ArchivedTaskRetention do
  @moduledoc """
  The rules for changing how long an Organization keeps archived tasks
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §5.1, §5.3; D7, D12),
  reached through `Kanban.Organizations.SecurityPolicies`'
  `set_archived_task_retention/2`, `cancel_archived_task_retention_change/1`
  and `preview_archived_task_retention/2`.

  Only an enabled org-admin changes the setting, and only their own
  Organization's: the Organization comes from the actor's membership and the
  role is re-read from the database on every call, as for
  `SecurityPolicies.update_policy/2`. Each change runs in one transaction
  that locks the policy row (inserting it when missing), so two saves are
  serialised, and its audit events and email jobs are written in the same
  transaction: they commit or roll back together.

  ## Which period is longer

  Periods are compared by the period each would apply now, never by the raw
  choice. `:forever`, and `:site` while the site setting
  `archived_task_retention_days` is unset, are the longest; `:site` with it
  set counts as that many days. So choosing `:forever` while following an
  unset site setting changes nothing.

  ## The rules

    * No change waits, and the new choice is no shorter: it applies at once
      and records `archived_task_retention_changed`, with no email. A choice
      equal to the one in force writes and records nothing.
    * No change waits, and the new choice is shorter: it waits 7 days as the
      pending change, with who asked, records
      `archived_task_retention_change_scheduled` with the estimated count and
      emails every enabled org-admin.
    * A change waits, and the new choice is shorter than the period in force:
      it replaces the waiting one and the 7 days start again from now,
      recorded as scheduled and emailed as replaced.
    * A change waits, and the new choice is no shorter: the waiting change is
      cancelled and the new choice applies at once, recording
      `archived_task_retention_change_cancelled` and (when the period in
      force changes) `archived_task_retention_changed`, emailed as replaced.
    * Cancelling clears the waiting change, records
      `archived_task_retention_change_cancelled` and emails; with nothing
      waiting it returns `{:error, :no_pending_change}`.

  ## The nightly apply

  `Kanban.Retention.PurgeWorker` applies every change whose date has come
  (`list_due/1`, `apply_due/2`, in
  `Kanban.Organizations.ArchivedTaskRetention.NightlyApply`) before it
  deletes any archived task, each in its own transaction that locks the
  policy row and re-checks that the change still waits and is due, so two
  overlapping runs apply it once. The transaction moves the waiting choice
  into force, clears it, records `archived_task_retention_change_applied`
  with no actor and emails every enabled org-admin about how many archived
  tasks that run deletes, counted then with the join grace
  (`Kanban.Organizations.ArchivedTaskCutoffs`). A failure rolls all of it
  back, and the next night tries again.

  The estimate counts the archived tasks on the Organization's boards that
  the purge would select with a cutoff of the effective date minus the new
  period (`Kanban.Archives.count_archived_before/2`). In audit metadata and
  email job args a period is `"site"`, `"forever"` or the number of days.
  """

  import Ecto.Query, warn: false

  alias Ecto.Changeset
  alias Kanban.Accounts.User
  alias Kanban.Archives
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.Notifications
  alias Kanban.Notifications.LegalHoldAlerts
  alias Kanban.Organizations.ArchivedTaskCutoffs
  alias Kanban.Organizations.CodeDiffPolicy
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Workspaces.Workspace

  @seconds_per_day 24 * 60 * 60
  @wait_seconds 7 * @seconds_per_day

  @typedoc "A period: its choice and, for `:days`, its days."
  @type period :: {:site | :forever | :days, pos_integer() | nil}

  @typedoc "What `preview/3` reports."
  @type preview :: %{
          outcome: :at_once | :scheduled,
          effective_at: DateTime.t(),
          estimated_count: non_neg_integer()
        }

  @doc """
  The site setting `archived_task_retention_days` of
  `Kanban.Retention.PurgeWorker`: a positive number of days, or `nil` when it
  is unset or invalid, as the purge reads it.
  """
  @spec site_archived_task_retention_days() :: pos_integer() | nil
  def site_archived_task_retention_days do
    case :kanban
         |> Application.get_env(Kanban.Retention.PurgeWorker, [])
         |> Keyword.get(:archived_task_retention_days) do
      days when is_integer(days) and days > 0 -> days
      _unset_or_invalid -> nil
    end
  end

  @doc """
  Compares the period `new` with `current` by what each would apply now,
  given the site setting `site_days` (`nil` when unset). Returns `:shorter`,
  `:equal` or `:longer`.
  """
  @spec compare(period(), period(), pos_integer() | nil) :: :shorter | :equal | :longer
  def compare(new, current, site_days) do
    shorter_or_longer(
      ArchivedTaskCutoffs.days_kept(new, site_days),
      ArchivedTaskCutoffs.days_kept(current, site_days)
    )
  end

  defp shorter_or_longer(same, same), do: :equal
  defp shorter_or_longer(:infinity, _current), do: :longer
  defp shorter_or_longer(_new, :infinity), do: :shorter
  defp shorter_or_longer(new, current) when new < current, do: :shorter
  defp shorter_or_longer(_new, _current), do: :longer

  @doc """
  How many days a board keeps archived tasks at `now` under its
  Organization's `period`, with the 7-day join grace from `joined_at`. See
  `Kanban.Organizations.ArchivedTaskCutoffs.board_days/4`.
  """
  @spec effective_days(period(), DateTime.t() | nil, pos_integer() | nil, DateTime.t()) ::
          pos_integer() | :infinity
  defdelegate effective_days(period, joined_at, site_days, now),
    to: ArchivedTaskCutoffs,
    as: :board_days

  @doc "The ids of the boards in the Organization's workspaces, archived ones included."
  @spec organization_board_ids(pos_integer()) :: [pos_integer()]
  def organization_board_ids(organization_id) when is_integer(organization_id) do
    from(b in Board,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      where: w.organization_id == ^organization_id,
      select: b.id
    )
    |> Repo.all()
  end

  @doc """
  Sets the actor's own Organization's archived task retention from `attrs`
  (`archived_task_retention` and, for `:days`, `archived_task_retention_days`)
  under the rules in the moduledoc. `now` is when the change is made.

  Returns `{:ok, policy}`, `{:error, :unauthorized}` with nothing written
  unless `actor` is an enabled org-admin, or `{:error, changeset}` for
  invalid attrs or an email job that could not be queued, with nothing
  written.
  """
  @spec set(User.t(), map(), DateTime.t()) ::
          {:ok, SecurityPolicy.t()} | {:error, :unauthorized} | {:error, Changeset.t()}
  def set(%User{} = actor, attrs, now \\ DateTime.utc_now()) when is_map(attrs) do
    with {:ok, organization_id} <- SecurityPolicies.org_admin_organization_id(actor) do
      ctx = context(actor, organization_id, now)

      in_transaction(fn ->
        policy = lock_policy(organization_id)
        changeset = SecurityPolicy.archived_task_retention_changeset(policy, attrs)

        if changeset.valid?,
          do: decide(policy, changeset, attrs, ctx),
          else: {:error, changeset}
      end)
    end
  end

  @doc """
  Cancels the actor's own Organization's waiting archived task retention
  change. Returns `{:ok, policy}`, `{:error, :no_pending_change}` when none
  waits, `{:error, :unauthorized}`, or `{:error, changeset}` when an email
  job could not be queued; on any error nothing is written or emailed.
  """
  @spec cancel(User.t()) ::
          {:ok, SecurityPolicy.t()}
          | {:error, :unauthorized | :no_pending_change}
          | {:error, Changeset.t()}
  def cancel(%User{} = actor) do
    with {:ok, organization_id} <- SecurityPolicies.org_admin_organization_id(actor) do
      ctx = context(actor, organization_id, DateTime.utc_now())

      in_transaction(fn ->
        policy = lock_policy(organization_id)
        cancel_pending(policy, pending(policy), ctx)
      end)
    end
  end

  @doc """
  What `set/3` would do with `attrs` at `now`, without writing anything:
  `{:ok, %{outcome: :at_once | :scheduled, effective_at, estimated_count}}`.
  `effective_at` is `now` for a change that applies at once, and the
  estimate counts what the new period would delete then. Returns
  `{:error, :unauthorized}` or `{:error, changeset}` like `set/3`.
  """
  @spec preview(User.t(), map(), DateTime.t()) ::
          {:ok, preview()} | {:error, :unauthorized} | {:error, Changeset.t()}
  def preview(%User{} = actor, attrs, now \\ DateTime.utc_now()) when is_map(attrs) do
    with {:ok, organization_id} <- SecurityPolicies.org_admin_organization_id(actor) do
      ctx = context(actor, organization_id, now)
      policy = SecurityPolicies.policy_for_organization(organization_id)
      changeset = SecurityPolicy.archived_task_retention_changeset(policy, attrs)

      if changeset.valid?,
        do: {:ok, preview_outcome(policy, chosen(changeset), ctx)},
        else: {:error, changeset}
    end
  end

  defp preview_outcome(policy, new, ctx) do
    {outcome, effective_at} =
      case compare(new, in_force(policy), ctx.site_days) do
        :shorter -> {:scheduled, effective_at(ctx)}
        _no_shorter -> {:at_once, ctx.now}
      end

    %{
      outcome: outcome,
      effective_at: effective_at,
      estimated_count: estimate(ctx.organization_id, new, effective_at, ctx.site_days)
    }
  end

  @doc "See `Kanban.Organizations.ArchivedTaskRetention.NightlyApply.list_due/1`."
  defdelegate list_due(now), to: Kanban.Organizations.ArchivedTaskRetention.NightlyApply

  @doc "See `Kanban.Organizations.ArchivedTaskRetention.NightlyApply.apply_due/2`."
  defdelegate apply_due(organization_id, now),
    to: Kanban.Organizations.ArchivedTaskRetention.NightlyApply

  # --- set ----------------------------------------------------------------------

  defp decide(policy, changeset, attrs, ctx) do
    new = chosen(changeset)
    waiting = pending(policy)

    case {waiting, compare(new, in_force(policy), ctx.site_days)} do
      {nil, :equal} -> {:ok, policy}
      {nil, :longer} -> apply_at_once(policy, changeset, new, ctx)
      {nil, :shorter} -> schedule(policy, new, :retention_change_scheduled, ctx)
      {_waiting, :shorter} -> schedule(policy, new, :retention_change_replaced, ctx)
      {waiting, comparison} -> replace_at_once(policy, attrs, waiting, new, comparison, ctx)
    end
  end

  defp apply_at_once(policy, changeset, new, ctx) do
    with {:ok, saved} <- write(changeset, ctx) do
      record_changed(ctx, in_force(policy), new)
      {:ok, saved}
    end
  end

  defp schedule(policy, {choice, days} = new, kind, ctx) do
    effective_at = effective_at(ctx)
    count = estimate(ctx.organization_id, new, effective_at, ctx.site_days)

    with {:ok, saved} <- write_pending(policy, choice, days, effective_at, ctx),
         :ok <- record_scheduled(ctx, in_force(policy), new, effective_at, count),
         :ok <-
           Notifications.enqueue_legal_hold_email(kind, ctx.organization_id, ctx.actor, %{
             from_period: in_force(policy),
             replaced_period: pending(policy),
             to_period: new,
             effective_at: effective_at,
             estimated_count: count
           }) do
      {:ok, saved}
    end
  end

  defp write_pending(policy, choice, days, effective_at, ctx) do
    policy
    |> SecurityPolicy.pending_archived_task_retention_changeset(%{
      pending_archived_task_retention: choice,
      pending_archived_task_retention_days: days,
      archived_task_retention_effective_at: effective_at,
      archived_task_retention_requested_by_id: ctx.actor.id
    })
    |> write(ctx)
  end

  # A no-shorter choice while a change waits: the waiting change is cancelled
  # and the choice applies at once. A choice equal to the period in force only
  # cancels, since applying it would change nothing.
  defp replace_at_once(policy, attrs, waiting, new, comparison, ctx) do
    with {:ok, cleared} <- clear_pending(policy, ctx),
         {:ok, saved} <- apply_when_longer(cleared, attrs, comparison, ctx),
         :ok <- record_cancelled(ctx, waiting),
         :ok <- record_changed_when_longer(ctx, comparison, in_force(policy), new),
         :ok <-
           Notifications.enqueue_legal_hold_email(
             :retention_change_replaced,
             ctx.organization_id,
             ctx.actor,
             %{
               from_period: in_force(policy),
               replaced_period: waiting,
               to_period: now_in_force(comparison, policy, new)
             }
           ) do
      {:ok, saved}
    end
  end

  # The period in force after the replacement: an equal choice is not stored,
  # so the email names the period that stays, not the raw choice.
  defp now_in_force(:longer, _policy, new), do: new
  defp now_in_force(:equal, policy, _new), do: in_force(policy)

  defp apply_when_longer(policy, attrs, :longer, ctx),
    do: policy |> SecurityPolicy.archived_task_retention_changeset(attrs) |> write(ctx)

  defp apply_when_longer(policy, _attrs, :equal, _ctx), do: {:ok, policy}

  defp record_changed_when_longer(ctx, :longer, from, to), do: record_changed(ctx, from, to)
  defp record_changed_when_longer(_ctx, :equal, _from, _to), do: :ok

  # --- cancel -------------------------------------------------------------------

  defp cancel_pending(_policy, nil, _ctx), do: {:error, :no_pending_change}

  defp cancel_pending(policy, waiting, ctx) do
    with {:ok, saved} <- clear_pending(policy, ctx),
         :ok <- record_cancelled(ctx, waiting),
         :ok <-
           Notifications.enqueue_legal_hold_email(
             :retention_change_cancelled,
             ctx.organization_id,
             ctx.actor,
             %{from_period: in_force(policy), to_period: waiting}
           ) do
      {:ok, saved}
    end
  end

  # --- shared -------------------------------------------------------------------

  defp context(actor, organization_id, now) do
    %{
      actor: actor,
      organization_id: organization_id,
      now: DateTime.truncate(now, :second),
      site_days: site_archived_task_retention_days()
    }
  end

  # Telemetry from the audit events is held until the transaction commits.
  defp in_transaction(fun), do: AfterCommit.after_commit(fn -> Repo.transact(fun) end)

  # The policy row, locked. With no row yet, FOR UPDATE locks nothing, so the
  # Organization row is locked instead and the policy read again: a
  # concurrent first save waits here and then sees the row the other one
  # committed, rather than both inserting.
  defp lock_policy(organization_id) do
    case SecurityPolicies.locked_policy(organization_id) do
      %SecurityPolicy{id: nil} ->
        CodeDiffPolicy.lock_organization(organization_id)
        SecurityPolicies.locked_policy(organization_id)

      policy ->
        policy
    end
  end

  defp write(changeset, ctx) do
    changeset
    |> Changeset.put_change(:updated_by_id, ctx.actor.id)
    |> Repo.insert_or_update()
  end

  defp clear_pending(policy, ctx) do
    policy
    |> SecurityPolicy.pending_archived_task_retention_changeset(%{
      pending_archived_task_retention: nil
    })
    |> write(ctx)
  end

  defp effective_at(ctx), do: DateTime.add(ctx.now, @wait_seconds, :second)

  defp chosen(changeset),
    do:
      {Changeset.get_field(changeset, :archived_task_retention),
       Changeset.get_field(changeset, :archived_task_retention_days)}

  defp in_force(policy), do: {policy.archived_task_retention, policy.archived_task_retention_days}

  defp pending(%SecurityPolicy{pending_archived_task_retention: nil}), do: nil

  defp pending(policy),
    do: {policy.pending_archived_task_retention, policy.pending_archived_task_retention_days}

  defp estimate(organization_id, new, at, site_days),
    do: estimate_deletable(new, at, site_days, organization_board_ids(organization_id))

  @doc """
  About how many archived tasks on `board_ids` a run at `at` would delete
  under `period`, given the site setting `site_days` (`nil` when unset): those
  archived more than the period's days before `at`. Nothing is deleted under a
  period that applies forever, and the 7-day join grace is not counted, so it
  is an estimate. Legal holds use it for a release's estimate.
  """
  @spec estimate_deletable(period(), DateTime.t(), pos_integer() | nil, [pos_integer()]) ::
          non_neg_integer()
  def estimate_deletable(period, at, site_days, board_ids) when is_list(board_ids) do
    case ArchivedTaskCutoffs.days_kept(period, site_days) do
      :infinity ->
        0

      days ->
        at
        |> DateTime.add(-days * @seconds_per_day, :second)
        |> Archives.count_archived_before(board_ids)
    end
  end

  defp record_changed(ctx, from, to) do
    AuditLog.event(:archived_task_retention_changed,
      user_id: ctx.actor.id,
      organization_id: ctx.organization_id,
      from_period: LegalHoldAlerts.period_value(from),
      to_period: LegalHoldAlerts.period_value(to)
    )
  end

  defp record_scheduled(ctx, from, to, effective_at, count) do
    AuditLog.event(:archived_task_retention_change_scheduled,
      user_id: ctx.actor.id,
      organization_id: ctx.organization_id,
      from_period: LegalHoldAlerts.period_value(from),
      to_period: LegalHoldAlerts.period_value(to),
      effective_at: DateTime.to_iso8601(effective_at),
      estimated_count: count
    )
  end

  defp record_cancelled(ctx, waiting) do
    AuditLog.event(:archived_task_retention_change_cancelled,
      user_id: ctx.actor.id,
      organization_id: ctx.organization_id,
      to_period: LegalHoldAlerts.period_value(waiting)
    )
  end
end
