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
  alias Kanban.LegalHolds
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

  describe "legal hold emails" do
    setup ctx do
      %{scope: user_scope_fixture(ctx.admin)}
    end

    defp hold_attrs(ctx) do
      %{
        matter_name: "Secret matter",
        reason: "Secret reason",
        scope_type: :organization,
        scope_id: ctx.organization.id,
        pauses_audit_retention: true
      }
    end

    test "queues one hold email per enabled org-admin inside the change's transaction, and none when it rolls back",
         ctx do
      assert {:error, :undo} =
               Repo.transact(fn ->
                 {:ok, _hold} = LegalHolds.place_hold(ctx.scope, hold_attrs(ctx))
                 assert length(jobs()) == 2
                 {:error, :undo}
               end)

      assert jobs() == []

      {:ok, hold} = LegalHolds.place_hold(ctx.scope, hold_attrs(ctx))
      placed = jobs()

      assert placed |> Enum.map(& &1.args["user_id"]) |> Enum.sort() ==
               Enum.sort([ctx.admin.id, ctx.other_admin.id])

      assert Enum.all?(placed, &(&1.args["kind"] == "hold_placed"))
      assert Enum.all?(placed, &(&1.args["details"] == %{"hold_id" => hold.id}))

      Repo.delete_all(Oban.Job)
      {:ok, request} = LegalHolds.request_release(ctx.scope, hold.id, %{note: "Secret note"})
      [requested | _rest] = jobs()
      assert length(jobs()) == 2
      assert requested.args["kind"] == "release_requested"
      assert requested.args["details"]["release_request_id"] == request.id

      Repo.delete_all(Oban.Job)
      {:ok, _cancelled} = LegalHolds.cancel_release(ctx.scope, hold.id)
      assert jobs() |> Enum.map(& &1.args["kind"]) == ["release_cancelled", "release_cancelled"]
    end

    test "job args hold only ids, periods, dates and counts, never the matter name, reason or note",
         ctx do
      {:ok, hold} = LegalHolds.place_hold(ctx.scope, hold_attrs(ctx))
      {:ok, _request} = LegalHolds.request_release(ctx.scope, hold.id, %{note: "Secret note"})

      :ok =
        LegalHoldAlerts.enqueue(:release_applied, ctx.organization.id, nil, %{
          hold_id: hold.id,
          release_request_id: -1,
          matter_name: "Secret matter",
          reason: "Secret reason",
          note: "Secret note"
        })

      for job <- jobs() do
        assert job.args["details"]
               |> Map.keys()
               |> MapSet.new()
               |> MapSet.subset?(MapSet.new(~w(hold_id release_request_id effective_at)))

        serialized = inspect(job.args)
        refute serialized =~ "Secret"

        for user <- [ctx.admin, ctx.other_admin, ctx.member] do
          refute serialized =~ user.email
        end
      end

      applied = Enum.filter(jobs(), &(&1.args["kind"] == "release_applied"))
      assert Enum.all?(applied, &(&1.args["details"] == %{"hold_id" => hold.id}))
    end
  end

  describe "period_value/1" do
    test "writes a period as site, forever or the number of days" do
      assert LegalHoldAlerts.period_value({:site, nil}) == "site"
      assert LegalHoldAlerts.period_value({:forever, nil}) == "forever"
      assert LegalHoldAlerts.period_value({:days, 45}) == 45
    end
  end

  test "kinds/0 lists the retention change and legal hold kinds" do
    assert LegalHoldAlerts.kinds() == [
             :retention_change_scheduled,
             :retention_change_replaced,
             :retention_change_cancelled,
             :retention_change_applied,
             :hold_placed,
             :release_requested,
             :release_cancelled,
             :release_applied
           ]
  end
end
