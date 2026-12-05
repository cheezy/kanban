defmodule Kanban.Repo.Migrations.AddCodeDiffsClearedAtToOrganizationSecurityPolicies do
  use Ecto.Migration

  # When the refuse_code_diffs policy last deleted stored diffs (W2991), so a
  # Review task whose diff it deleted is not reported as a lost upload once the
  # policy is turned off again. NULL until the policy first deletes a diff.
  def change do
    alter table(:organization_security_policies) do
      add :code_diffs_cleared_at, :utc_datetime
    end
  end
end
