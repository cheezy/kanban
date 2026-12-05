defmodule Kanban.Repo.Migrations.AddRefuseCodeDiffsToOrganizationSecurityPolicies do
  use Ecto.Migration

  # Refuse all code diffs (W2991): when on, Stride stores no code diff for any
  # of the Organization's boards. Existing policies, and Organizations with no
  # policy row, keep storing diffs as before, so there is nothing to backfill.
  def change do
    alter table(:organization_security_policies) do
      add :refuse_code_diffs, :boolean, null: false, default: false
    end
  end
end
