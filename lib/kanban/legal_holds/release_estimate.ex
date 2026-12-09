defmodule Kanban.LegalHolds.ReleaseEstimate do
  @moduledoc """
  About how many archived tasks become deletable when a legal hold is
  released (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §6.6, §13).

  The boards counted are those the hold covers now and no other active hold
  of the Organization covers (`Kanban.LegalHolds.Coverage.released_board_ids/2`).
  On them, the tasks counted are those archived more than the Organization's
  period in force before the release date, as the archived task retention
  estimate counts them
  (`Kanban.Organizations.ArchivedTaskRetention.estimate_deletable/4`). Tasks
  archived, boards moved and holds placed or released before that date can
  change the number, so it is only ever shown as an estimate.

  It takes no scope, so call it only after the caller's own org-admin check;
  `Kanban.LegalHolds.release_estimate/3` does.
  """

  alias Kanban.LegalHolds.Coverage
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.Organizations.ArchivedTaskRetention
  alias Kanban.Organizations.SecurityPolicies

  @doc """
  The estimated count of archived tasks deleted by the first nightly run after
  `release_at`, once `hold` (of `organization_id`) is released.
  """
  @spec count(pos_integer(), LegalHold.t(), DateTime.t()) :: non_neg_integer()
  def count(organization_id, %LegalHold{} = hold, %DateTime{} = release_at) do
    policy = SecurityPolicies.policy_for_organization(organization_id)
    period = {policy.archived_task_retention, policy.archived_task_retention_days}

    ArchivedTaskRetention.estimate_deletable(
      period,
      release_at,
      ArchivedTaskRetention.site_archived_task_retention_days(),
      Coverage.released_board_ids(organization_id, hold)
    )
  end
end
