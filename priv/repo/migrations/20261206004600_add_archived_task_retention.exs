defmodule Kanban.Repo.Migrations.AddArchivedTaskRetention do
  use Ecto.Migration

  # Archived task retention (W2868, RETENTION-AND-LEGAL-HOLD-DESIGN.md §9.1).
  #
  # The period in force is one of site, forever or days, with 30 to 3650 days
  # set exactly when the choice is days. A shorter period waits as a pending
  # choice with the moment it applies; those pending columns are all set or
  # all empty. archived_task_retention_requested_by_id need not be set with a
  # pending change, because deleting the requester's account clears it on its
  # own, but it must be empty when nothing is pending.
  #
  # boards.organization_joined_at will be set by BoardMoves when a board moves
  # into an Organization (R3); nothing sets it yet. It is not backfilled: boards already in an Organization
  # get no join grace (§5.2).
  def change do
    add_policy_columns()
    create_choice_constraints()
    create_days_constraints()
    create_pending_complete_constraint()

    alter table(:boards) do
      add :organization_joined_at, :utc_datetime
    end
  end

  defp add_policy_columns do
    alter table(:organization_security_policies) do
      add :archived_task_retention, :string, null: false, default: "site"
      add :archived_task_retention_days, :integer
      add :pending_archived_task_retention, :string
      add :pending_archived_task_retention_days, :integer
      add :archived_task_retention_effective_at, :utc_datetime
      # Named explicitly: the generated names pass Postgres's 63-byte limit.
      add :archived_task_retention_requested_by_id,
          references(:users,
            on_delete: :nilify_all,
            name: :organization_security_policies_retention_requested_by_fkey
          )
    end

    create index(:organization_security_policies, [:archived_task_retention_requested_by_id],
             name: :organization_security_policies_retention_requested_by_index
           )
  end

  defp create_choice_constraints do
    create constraint(:organization_security_policies, :archived_task_retention_choice,
             check: "archived_task_retention IN ('site', 'forever', 'days')"
           )

    create constraint(:organization_security_policies, :pending_archived_task_retention_choice,
             check:
               "pending_archived_task_retention IS NULL OR " <>
                 "pending_archived_task_retention IN ('site', 'forever', 'days')"
           )
  end

  # IS NOT NULL is spelled out: a NULL inside BETWEEN makes the whole check
  # NULL, which Postgres treats as passing.
  defp create_days_constraints do
    create constraint(:organization_security_policies, :archived_task_retention_days_rule,
             check:
               "(archived_task_retention = 'days' AND archived_task_retention_days IS NOT NULL " <>
                 "AND archived_task_retention_days BETWEEN 30 AND 3650) OR " <>
                 "(archived_task_retention IS DISTINCT FROM 'days' " <>
                 "AND archived_task_retention_days IS NULL)"
           )

    create constraint(:organization_security_policies, :pending_archived_task_retention_days_rule,
             check:
               "(pending_archived_task_retention = 'days' " <>
                 "AND pending_archived_task_retention_days IS NOT NULL " <>
                 "AND pending_archived_task_retention_days BETWEEN 30 AND 3650) OR " <>
                 "(pending_archived_task_retention IS DISTINCT FROM 'days' " <>
                 "AND pending_archived_task_retention_days IS NULL)"
           )
  end

  defp create_pending_complete_constraint do
    create constraint(:organization_security_policies, :pending_archived_task_retention_complete,
             check:
               "(pending_archived_task_retention IS NULL " <>
                 "AND pending_archived_task_retention_days IS NULL " <>
                 "AND archived_task_retention_effective_at IS NULL " <>
                 "AND archived_task_retention_requested_by_id IS NULL) OR " <>
                 "(pending_archived_task_retention IS NOT NULL " <>
                 "AND archived_task_retention_effective_at IS NOT NULL)"
           )
  end
end
