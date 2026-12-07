defmodule Kanban.Organizations.ArchivedTaskRetention.NightlyApply do
  @moduledoc """
  Applies an Organization's waiting archived task retention change once its
  7 days are up (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §5.2, §5.3;
  D13, D21), for `Kanban.Retention.PurgeWorker`, which calls it before it
  deletes any archived task, so the new period applies from its first night.
  Reached through `Kanban.Organizations.ArchivedTaskRetention`.

  Each change is applied in its own transaction: it locks the policy row and
  re-checks that the change still waits and is due (so two overlapping runs
  apply it once, and a change cancelled in between is left alone), moves the
  waiting choice into force, clears the waiting columns, records
  `archived_task_retention_change_applied` (`organization_id`,
  `from_period`, `to_period`, no actor) and queues the took-effect email
  (`:retention_change_applied`) to every enabled org-admin, with the period
  now in force and about how many archived tasks this run deletes, counted
  then with the join grace (`Kanban.Organizations.ArchivedTaskCutoffs`). Any
  failure rolls all of it back, so no change applies silently and no email
  describes one that did not happen; the next night tries again.
  """

  import Ecto.Query, warn: false

  alias Kanban.AuditLog
  alias Kanban.Notifications
  alias Kanban.Notifications.LegalHoldAlerts
  alias Kanban.Organizations.ArchivedTaskCutoffs
  alias Kanban.Organizations.ArchivedTaskRetention
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit

  @doc """
  The ids of the Organizations whose waiting change is due at `now`: its
  `archived_task_retention_effective_at` is at or before `now`. Ordered by id.
  """
  @spec list_due(DateTime.t()) :: [pos_integer()]
  def list_due(%DateTime{} = now) do
    now = DateTime.truncate(now, :second)

    from(p in SecurityPolicy,
      where: not is_nil(p.pending_archived_task_retention),
      where: p.archived_task_retention_effective_at <= ^now,
      order_by: p.organization_id,
      select: p.organization_id
    )
    |> Repo.all()
  end

  @doc """
  Applies the Organization's waiting change when it is still due at `now`,
  in one transaction. Returns `{:ok, :applied}`, `{:ok, :not_due}` when,
  under the lock, no change waits or it is not yet due, or
  `{:error, reason}` with nothing written or emailed.
  """
  @spec apply_due(pos_integer(), DateTime.t()) ::
          {:ok, :applied | :not_due} | {:error, term()}
  def apply_due(organization_id, %DateTime{} = now) when is_integer(organization_id) do
    now = DateTime.truncate(now, :second)

    # Telemetry from the audit event is held until the transaction commits.
    AfterCommit.after_commit(fn ->
      Repo.transact(fn ->
        policy = SecurityPolicies.locked_policy(organization_id)

        if due?(policy, now),
          do: apply_waiting(policy, now),
          else: {:ok, :not_due}
      end)
    end)
  end

  defp due?(%SecurityPolicy{id: nil}, _now), do: false
  defp due?(%SecurityPolicy{pending_archived_task_retention: nil}, _now), do: false

  defp due?(%SecurityPolicy{archived_task_retention_effective_at: at}, now),
    do: DateTime.compare(at, now) != :gt

  defp apply_waiting(policy, now) do
    from = in_force(policy)
    to = pending(policy)

    with {:ok, applied} <- put_in_force(policy, to),
         {:ok, _cleared} <- clear_pending(applied),
         :ok <- record_applied(policy.organization_id, from, to),
         :ok <-
           Notifications.enqueue_legal_hold_email(
             :retention_change_applied,
             policy.organization_id,
             nil,
             %{from_period: from, to_period: to, estimated_count: count(policy, to, now)}
           ) do
      {:ok, :applied}
    end
  end

  # updated_by_id is left as it is: Stride applies the change, not a person.
  defp put_in_force(policy, {choice, days}) do
    policy
    |> SecurityPolicy.archived_task_retention_changeset(%{
      archived_task_retention: choice,
      archived_task_retention_days: days
    })
    |> Repo.update()
  end

  defp clear_pending(policy) do
    policy
    |> SecurityPolicy.pending_archived_task_retention_changeset(%{
      pending_archived_task_retention: nil
    })
    |> Repo.update()
  end

  # What this run deletes under the period now in force, with the join grace.
  defp count(policy, to, now) do
    policy.organization_id
    |> ArchivedTaskCutoffs.organization_groups(
      to,
      ArchivedTaskRetention.site_archived_task_retention_days(),
      now
    )
    |> ArchivedTaskCutoffs.count()
  end

  # Stride applies it, so the event has no actor.
  defp record_applied(organization_id, from, to) do
    AuditLog.event(:archived_task_retention_change_applied,
      organization_id: organization_id,
      from_period: LegalHoldAlerts.period_value(from),
      to_period: LegalHoldAlerts.period_value(to)
    )
  end

  defp in_force(policy), do: {policy.archived_task_retention, policy.archived_task_retention_days}

  defp pending(policy),
    do: {policy.pending_archived_task_retention, policy.pending_archived_task_retention_days}
end
