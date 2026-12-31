defmodule Kanban.Organizations.ArchivedTaskRetentionTest do
  @moduledoc """
  The rules for changing an Organization's archived task retention: what
  applies at once, what waits 7 days, replacing and cancelling the waiting
  change, who may do it, and the audit events and emails each step leaves.

  Not async: some tests set the site setting through `Application.put_env/3`,
  and one alters the `oban_jobs` table inside its sandbox transaction.
  """
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.ArchivedTaskRetentionFixtures
  import Kanban.BoardsFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.Accounts.User
  alias Kanban.AuditLog.AuditEvent
  alias Kanban.Boards.Board
  alias Kanban.Notifications.LegalHoldEmailWorker
  alias Kanban.Organizations.ArchivedTaskRetention
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Organizations.SecurityPolicy

  @day 24 * 60 * 60
  @week 7 * @day
  @actions ~w(archived_task_retention_changed archived_task_retention_change_scheduled
              archived_task_retention_change_cancelled)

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

  defp days(n),
    do: %{"archived_task_retention" => "days", "archived_task_retention_days" => "#{n}"}

  defp choice(name), do: %{"archived_task_retention" => name}

  defp policy(organization), do: Repo.get_by(SecurityPolicy, organization_id: organization.id)

  defp events(action \\ nil) do
    actions = if action, do: [action], else: @actions

    from(e in AuditEvent, where: e.action in ^actions, order_by: e.id)
    |> Repo.all()
  end

  defp jobs, do: all_enqueued(worker: LegalHoldEmailWorker)

  defp recipients, do: jobs() |> Enum.map(& &1.args["user_id"]) |> Enum.sort()

  defp ago(now, days), do: DateTime.add(now, -days * @day, :second)

  describe "archived_task_retention_view/1" do
    test "with no policy row it shows the defaults, the site setting and no requester",
         %{organization: organization} do
      put_site_days(90)

      assert %{
               policy: %SecurityPolicy{id: nil, archived_task_retention: :site},
               site_days: 90,
               requester: nil
             } =
               SecurityPolicies.archived_task_retention_view(organization.id)
    end

    test "site days are nil while the site setting is unset", %{organization: organization} do
      put_site_days(nil)
      assert %{site_days: nil} = SecurityPolicies.archived_task_retention_view(organization.id)
    end

    test "a waiting change names who asked", %{organization: organization, admin: admin} do
      {:ok, _} =
        User |> Repo.get!(admin.id) |> Ecto.Changeset.change(name: "Ada Admin") |> Repo.update()

      assert {:ok, _} = SecurityPolicies.set_archived_task_retention(admin, days(30))

      assert %{requester: {:user, "Ada Admin"}, policy: %{pending_archived_task_retention: :days}} =
               SecurityPolicies.archived_task_retention_view(organization.id)
    end

    test "a requester with no name is shown by email", %{organization: organization, admin: admin} do
      {:ok, _} = User |> Repo.get!(admin.id) |> Ecto.Changeset.change(name: nil) |> Repo.update()
      assert {:ok, _} = SecurityPolicies.set_archived_task_retention(admin, days(30))

      assert %{requester: {:user, email}} =
               SecurityPolicies.archived_task_retention_view(organization.id)

      assert email == admin.email
    end

    test "a waiting change whose requester was deleted shows a deleted account",
         %{organization: organization, admin: admin} do
      assert {:ok, _} = SecurityPolicies.set_archived_task_retention(admin, days(30))

      from(p in SecurityPolicy, where: p.organization_id == ^organization.id)
      |> Repo.update_all(set: [archived_task_retention_requested_by_id: nil])

      assert %{requester: :deleted} =
               SecurityPolicies.archived_task_retention_view(organization.id)
    end
  end

  describe "change_archived_task_retention/2" do
    test "checks the choice and days without writing", %{organization: organization} do
      policy = SecurityPolicies.policy_for_organization(organization.id)

      assert SecurityPolicies.change_archived_task_retention(policy, days(30)).valid?
      refute SecurityPolicies.change_archived_task_retention(policy, days(29)).valid?
      refute SecurityPolicies.change_archived_task_retention(policy, choice("weekly")).valid?
      assert policy(organization) == nil
    end
  end

  describe "effective_days/4" do
    test "the effective period for a board in its join grace is the longer of the site setting and the Organization's" do
      now = DateTime.utc_now(:second)

      assert ArchivedTaskRetention.effective_days({:days, 30}, ago(now, 6), 90, now) == 90
      assert ArchivedTaskRetention.effective_days({:days, 30}, ago(now, 7), 90, now) == 30
      assert ArchivedTaskRetention.effective_days({:days, 30}, nil, 90, now) == 30

      assert ArchivedTaskRetention.effective_days({:site, nil}, ago(now, 1), nil, now) ==
               :infinity

      assert ArchivedTaskRetention.effective_days({:days, 30}, ago(now, 1), nil, now) == :infinity
    end
  end

  describe "list_due/1 and apply_due/2" do
    defp applied_events do
      from(e in AuditEvent,
        where: e.action == "archived_task_retention_change_applied",
        order_by: e.id
      )
      |> Repo.all()
    end

    # A shorter change made 7 days before `due_at`, so it is due from then.
    defp schedule_due(ctx, attrs, due_at) do
      {:ok, _} =
        ArchivedTaskRetention.set(ctx.admin, attrs, DateTime.add(due_at, -@week, :second))

      Repo.delete_all(Oban.Job)
    end

    test "list_due/1 lists a change due at or before now and leaves the rest", ctx do
      now = DateTime.utc_now(:second)
      schedule_due(ctx, days(30), now)

      later = organization_fixture()
      later_admin = user_fixture()
      organization_member_fixture(later, later_admin, :org_admin)
      {:ok, _} = ArchivedTaskRetention.set(later_admin, days(30), now)

      assert ArchivedTaskRetention.list_due(now) == [ctx.organization.id]
      assert now |> DateTime.add(-1, :second) |> ArchivedTaskRetention.list_due() == []
    end

    test "apply_due/2 puts the change in force, records it with no actor and emails every enabled org-admin",
         ctx do
      put_site_days(90)
      now = DateTime.utc_now(:second)
      schedule_due(ctx, days(30), now)

      column = org_column(ctx.organization)
      archived_task(column, ago(now, 60))
      archived_task(column, ago(now, 10))

      # A board in its join grace keeps the longer site period: not counted.
      grace_column = org_column(ctx.organization)

      from(b in Board, where: b.id == ^grace_column.board_id)
      |> Repo.update_all(set: [organization_joined_at: ago(now, 2)])

      archived_task(grace_column, ago(now, 60))

      assert ArchivedTaskRetention.apply_due(ctx.organization.id, now) == {:ok, :applied}

      saved = policy(ctx.organization)
      assert {saved.archived_task_retention, saved.archived_task_retention_days} == {:days, 30}
      assert saved.pending_archived_task_retention == nil
      assert saved.archived_task_retention_effective_at == nil
      assert saved.archived_task_retention_requested_by_id == nil

      assert [event] = applied_events()
      assert event.actor_user_id == nil
      assert event.organization_id == ctx.organization.id

      assert event.metadata == %{
               "from_period" => "site",
               "organization_id" => ctx.organization.id,
               "to_period" => 30
             }

      assert recipients() == Enum.sort([ctx.admin.id, ctx.other_admin.id])

      for job <- jobs() do
        assert job.args["kind"] == "retention_change_applied"
        assert job.args["actor_id"] == nil

        assert job.args["details"] == %{
                 "from_period" => "site",
                 "to_period" => 30,
                 "estimated_count" => 1
               }
      end

      assert ArchivedTaskRetention.apply_due(ctx.organization.id, now) == {:ok, :not_due}
      assert length(applied_events()) == 1
    end

    test "apply_due/2 leaves a change not yet due, and one cancelled, alone", ctx do
      now = DateTime.utc_now(:second)
      schedule_due(ctx, days(30), DateTime.add(now, 1, :second))

      assert ArchivedTaskRetention.apply_due(ctx.organization.id, now) == {:ok, :not_due}
      assert policy(ctx.organization).pending_archived_task_retention == :days

      {:ok, _} = SecurityPolicies.cancel_archived_task_retention_change(ctx.admin)
      Repo.delete_all(Oban.Job)

      assert ArchivedTaskRetention.apply_due(ctx.organization.id, DateTime.add(now, @week)) ==
               {:ok, :not_due}

      no_policy = organization_fixture()
      assert ArchivedTaskRetention.apply_due(no_policy.id, now) == {:ok, :not_due}
      assert applied_events() == []
      assert jobs() == []
    end

    test "a failed email insert rolls back the applied change and its audit event", ctx do
      now = DateTime.utc_now(:second)
      schedule_due(ctx, days(30), now)
      before = policy(ctx.organization)

      Repo.query!("""
      ALTER TABLE oban_jobs ADD CONSTRAINT priority_range
        CHECK (worker <> 'Kanban.Notifications.LegalHoldEmailWorker') NOT VALID
      """)

      assert {:error, %Ecto.Changeset{}} =
               ArchivedTaskRetention.apply_due(ctx.organization.id, now)

      assert policy(ctx.organization) == before
      assert applied_events() == []
      assert jobs() == []
    end
  end

  describe "compare/3" do
    test "Follow the site setting counts as the site days when set and as the longest when unset" do
      assert ArchivedTaskRetention.compare({:site, nil}, {:days, 120}, 90) == :shorter
      assert ArchivedTaskRetention.compare({:days, 120}, {:site, nil}, 90) == :longer
      assert ArchivedTaskRetention.compare({:days, 90}, {:site, nil}, 90) == :equal
      assert ArchivedTaskRetention.compare({:site, nil}, {:days, 3650}, nil) == :longer
      assert ArchivedTaskRetention.compare({:days, 3650}, {:site, nil}, nil) == :shorter
      assert ArchivedTaskRetention.compare({:site, nil}, {:forever, nil}, nil) == :equal
    end

    test "forever is the longest choice" do
      assert ArchivedTaskRetention.compare({:forever, nil}, {:days, 3650}, nil) == :longer
      assert ArchivedTaskRetention.compare({:forever, nil}, {:site, nil}, 3650) == :longer
      assert ArchivedTaskRetention.compare({:days, 30}, {:forever, nil}, 90) == :shorter
      assert ArchivedTaskRetention.compare({:forever, nil}, {:forever, nil}, 90) == :equal
      assert ArchivedTaskRetention.compare({:days, 45}, {:days, 30}, nil) == :longer
    end
  end

  test "site_archived_task_retention_days/0 reads a positive site setting and nothing else" do
    put_site_days(90)
    assert ArchivedTaskRetention.site_archived_task_retention_days() == 90

    put_site_days(0)
    assert ArchivedTaskRetention.site_archived_task_retention_days() == nil

    put_site_days(nil)
    assert ArchivedTaskRetention.site_archived_task_retention_days() == nil
  end

  test "organization_board_ids/1 lists only the Organization's boards", ctx do
    column = org_column(ctx.organization)
    board_fixture(user_fixture())

    assert ArchivedTaskRetention.organization_board_ids(ctx.organization.id) == [column.board_id]
    assert ArchivedTaskRetention.organization_board_ids(organization_fixture().id) == []
  end

  describe "set_archived_task_retention/2" do
    test "a longer choice applies at once and records archived_task_retention_changed", ctx do
      put_site_days(90)

      assert {:ok, saved} = SecurityPolicies.set_archived_task_retention(ctx.admin, days(120))
      assert saved.archived_task_retention == :days
      assert saved.archived_task_retention_days == 120
      assert saved.pending_archived_task_retention == nil
      assert saved.updated_by_id == ctx.admin.id
      assert policy(ctx.organization).archived_task_retention_days == 120

      assert [event] = events()
      assert event.action == "archived_task_retention_changed"
      assert event.actor_user_id == ctx.admin.id
      assert event.organization_id == ctx.organization.id
      assert event.metadata["from_period"] == "site"
      assert event.metadata["to_period"] == 120

      assert jobs() == []
    end

    test "an Organization with no policy row gets one inserted by its first save", ctx do
      assert policy(ctx.organization) == nil

      assert {:ok, saved} = SecurityPolicies.set_archived_task_retention(ctx.admin, days(30))
      assert saved.id
      assert policy(ctx.organization).pending_archived_task_retention == :days

      assert SecurityPolicy
             |> where(organization_id: ^ctx.organization.id)
             |> Repo.aggregate(:count) == 1
    end

    test "a choice equal to the period in force changes nothing and records nothing", ctx do
      # Forever while following an unset site setting: both are the longest.
      assert {:ok, unchanged} =
               SecurityPolicies.set_archived_task_retention(ctx.admin, choice("forever"))

      assert unchanged.archived_task_retention == :site
      assert policy(ctx.organization) == nil

      put_site_days(90)
      {:ok, _} = SecurityPolicies.set_archived_task_retention(ctx.admin, days(120))
      before = policy(ctx.organization)

      assert {:ok, _} = SecurityPolicies.set_archived_task_retention(ctx.other_admin, days(120))
      assert policy(ctx.organization) == before
      assert length(events()) == 1
      assert jobs() == []
    end

    test "a shorter choice waits 7 days, records the scheduled action with the estimate and emails every org-admin",
         ctx do
      now = DateTime.utc_now(:second)
      column = org_column(ctx.organization)
      # The estimate's cutoff is the effective date minus 30 days: 23 days ago.
      archived_task(column, ago(now, 25))
      archived_task(column, ago(now, 20))
      org_column(organization_fixture()) |> archived_task(ago(now, 60))

      assert {:ok, saved} = ArchivedTaskRetention.set(ctx.admin, days(30), now)

      effective_at = DateTime.add(now, @week, :second)
      assert saved.archived_task_retention == :site
      assert saved.pending_archived_task_retention == :days
      assert saved.pending_archived_task_retention_days == 30
      assert saved.archived_task_retention_effective_at == effective_at
      assert saved.archived_task_retention_requested_by_id == ctx.admin.id

      assert [event] = events()
      assert event.action == "archived_task_retention_change_scheduled"
      assert event.actor_user_id == ctx.admin.id

      assert Map.take(event.metadata, ~w(from_period to_period effective_at estimated_count)) ==
               %{
                 "from_period" => "site",
                 "to_period" => 30,
                 "effective_at" => DateTime.to_iso8601(effective_at),
                 "estimated_count" => 1
               }

      assert recipients() == Enum.sort([ctx.admin.id, ctx.other_admin.id])
      assert Enum.all?(jobs(), &(&1.args["kind"] == "retention_change_scheduled"))
      assert hd(jobs()).args["details"]["estimated_count"] == 1
    end

    test "a shorter change scheduled at 23:59 UTC takes effect exactly 7 days later, in UTC",
         ctx do
      assert {:ok, saved} =
               ArchivedTaskRetention.set(ctx.admin, days(30), ~U[2026-12-31 23:59:59.123456Z])

      assert saved.archived_task_retention_effective_at == ~U[2027-01-07 23:59:59Z]
    end

    test "a shorter choice while one is pending replaces it and restarts the wait from now",
         ctx do
      first = DateTime.utc_now(:second)
      later = DateTime.add(first, @day, :second)
      {:ok, _} = ArchivedTaskRetention.set(ctx.admin, days(60), first)

      assert {:ok, saved} = ArchivedTaskRetention.set(ctx.other_admin, days(30), later)
      assert saved.archived_task_retention == :site
      assert saved.pending_archived_task_retention_days == 30
      assert saved.archived_task_retention_effective_at == DateTime.add(later, @week, :second)
      assert saved.archived_task_retention_requested_by_id == ctx.other_admin.id

      assert [_first, replaced] = events("archived_task_retention_change_scheduled")
      assert replaced.actor_user_id == ctx.other_admin.id
      assert replaced.metadata["to_period"] == 30

      replaced_jobs = Enum.filter(jobs(), &(&1.args["kind"] == "retention_change_replaced"))
      assert length(replaced_jobs) == 2

      assert hd(replaced_jobs).args["details"] |> Map.take(~w(replaced_period to_period)) ==
               %{"replaced_period" => 60, "to_period" => 30}
    end

    test "a no-shorter choice while one is pending cancels it and applies at once", ctx do
      put_site_days(90)
      {:ok, _} = SecurityPolicies.set_archived_task_retention(ctx.admin, days(30))

      assert {:ok, saved} =
               SecurityPolicies.set_archived_task_retention(ctx.other_admin, days(120))

      assert saved.archived_task_retention_days == 120
      assert saved.pending_archived_task_retention == nil
      assert saved.archived_task_retention_effective_at == nil
      assert saved.archived_task_retention_requested_by_id == nil

      assert [_scheduled, cancelled, changed] = events()
      assert cancelled.action == "archived_task_retention_change_cancelled"
      assert cancelled.metadata["to_period"] == 30
      assert changed.action == "archived_task_retention_changed"
      assert changed.metadata["from_period"] == "site"
      assert changed.metadata["to_period"] == 120

      replaced_jobs = Enum.filter(jobs(), &(&1.args["kind"] == "retention_change_replaced"))
      assert length(replaced_jobs) == 2

      assert hd(replaced_jobs).args["details"] == %{
               "from_period" => "site",
               "replaced_period" => 30,
               "to_period" => 120
             }

      # A choice equal to the period in force only cancels the waiting one.
      {:ok, _} = SecurityPolicies.set_archived_task_retention(ctx.admin, days(60))
      assert {:ok, equal} = SecurityPolicies.set_archived_task_retention(ctx.admin, days(120))
      assert equal.archived_task_retention_days == 120
      assert equal.pending_archived_task_retention == nil
      assert length(events("archived_task_retention_changed")) == 1
      assert length(events("archived_task_retention_change_cancelled")) == 2
    end

    test "an equal choice stored differently while one is pending keeps the period in force and names it",
         ctx do
      # Following a site setting of 90 days, then choosing 90 days: equal.
      put_site_days(90)
      {:ok, _} = SecurityPolicies.set_archived_task_retention(ctx.admin, days(30))
      Repo.delete_all(Oban.Job)

      assert {:ok, saved} = SecurityPolicies.set_archived_task_retention(ctx.admin, days(90))
      assert saved.archived_task_retention == :site
      assert saved.archived_task_retention_days == nil
      assert saved.pending_archived_task_retention == nil
      assert events("archived_task_retention_changed") == []

      assert Enum.all?(jobs(), fn job ->
               job.args["kind"] == "retention_change_replaced" and
                 job.args["details"] == %{
                   "from_period" => "site",
                   "replaced_period" => 30,
                   "to_period" => "site"
                 }
             end)

      assert length(jobs()) == 2
    end

    test "a non-org-admin, a disabled org-admin and another Organization's org-admin get unauthorized and nothing is written",
         ctx do
      outsider = user_fixture()

      for actor <- [ctx.member, ctx.disabled_admin, outsider] do
        assert {:error, :unauthorized} =
                 SecurityPolicies.set_archived_task_retention(actor, days(30))

        assert {:error, :unauthorized} =
                 SecurityPolicies.cancel_archived_task_retention_change(actor)

        assert {:error, :unauthorized} =
                 SecurityPolicies.preview_archived_task_retention(actor, days(30))
      end

      # Another Organization's org-admin only ever reaches their own
      # Organization: an organization_id in the attrs is ignored.
      other_organization = organization_fixture()
      other_admin = user_fixture()
      organization_member_fixture(other_organization, other_admin, :org_admin)

      assert {:ok, saved} =
               SecurityPolicies.set_archived_task_retention(
                 other_admin,
                 Map.put(days(30), "organization_id", "#{ctx.organization.id}")
               )

      assert saved.organization_id == other_organization.id
      assert policy(ctx.organization) == nil
      assert Enum.all?(events(), &(&1.organization_id == other_organization.id))
      refute Enum.any?(jobs(), &(&1.args["organization_id"] == ctx.organization.id))
    end

    test "invalid attrs return a changeset and write nothing", ctx do
      for attrs <- [days(29), days(3651), choice("weekly"), choice(""), choice("days")] do
        assert {:error, %Ecto.Changeset{valid?: false}} =
                 SecurityPolicies.set_archived_task_retention(ctx.admin, attrs)

        assert {:error, %Ecto.Changeset{}} =
                 SecurityPolicies.preview_archived_task_retention(ctx.admin, attrs)
      end

      assert policy(ctx.organization) == nil
      assert events() == []
      assert jobs() == []
    end

    test "a failed email insert rolls back the policy change and its audit event", ctx do
      put_site_days(90)
      {:ok, _} = SecurityPolicies.set_archived_task_retention(ctx.admin, days(120))
      before = policy(ctx.organization)

      # Refuse the email jobs under priority_range, a constraint name Oban's
      # job changeset maps to an error (this schema has no constraint of that
      # name), so Oban.insert/1 returns {:error, changeset}. The sandbox rolls
      # the new constraint back with the test.
      Repo.query!("""
      ALTER TABLE oban_jobs ADD CONSTRAINT priority_range
        CHECK (worker <> 'Kanban.Notifications.LegalHoldEmailWorker') NOT VALID
      """)

      assert {:error, %Ecto.Changeset{}} =
               SecurityPolicies.set_archived_task_retention(ctx.admin, days(30))

      assert policy(ctx.organization) == before
      assert length(events()) == 1
      assert jobs() == []

      assert {:error, %Ecto.Changeset{}} =
               SecurityPolicies.set_archived_task_retention(ctx.admin, days(30))

      assert policy(ctx.organization).pending_archived_task_retention == nil
      assert length(events()) == 1
    end
  end

  describe "cancel_archived_task_retention_change/1" do
    test "cancel clears the pending change, records the cancel action and emails", ctx do
      {:ok, _} = SecurityPolicies.set_archived_task_retention(ctx.admin, days(30))
      Repo.delete_all(Oban.Job)

      assert {:ok, saved} =
               SecurityPolicies.cancel_archived_task_retention_change(ctx.other_admin)

      assert saved.archived_task_retention == :site
      assert saved.pending_archived_task_retention == nil
      assert saved.pending_archived_task_retention_days == nil
      assert saved.archived_task_retention_effective_at == nil
      assert saved.archived_task_retention_requested_by_id == nil

      assert [cancelled] = events("archived_task_retention_change_cancelled")
      assert cancelled.actor_user_id == ctx.other_admin.id
      assert cancelled.metadata["to_period"] == 30

      assert recipients() == Enum.sort([ctx.admin.id, ctx.other_admin.id])

      assert Enum.all?(jobs(), fn job ->
               job.args["kind"] == "retention_change_cancelled" and
                 job.args["details"] == %{"from_period" => "site", "to_period" => 30}
             end)
    end

    test "cancel with no pending change returns an error and emails nobody", ctx do
      assert {:error, :no_pending_change} =
               SecurityPolicies.cancel_archived_task_retention_change(ctx.admin)

      {:ok, _} = SecurityPolicies.set_archived_task_retention(ctx.admin, days(30))
      {:ok, _} = SecurityPolicies.cancel_archived_task_retention_change(ctx.admin)
      Repo.delete_all(Oban.Job)
      count = length(events())

      assert {:error, :no_pending_change} =
               SecurityPolicies.cancel_archived_task_retention_change(ctx.admin)

      assert length(events()) == count
      assert jobs() == []
    end
  end

  describe "preview_archived_task_retention/2" do
    test "preview_archived_task_retention/2 reports at once or scheduled with the date and the estimate and writes nothing",
         ctx do
      now = DateTime.utc_now(:second)
      column = org_column(ctx.organization)
      archived_task(column, ago(now, 40))
      archived_task(column, ago(now, 25))

      assert {:ok, at_once} = ArchivedTaskRetention.preview(ctx.admin, choice("forever"), now)
      assert at_once == %{outcome: :at_once, effective_at: now, estimated_count: 0}

      assert {:ok, scheduled} = ArchivedTaskRetention.preview(ctx.admin, days(30), now)
      assert scheduled.outcome == :scheduled
      assert scheduled.effective_at == DateTime.add(now, @week, :second)
      assert scheduled.estimated_count == 2

      put_site_days(30)
      assert {:ok, longer} = SecurityPolicies.preview_archived_task_retention(ctx.admin, days(35))
      assert longer.outcome == :at_once
      assert longer.estimated_count == 1

      assert policy(ctx.organization) == nil
      assert events() == []
      assert jobs() == []
    end
  end

  test "update_policy/2 still cannot change the archived task retention", ctx do
    assert {:ok, saved} =
             SecurityPolicies.update_policy(ctx.admin, %{
               "two_factor_grace_days" => "10",
               "archived_task_retention" => "days",
               "archived_task_retention_days" => "30",
               "pending_archived_task_retention" => "forever"
             })

    assert saved.two_factor_grace_days == 10
    assert saved.archived_task_retention == :site
    assert saved.archived_task_retention_days == nil
    assert saved.pending_archived_task_retention == nil
    assert events() == []
    assert jobs() == []
  end
