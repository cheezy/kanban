defmodule Kanban.LegalHolds.CustodianRemovedTest do
  @moduledoc """
  `Kanban.LegalHolds.record_custodian_removed/1` (W2881): one
  `legal_hold_custodian_removed` event per Organization with an active hold
  that the user belongs to, by membership or as its managed account.
  """
  # async: false because the log-line test lowers the global Logger level to
  # :info (test config keeps it at :warning), as Kanban.AuditLogTest does.
  use Kanban.DataCase, async: false

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.LegalHolds

  @action "legal_hold_custodian_removed"

  defp custodian_events, do: AuditLog.list_events([action: @action], order: :asc)

  defp held_organization(placed_by, attrs \\ %{}) do
    organization = organization_fixture()
    legal_hold_fixture(organization, placed_by, attrs)
    organization
  end

  describe "record_custodian_removed/1" do
    test "records one event per Organization with an active hold, with the user id, name and email" do
      org_admin = user_fixture()
      user = user_fixture(%{name: "Pat Author"})

      organization = held_organization(org_admin)
      # A second active hold, a board hold only: still one event for the Organization.
      legal_hold_fixture(organization, org_admin, scope_type: :board, scope_id: 1)
      organization_member_fixture(organization, user)

      # An Organization with no hold at all gets nothing.
      organization_member_fixture(organization_fixture(), user_fixture())

      assert :ok = LegalHolds.record_custodian_removed(user)

      assert [event] = custodian_events()
      assert event.organization_id == organization.id
      assert event.actor_user_id == nil

      assert event.metadata == %{
               "organization_id" => organization.id,
               "removed_user_id" => user.id,
               "removed_user_name" => "Pat Author",
               "email" => user.email
             }

      refute Map.has_key?(event.metadata, "user_id")
    end

    test "records nothing when the Organization's only hold is released" do
      org_admin = user_fixture()
      user = user_fixture()
      organization = organization_fixture()
      released_legal_hold_fixture(organization, org_admin)
      organization_member_fixture(organization, user)

      assert :ok = LegalHolds.record_custodian_removed(user)
      assert custodian_events() == []
    end

    test "records the event for the managing Organization of a SCIM-deprovisioned managed account" do
      organization = held_organization(user_fixture())

      # Managed by the Organization, with no membership row left.
      user =
        user_fixture()
        |> User.managed_by_changeset(organization.id)
        |> Repo.update!()

      assert :ok = LegalHolds.record_custodian_removed(user)

      assert [event] = custodian_events()
      assert event.organization_id == organization.id
      assert event.metadata["removed_user_id"] == user.id
    end

    test "records nothing for a user in no Organization, and stores a nil name as nil" do
      _held = held_organization(user_fixture())
      loner = user_fixture()

      assert :ok = LegalHolds.record_custodian_removed(loner)
      assert custodian_events() == []

      organization = held_organization(user_fixture())
      unnamed = user_fixture()
      assert unnamed.name == nil
      organization_member_fixture(organization, unnamed)

      assert :ok = LegalHolds.record_custodian_removed(unnamed)

      assert [event] = custodian_events()
      assert Map.fetch(event.metadata, "removed_user_name") == {:ok, nil}
      assert event.metadata["removed_user_id"] == unnamed.id
    end

    test "telemetry carries organization_id and removed_user_id only, and the security_audit log line carries no name or email" do
      organization = held_organization(user_fixture())
      user = user_fixture(%{name: "Quinn Custodian"})
      organization_member_fixture(organization, user)

      attach_telemetry([:kanban, :audit, :legal_hold_custodian_removed])
      original = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: original) end)

      log =
        capture_log(
          [
            level: :info,
            colors: [enabled: false],
            format: "$message $metadata\n",
            metadata: [
              :audit_event,
              :organization_id,
              :removed_user_id,
              :removed_user_name,
              :email
            ]
          ],
          fn -> LegalHolds.record_custodian_removed(user) end
        )

      assert_receive {:telemetry_event, [:kanban, :audit, :legal_hold_custodian_removed],
                      %{count: 1}, metadata}

      assert metadata == %{organization_id: organization.id, removed_user_id: user.id}

      assert log =~ "security_audit"
      assert log =~ "audit_event=legal_hold_custodian_removed"
      assert log =~ "removed_user_id=#{user.id}"
      refute log =~ "Quinn Custodian"
      refute log =~ user.email
      refute log =~ "removed_user_name"

      # The audit row keeps both.
      assert [%{metadata: %{"removed_user_name" => "Quinn Custodian", "email" => email}}] =
               custodian_events()

      assert email == user.email
    end
  end
end
