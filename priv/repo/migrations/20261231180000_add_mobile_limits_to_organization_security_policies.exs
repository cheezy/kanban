defmodule Kanban.Repo.Migrations.AddMobileLimitsToOrganizationSecurityPolicies do
  @moduledoc """
  The largest change, in files and in changed lines, a phone and a tablet may
  approve on an Organization's boards.

  Each column is nullable with no default: empty keeps Stride's own rule, so
  nothing changes for an Organization that sets none and there is nothing to
  backfill. Zero means that kind of device cannot approve. The upper bounds are
  far above any change a person reviews; they only keep a mistyped number out.

  The table holds at most one row per Organization, so the constraints are
  checked against the existing rows here. The `lock_timeout` keeps a waiting lock
  from queueing every request behind it; when it runs out, nothing has changed
  and the migration can be run again.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def change do
    alter table(:organization_security_policies) do
      add :phone_max_files, :integer
      add :phone_max_lines, :integer
      add :tablet_max_files, :integer
      add :tablet_max_lines, :integer
    end

    create constraint(:organization_security_policies, :phone_max_files_range,
             check: "phone_max_files IS NULL OR phone_max_files BETWEEN 0 AND 10000"
           )

    create constraint(:organization_security_policies, :phone_max_lines_range,
             check: "phone_max_lines IS NULL OR phone_max_lines BETWEEN 0 AND 1000000"
           )

    create constraint(:organization_security_policies, :tablet_max_files_range,
             check: "tablet_max_files IS NULL OR tablet_max_files BETWEEN 0 AND 10000"
           )

    create constraint(:organization_security_policies, :tablet_max_lines_range,
             check: "tablet_max_lines IS NULL OR tablet_max_lines BETWEEN 0 AND 1000000"
           )
  end
end