end

defmodule Kanban.Organizations.ArchivedTaskRetentionLockTest do
  @moduledoc """
  Shows that a retention save, and a first save of the policy form, wait on
  the lock a concurrent save holds, using a second, real Postgres session,
  both when the policy row exists and when the first save must insert it.
  Modelled on
  `Kanban.Organizations.OrgAdminLockTest`: the fixtures are committed for
  real, so this module is not async, and `on_exit` deletes them. The save
  under test runs inside a transaction the test rolls back, so it commits no
  audit row and no job.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Kanban.OrganizationsFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts.User
  alias Kanban.Organizations.Organization
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Repo

  @hold_ms 300

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    admin =
      Repo.insert!(%User{
        email: "retention-lock-#{System.unique_integer([:positive])}@example.com",
        type: :user
      })

    organization = organization_fixture()
    organization_member_fixture(organization, admin, :org_admin)

    on_exit(fn -> delete_committed(organization.id, admin.id) end)

    %{admin: admin, organization: organization}
  end

  test "two concurrent saves are serialised by the policy row lock", ctx do
    Repo.insert!(%SecurityPolicy{organization_id: ctx.organization.id})

    # The competing save holds the policy row and sets 30 days.
    competitor =
      hold([
        {"SELECT id FROM organization_security_policies WHERE organization_id = $1 FOR UPDATE",
         [ctx.organization.id]},
        {"""
         UPDATE organization_security_policies
         SET archived_task_retention = 'days', archived_task_retention_days = 30
         WHERE organization_id = $1
         """, [ctx.organization.id]}
      ])

    assert_saw_the_competitors_save(ctx, competitor)
  end

  test "two concurrent first saves are serialised by the Organization row lock", ctx do
    # With no policy row yet, the competing first save locks the Organization
    # and inserts the row with 30 days.
    competitor =
      hold([
        {"SELECT id FROM organizations WHERE id = $1 FOR UPDATE", [ctx.organization.id]},
        {"""
         INSERT INTO organization_security_policies
           (organization_id, archived_task_retention, archived_task_retention_days,
            inserted_at, updated_at)
         VALUES ($1, 'days', 30, now(), now())
         """, [ctx.organization.id]}
      ])

    assert_saw_the_competitors_save(ctx, competitor)
  end

  # Before W3452 the policy form's own first save did not wait: it met the
  # unique index and was dropped with no message on the page.
  test "two concurrent first saves of the policy form keep both changes", ctx do
    competitor = hold(first_policy_save(ctx.organization.id, 5))

    assert {:ok, policy} =
             save_waiting_for(competitor, fn ->
               SecurityPolicies.update_policy(ctx.admin, %{"phone_max_lines" => "100"})
             end)

    assert {policy.phone_max_files, policy.phone_max_lines} == {5, 100}
    assert policy.updated_by_id == ctx.admin.id
  end

  test "the later of two concurrent first saves of one limit wins", ctx do
    competitor = hold(first_policy_save(ctx.organization.id, 5))

    assert {:ok, policy} =
             save_waiting_for(competitor, fn ->
               SecurityPolicies.update_policy(ctx.admin, %{"phone_max_files" => "0"})
             end)

    assert policy.phone_max_files == 0
  end

  test "a refused first save of the policy form still names its own field", ctx do
    competitor = hold(first_policy_save(ctx.organization.id, 5))

    assert {:error, %Ecto.Changeset{errors: errors}} =
             save_waiting_for(competitor, fn ->
               SecurityPolicies.update_policy(ctx.admin, %{"phone_max_files" => "-1"})
             end)

    assert Keyword.keys(errors) == [:phone_max_files]
  end

  # The other org-admin's first save, as the policy form makes it: it locks the
  # Organization and inserts the row.
  defp first_policy_save(organization_id, phone_max_files) do
    [
      {"SELECT id FROM organizations WHERE id = $1 FOR UPDATE", [organization_id]},
      {"""
       INSERT INTO organization_security_policies
         (organization_id, phone_max_files, inserted_at, updated_at)
       VALUES ($1, $2, now(), now())
       """, [organization_id, phone_max_files]}
    ]
  end

  # What `save` returns after it waited for the competitor, rolled back.
  defp save_waiting_for(competitor, save) do
    {elapsed_ms, {:error, result}} =
      timed(fn -> Repo.transaction(fn -> Repo.rollback(save.()) end) end)

    assert {:ok, :committed} = Task.await(competitor)
    assert elapsed_ms >= @hold_ms - 50
    result
  end

  # The save waits for the competitor, then reads its committed 30 days: so
  # choosing 30 days is equal and changes nothing. A save that had not waited
  # would read the default and schedule a pending change, or insert a second
  # row and fail on the unique index.
  defp assert_saw_the_competitors_save(ctx, competitor) do
    {elapsed_ms, result} =
      timed(fn ->
        Repo.transaction(fn ->
          Repo.rollback(
            SecurityPolicies.set_archived_task_retention(ctx.admin, %{
              "archived_task_retention" => "days",
              "archived_task_retention_days" => "30"
            })
          )
        end)
      end)

    assert {:ok, :committed} = Task.await(competitor)
    assert elapsed_ms >= @hold_ms - 50
    assert {:error, {:ok, policy}} = result
    assert policy.archived_task_retention_days == 30
    assert policy.pending_archived_task_retention == nil
  end

  # Runs `statements` in a second session and holds that transaction open for
  # @hold_ms before committing. Returns once they have run.
  defp hold(statements) do
    test_pid = self()
    conn = second_session()

    competitor =
      Task.async(fn ->
        Postgrex.transaction(conn, fn c ->
          Postgrex.query!(c, "SET LOCAL lock_timeout = '5s'", [])
          Enum.each(statements, fn {sql, params} -> Postgrex.query!(c, sql, params) end)
          send(test_pid, :competitor_holding)
          Process.sleep(@hold_ms)
          :committed
        end)
      end)

    assert_receive :competitor_holding, 5_000
    competitor
  end

  defp second_session do
    config = Keyword.drop(Repo.config(), [:pool, :pool_size, :ownership_timeout])
    {:ok, conn} = Postgrex.start_link(config)
    conn
  end

  defp timed(fun) do
    started = System.monotonic_time(:millisecond)
    result = fun.()
    {System.monotonic_time(:millisecond) - started, result}
  end

  # on_exit runs in its own process, which needs its own connection.
  defp delete_committed(organization_id, user_id) do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    from(p in SecurityPolicy, where: p.organization_id == ^organization_id) |> Repo.delete_all()

    from(m in OrganizationMember, where: m.organization_id == ^organization_id)
    |> Repo.delete_all()

    from(o in Organization, where: o.id == ^organization_id) |> Repo.delete_all()
    from(u in User, where: u.id == ^user_id) |> Repo.delete_all()
  end
end
