defmodule Kanban.Notifications.LegalHoldAlertsTest do
  @moduledoc """
  The fan-out of the retention and legal hold security emails: recipients,
  the caller's transaction, and what the job args may carry.
  """
  use Kanban.DataCase, async: true
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.Accounts.User
  alias Kanban.Notifications
  alias Kanban.Notifications.LegalHoldAlerts
  alias Kanban.Notifications.LegalHoldEmailWorker

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    other_admin = user_fixture()
    disabled_admin = user_fixture()
    member = user_fixture()

    organization_member_fixture(organization, admin, :org_admin)
    organization_member_fixture(organization, other_admin, :org_admin)
    organization_member_fixture(organization, disabled_admin, :org_admin)
    organization_member_fixture(organization, member, :member)

    from(u in User, where: u.id == ^disabled_admin.id)
    |> Repo.update_all(set: [disabled_at: DateTime.utc_now(:second)])

    %{
      organization: organization,
      admin: admin,
      other_admin: other_admin,
      disabled_admin: disabled_admin,
      member: member
    }
  end

  defp jobs, do: all_enqueued(worker: LegalHoldEmailWorker)

  defp scheduled_details do
    %{
      from_period: {:site, nil},
      to_period: {:days, 90},
      effective_at: ~U[2026-12-14 23:59:30Z],
      estimated_count: 12
    }
  end

  describe "enqueue/4" do
    test "inserts one job per enabled org-admin, the actor included, inside the caller's transaction",
         ctx do
      assert {:ok, :ok} =
               Repo.transact(fn ->
                 {:ok,
                  Notifications.enqueue_legal_hold_email(
                    :retention_change_scheduled,
                    ctx.organization.id,
                    ctx.admin,
                    scheduled_details()
                  )}
               end)

      recipients = jobs() |> Enum.map(& &1.args["user_id"]) |> Enum.sort()
      assert recipients == Enum.sort([ctx.admin.id, ctx.other_admin.id])
      assert Enum.all?(jobs(), &(&1.queue == "notifications" and &1.max_attempts == 3))
      assert jobs() |> Enum.map(& &1.args["ref"]) |> Enum.uniq() |> length() == 1
    end

    test "a transaction that rolls back leaves no job", ctx do
      assert {:error, :undo} =
               Repo.transact(fn ->
                 :ok =
                   LegalHoldAlerts.enqueue(
                     :retention_change_cancelled,
                     ctx.organization.id,
                     ctx.admin,
                     %{from_period: {:forever, nil}, to_period: {:days, 30}}
                   )

                 {:error, :undo}
               end)

      assert jobs() == []
    end

    test "an Organization with no enabled org-admin enqueues nothing" do
      empty = organization_fixture()

      assert :ok =
               LegalHoldAlerts.enqueue(:retention_change_cancelled, empty.id, nil, %{
                 from_period: {:site, nil},
                 to_period: {:days, 30}
               })

      assert jobs() == []
    end

    test "job args hold ids, periods, dates and counts only", ctx do
      details =
        Map.merge(scheduled_details(), %{
          replaced_period: {:forever, nil},
          name: "Secret matter",
          email: ctx.member.email,
          note: "free text"
        })

      :ok =
        LegalHoldAlerts.enqueue(
          :retention_change_replaced,
          ctx.organization.id,
          ctx.admin,
          details
        )

      for job <- jobs() do
        assert job.args |> Map.keys() |> Enum.sort() ==
                 ~w(actor_id details kind occurred_at organization_id ref user_id)

        assert job.args["kind"] == "retention_change_replaced"
        assert job.args["actor_id"] == ctx.admin.id
        assert job.args["organization_id"] == ctx.organization.id

        assert job.args["details"] == %{
                 "from_period" => "site",
                 "to_period" => 90,
                 "replaced_period" => "forever",
                 "effective_at" => "2026-12-14T23:59:30Z",
                 "estimated_count" => 12
               }

        serialized = inspect(job.args)

        for user <- [ctx.admin, ctx.other_admin, ctx.member] do
          refute serialized =~ user.email
        end

        refute serialized =~ "Secret matter"
        refute serialized =~ "free text"
      end
    end

    test "a change with no date or count leaves them out, and a nil actor is kept as nil", ctx do
      :ok =
        LegalHoldAlerts.enqueue(:retention_change_cancelled, ctx.organization.id, nil, %{
          from_period: {:days, 365},
          to_period: {:days, 30},
          effective_at: nil,
          estimated_count: -1
        })

      [job | _rest] = jobs()
      assert job.args["actor_id"] == nil
      assert job.args["details"] == %{"from_period" => 365, "to_period" => 30}
    end
  end

  describe "period_value/1" do
    test "writes a period as site, forever or the number of days" do
      assert LegalHoldAlerts.period_value({:site, nil}) == "site"
      assert LegalHoldAlerts.period_value({:forever, nil}) == "forever"
      assert LegalHoldAlerts.period_value({:days, 45}) == 45
    end
  end

  test "kinds/0 lists the retention change kinds" do
    assert LegalHoldAlerts.kinds() == [
             :retention_change_scheduled,
             :retention_change_replaced,
             :retention_change_cancelled,
             :retention_change_applied
           ]
  end
end
