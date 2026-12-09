defmodule Kanban.AuditLog.LegalHoldPauseTest do
  @moduledoc """
  Audit log retention under an Organization-wide legal hold that pauses it:
  `purge_organization_before/3` and `purge_before/1` keep a paused
  Organization's events, the nightly job records no stream gap for it, and a
  release lets the next run purge. A workspace or board hold never pauses.

  Not async: the hold fixtures and the worker config take locks or global
  state held until the test ends.
  """
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.AuditStreamFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.AuditLog
  alias Kanban.AuditLog.AuditEvent
  alias Kanban.AuditStream.Gap
  alias Kanban.LegalHolds
  alias Kanban.LegalHolds.AuditPause
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Retention.PurgeWorker

  setup do
    original = Application.get_env(:kanban, PurgeWorker)
    stream = Application.get_env(:kanban, Kanban.AuditStream.Retention)
    Application.put_env(:kanban, Kanban.AuditStream.Retention, lease_wait_ms: 0)

    on_exit(fn ->
      restore(PurgeWorker, original)
      restore(Kanban.AuditStream.Retention, stream)
    end)

    Application.put_env(:kanban, PurgeWorker, [])
    :ok
  end

  defp restore(key, nil), do: Application.delete_env(:kanban, key)
  defp restore(key, value), do: Application.put_env(:kanban, key, value)

  defp days_ago(days), do: DateTime.add(DateTime.utc_now(), -days, :day)

  defp insert_at(days_old, organization_id \\ nil) do
    {1, [%{id: id}]} =
      Repo.insert_all(
        AuditEvent,
        [
          %{
            action: "backdated",
            metadata: %{},
            inserted_at: days_ago(days_old),
            organization_id: organization_id
          }
        ],
        returning: [:id]
      )

    id
  end

  defp ids do
    from(e in AuditEvent, where: e.action == "backdated", select: e.id) |> Repo.all()
  end

  defp organization(retention_days \\ nil) do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)

    if retention_days do
      {:ok, _} =
        SecurityPolicies.update_policy(admin, %{
          "audit_retention_days" => to_string(retention_days)
        })
    end

    %{organization: organization, admin: admin}
  end

  defp pausing_hold(ctx),
    do: legal_hold_fixture(ctx.organization, ctx.admin, pauses_audit_retention: true)

  defp run, do: perform_job(PurgeWorker, %{"now" => DateTime.to_iso8601(DateTime.utc_now())})

  describe "AuditPause" do
    test "an active Organization-wide hold that pauses audit retention pauses its Organization only" do
      paused = organization()
      not_paused = organization()
      hold = pausing_hold(paused)
      legal_hold_fixture(not_paused.organization, not_paused.admin)

      assert AuditPause.paused?(paused.organization.id)
      refute AuditPause.paused?(not_paused.organization.id)
      refute AuditPause.paused?(nil)
      assert AuditPause.paused_organization_ids() == [paused.organization.id]
      assert LegalHolds.audit_retention_paused?(paused.organization.id)
      assert LegalHolds.audit_paused_organization_ids() == [paused.organization.id]

      release_legal_hold_fixture(hold, paused.admin)

      refute AuditPause.paused?(paused.organization.id)
      assert AuditPause.paused_organization_ids() == []
    end
  end

  describe "purge_organization_before/3" do
    test "purge_organization_before/3 deletes nothing for an Organization whose Organization-wide hold pauses audit retention" do
      ctx = organization()
      pausing_hold(ctx)
      old = insert_at(200, ctx.organization.id)

      assert AuditLog.purge_organization_before(ctx.organization.id, days_ago(120), 100) ==
               {:ok, 0}

      assert old in ids()
    end

    test "releasing the pausing hold lets the next run purge what is past the period" do
      ctx = organization(120)
      hold = pausing_hold(ctx)
      old = insert_at(200, ctx.organization.id)
      recent = insert_at(10, ctx.organization.id)

      assert :ok = run()
      assert old in ids()

      due_release_request_fixture(hold, ctx.admin)
      assert :ok = run()

      refute old in ids()
      assert recent in ids()
    end

    test "a paused Organization's stream destinations record no retention gap" do
      ctx = organization(120)
      destination = destination_fixture(ctx.organization, :https)
      pausing_hold(ctx)
      old = insert_at(200, ctx.organization.id)

      assert :ok = run()

      assert old in ids()
      assert from(g in Gap, where: g.destination_id == ^destination.id) |> Repo.all() == []
    end
  end

  describe "purge_before/1" do
    test "purge_before/1 skips a paused Organization's events and purges the others and those with no Organization" do
      paused = organization()
      other = organization()
      pausing_hold(paused)
      paused_old = insert_at(400, paused.organization.id)
      other_old = insert_at(400, other.organization.id)
      site_old = insert_at(400)
      recent = insert_at(10)

      assert 120 |> days_ago() |> AuditLog.purge_before() == {:ok, 2}

      assert Enum.sort(ids()) == Enum.sort([paused_old, recent])
      refute other_old in ids()
      refute site_old in ids()
    end

    test "purge_before/1 with a pause still refuses a cutoff inside the floor and removes nothing" do
      paused = organization()
      pausing_hold(paused)
      old = insert_at(400)

      assert 10 |> days_ago() |> AuditLog.purge_before() == {:error, :cutoff_too_recent}
      assert old in ids()
    end

    test "a workspace or board hold never pauses audit retention" do
      ctx = organization()
      legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :workspace, scope_id: 1)
      legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :board, scope_id: 1)
      old = insert_at(400, ctx.organization.id)

      refute LegalHolds.audit_retention_paused?(ctx.organization.id)

      assert AuditLog.purge_organization_before(ctx.organization.id, days_ago(120), 100) ==
               {:ok, 1}

      refute old in ids()
    end
  end
end
