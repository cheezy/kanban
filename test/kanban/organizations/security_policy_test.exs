defmodule Kanban.Organizations.SecurityPolicyTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures

  alias Kanban.AuditLog.AuditEvent
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.TwoFactorHelpers

  @now ~U[2026-10-21 12:00:00Z]
  @day 24 * 60 * 60

  defp changeset(attrs, policy \\ %SecurityPolicy{organization_id: 1}),
    do: SecurityPolicy.changeset(policy, attrs, @now)

  defp org_with_admin do
    org = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(org, admin, :org_admin)
    {org, admin}
  end

  defp backdate_membership(user, at) do
    from(m in OrganizationMember, where: m.user_id == ^user.id)
    |> Repo.update_all(set: [inserted_at: at])
  end

  # Writes a diff directly, as a task that stored one before the policy did.
  defp store_diff(task, changed_files) do
    {1, _} =
      from(t in Kanban.Tasks.Task, where: t.id == ^task.id)
      |> Repo.update_all(set: [changed_files: changed_files])
  end

  defp policy_events do
    from(e in AuditEvent, where: e.action == "organization_policy_updated")
    |> Repo.all()
  end

  describe "changeset/3" do
    test "accepts values inside the ranges and treats a blank retention as keep forever" do
      cs = changeset(%{"two_factor_grace_days" => "30", "audit_retention_days" => "90"})
      assert cs.valid?
      assert get_change(cs, :two_factor_grace_days) == 30

      cs = changeset(%{"two_factor_grace_days" => "1", "audit_retention_days" => "3650"})
      assert cs.valid?

      cs = changeset(%{"audit_retention_days" => ""}, %SecurityPolicy{audit_retention_days: 365})
      assert cs.valid?
      assert get_field(cs, :audit_retention_days) == nil
    end

    test "rejects retention below 90 or above 3650 days with translated messages" do
      cs = changeset(%{"audit_retention_days" => "89"})
      refute cs.valid?
      assert "must be greater than or equal to 90" in errors_on(cs).audit_retention_days

      cs = changeset(%{"audit_retention_days" => "3651"})
      assert "must be less than or equal to 3650" in errors_on(cs).audit_retention_days

      Gettext.with_locale(KanbanWeb.Gettext, "fr", fn ->
        [message] =
          changeset(%{"audit_retention_days" => "89"}).errors
          |> Keyword.get_values(:audit_retention_days)
          |> Enum.map(&KanbanWeb.CoreComponents.translate_error/1)

        refute message == "must be greater than or equal to 90"
      end)
    end

    test "rejects grace days outside 1 to 30" do
      assert "must be greater than or equal to 1" in errors_on(
               changeset(%{"two_factor_grace_days" => "0"})
             ).two_factor_grace_days

      assert "must be less than or equal to 30" in errors_on(
               changeset(%{"two_factor_grace_days" => "31"})
             ).two_factor_grace_days
    end

    test "rejects non-integers" do
      for value <- ["abc", "7.5"] do
        assert "is invalid" in errors_on(changeset(%{"two_factor_grace_days" => value})).two_factor_grace_days

        assert "is invalid" in errors_on(changeset(%{"audit_retention_days" => value})).audit_retention_days
      end
    end

    test "casts hide_titles_in_notifications, and a blank one is the default off" do
      cs = changeset(%{"hide_titles_in_notifications" => "true"})
      assert cs.valid?
      assert get_change(cs, :hide_titles_in_notifications) == true

      cs =
        changeset(%{"hide_titles_in_notifications" => ""}, %SecurityPolicy{
          hide_titles_in_notifications: true
        })

      assert cs.valid?
      assert get_field(cs, :hide_titles_in_notifications) == false

      refute changeset(%{"hide_titles_in_notifications" => "maybe"}).valid?

      assert :hide_titles_in_notifications in SecurityPolicy.editable_fields()
    end

    test "Policy changeset casts refuse_code_diffs" do
      cs = changeset(%{"refuse_code_diffs" => "true"})
      assert cs.valid?
      assert get_change(cs, :refuse_code_diffs) == true

      cs = changeset(%{"refuse_code_diffs" => ""}, %SecurityPolicy{refuse_code_diffs: true})
      assert cs.valid?
      assert get_field(cs, :refuse_code_diffs) == false

      refute changeset(%{"refuse_code_diffs" => "maybe"}).valid?
      assert :refuse_code_diffs in SecurityPolicy.editable_fields()
    end

    test "turning require on stamps now, off clears it, on again restamps" do
      on = changeset(%{"require_two_factor" => "true"})
      assert get_change(on, :two_factor_enforced_at) == @now

      enabled = %SecurityPolicy{
        require_two_factor: true,
        two_factor_enforced_at: ~U[2026-01-01 00:00:00Z]
      }

      off = changeset(%{"require_two_factor" => "false"}, enabled)
      assert get_field(off, :two_factor_enforced_at) == nil

      unchanged = changeset(%{"two_factor_grace_days" => "14"}, enabled)
      assert get_field(unchanged, :two_factor_enforced_at) == ~U[2026-01-01 00:00:00Z]
    end

    test "shortening the grace period while required restamps enforced_at" do
      enabled = %SecurityPolicy{
        require_two_factor: true,
        two_factor_grace_days: 14,
        two_factor_enforced_at: ~U[2026-01-01 00:00:00Z]
      }

      assert get_field(
               changeset(%{"two_factor_grace_days" => "3"}, enabled),
               :two_factor_enforced_at
             ) ==
               @now
    end

    test "never casts organization_id, updated_by_id or enforced_at" do
      cs =
        changeset(%{
          "organization_id" => "999",
          "updated_by_id" => "999",
          "two_factor_enforced_at" => "2020-01-01T00:00:00Z"
        })

      assert get_field(cs, :organization_id) == 1
      assert get_field(cs, :updated_by_id) == nil
      assert get_field(cs, :two_factor_enforced_at) == nil
    end
  end

  describe "policy_for_organization/1" do
    test "returns the defaults when the Organization has no policy" do
      org = organization_fixture()
      policy = SecurityPolicies.policy_for_organization(org.id)

      assert %SecurityPolicy{id: nil, organization_id: id} = policy
      assert id == org.id
      refute policy.require_two_factor
      assert policy.two_factor_grace_days == 7
      assert policy.audit_retention_days == nil
      refute policy.hide_titles_in_notifications
    end

    test "refuse_code_diffs defaults to false" do
      org = organization_fixture()
      refute SecurityPolicies.policy_for_organization(org.id).refuse_code_diffs

      {_org, admin} = org_with_admin()
      {:ok, saved} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})
      refute Repo.reload!(saved).refuse_code_diffs
    end
  end

  describe "update_policy/2" do
    test "an org-admin saves their own Organization's policy and the change is audited" do
      {org, admin} = org_with_admin()

      assert {:ok, policy} =
               SecurityPolicies.update_policy(admin, %{
                 "require_two_factor" => "true",
                 "audit_retention_days" => "365",
                 "organization_id" => "#{org.id + 1000}"
               })

      assert policy.organization_id == org.id
      assert policy.require_two_factor
      assert policy.two_factor_enforced_at
      assert policy.updated_by_id == admin.id

      assert [event] = policy_events()
      assert event.actor_user_id == admin.id
      assert event.organization_id == org.id

      assert event.metadata["old_values"] == %{
               "require_two_factor" => false,
               "audit_retention_days" => nil
             }

      assert event.metadata["new_values"] == %{
               "require_two_factor" => true,
               "audit_retention_days" => 365
             }
    end

    test "turning hide_titles_in_notifications on and off is audited" do
      {org, admin} = org_with_admin()

      assert {:ok, policy} =
               SecurityPolicies.update_policy(admin, %{"hide_titles_in_notifications" => "true"})

      assert policy.hide_titles_in_notifications

      {:ok, _} =
        SecurityPolicies.update_policy(admin, %{"hide_titles_in_notifications" => "false"})

      assert [on, off] = Enum.sort_by(policy_events(), & &1.id)
      assert on.organization_id == org.id
      assert on.metadata["old_values"] == %{"hide_titles_in_notifications" => false}
      assert on.metadata["new_values"] == %{"hide_titles_in_notifications" => true}
      assert off.metadata["old_values"] == %{"hide_titles_in_notifications" => true}
      assert off.metadata["new_values"] == %{"hide_titles_in_notifications" => false}
    end

    test "a save that changes nothing records no audit event" do
      {_org, admin} = org_with_admin()
      {:ok, _} = SecurityPolicies.update_policy(admin, %{"two_factor_grace_days" => "10"})
      {:ok, _} = SecurityPolicies.update_policy(admin, %{"two_factor_grace_days" => "10"})

      assert length(policy_events()) == 1
    end

    # D5: a save with no field different writes nothing at all.
    test "a no-op save by another admin leaves the editor, the time, the audit log and telemetry alone" do
      {org, admin} = org_with_admin()
      other_admin = user_fixture()
      organization_member_fixture(org, other_admin, :org_admin)

      {:ok, saved} =
        SecurityPolicies.update_policy(admin, %{
          "require_two_factor" => "true",
          "two_factor_grace_days" => "10"
        })

      stamped = ~U[2026-10-01 09:00:00Z]

      {1, _} =
        from(p in SecurityPolicy, where: p.id == ^saved.id)
        |> Repo.update_all(set: [updated_at: stamped])

      Kanban.TelemetryHelpers.attach_telemetry([:kanban, :audit, :organization_policy_updated])

      assert {:ok, returned} =
               SecurityPolicies.update_policy(other_admin, %{
                 "require_two_factor" => "true",
                 "two_factor_grace_days" => "10",
                 "audit_retention_days" => "",
                 "hide_titles_in_notifications" => "false"
               })

      assert returned.id == saved.id
      reloaded = Repo.get!(SecurityPolicy, saved.id)
      assert reloaded.updated_by_id == admin.id
      assert reloaded.updated_at == stamped
      assert reloaded.two_factor_enforced_at == saved.two_factor_enforced_at
      assert length(policy_events()) == 1
      refute_received {:telemetry_event, [:kanban, :audit, :organization_policy_updated], _, _}
    end

    test "a real change by another admin is written, attributed and audited as before" do
      {org, admin} = org_with_admin()
      other_admin = user_fixture()
      organization_member_fixture(org, other_admin, :org_admin)
      {:ok, saved} = SecurityPolicies.update_policy(admin, %{"two_factor_grace_days" => "10"})

      Kanban.TelemetryHelpers.attach_telemetry([:kanban, :audit, :organization_policy_updated])

      assert {:ok, changed} =
               SecurityPolicies.update_policy(other_admin, %{
                 "two_factor_grace_days" => "12",
                 "hide_titles_in_notifications" => "false"
               })

      assert changed.updated_by_id == other_admin.id
      assert Repo.get!(SecurityPolicy, saved.id).two_factor_grace_days == 12
      assert [_first, second] = Enum.sort_by(policy_events(), & &1.id)
      assert second.metadata["new_values"] == %{"two_factor_grace_days" => 12}
      assert_received {:telemetry_event, [:kanban, :audit, :organization_policy_updated], _, _}
    end

    test "a no-op save for an Organization with no policy row inserts none" do
      {org, admin} = org_with_admin()

      assert {:ok, %SecurityPolicy{id: nil, organization_id: org_id}} =
               SecurityPolicies.update_policy(admin, %{
                 "require_two_factor" => "false",
                 "two_factor_grace_days" => "7",
                 "audit_retention_days" => "",
                 "hide_titles_in_notifications" => "false"
               })

      assert org_id == org.id
      assert Repo.aggregate(SecurityPolicy, :count) == 0
      assert policy_events() == []
    end

    test "a member, an outsider and a site admin who is not an org-admin are refused and nothing is written" do
      {org, _admin} = org_with_admin()
      member = user_fixture()
      organization_member_fixture(org, member)
      outsider = user_fixture()
      site_admin = admin_fixture()

      for user <- [member, outsider, site_admin] do
        assert SecurityPolicies.update_policy(user, %{"require_two_factor" => "true"}) ==
                 {:error, :unauthorized}
      end

      assert Repo.aggregate(SecurityPolicy, :count) == 0
      assert policy_events() == []
    end

    test "a disabled org-admin is refused" do
      {_org, admin} = org_with_admin()

      from(u in Kanban.Accounts.User, where: u.id == ^admin.id)
      |> Repo.update_all(set: [disabled_at: @now])

      assert SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"}) ==
               {:error, :unauthorized}
    end

    test "turning refuse_code_diffs on and off is audited" do
      {org, admin} = org_with_admin()

      assert {:ok, policy} =
               SecurityPolicies.update_policy(admin, %{"refuse_code_diffs" => "true"})

      assert policy.refuse_code_diffs

      assert {:ok, policy} =
               SecurityPolicies.update_policy(admin, %{"refuse_code_diffs" => "false"})

      refute policy.refuse_code_diffs

      assert [on, off] = Enum.sort_by(policy_events(), & &1.id)
      assert on.organization_id == org.id
      assert on.metadata["old_values"] == %{"refuse_code_diffs" => false}
      assert on.metadata["new_values"] == %{"refuse_code_diffs" => true}
      assert off.metadata["new_values"] == %{"refuse_code_diffs" => false}
    end

    test "Turning on refuse_code_diffs clears existing diffs" do
      {org, admin} = org_with_admin()
      entry = %{"path" => "lib/foo.ex", "diff" => "@@ -1 +1 @@\n-old\n+new"}

      org_board = move_board_to_organization(board_fixture(admin), org)
      review = column_fixture(org_board, %{name: "Review"})
      doing = column_fixture(org_board, %{name: "Doing"})
      in_review = task_fixture(review, %{needs_review: true})
      in_doing = task_fixture(doing, %{needs_review: true})

      other_org = organization_fixture()
      other_board = move_board_to_organization(board_fixture(user_fixture()), other_org)
      elsewhere = task_fixture(column_fixture(other_board), %{needs_review: true})
      personal = task_fixture(column_fixture(board_fixture(admin)), %{needs_review: true})

      for task <- [in_review, in_doing, elsewhere, personal], do: store_diff(task, [entry])

      assert {:ok, _policy} =
               SecurityPolicies.update_policy(admin, %{"refuse_code_diffs" => "true"})

      assert Repo.reload!(in_review).changed_files == []
      assert Repo.reload!(in_doing).changed_files == []
      assert Repo.reload!(elsewhere).changed_files == [entry]
      assert Repo.reload!(personal).changed_files == [entry]
    end

    test "saving again while refuse_code_diffs stays on clears nothing new" do
      {org, admin} = org_with_admin()
      entry = %{"path" => "lib/foo.ex", "diff" => "@@ -1 +1 @@\n-old\n+new"}
      {:ok, _} = SecurityPolicies.update_policy(admin, %{"refuse_code_diffs" => "true"})

      task = task_fixture(column_fixture(move_board_to_organization(board_fixture(admin), org)))
      store_diff(task, [entry])

      {:ok, _} =
        SecurityPolicies.update_policy(admin, %{
          "refuse_code_diffs" => "true",
          "require_two_factor" => "true"
        })

      assert Repo.reload!(task).changed_files == [entry]
    end

    test "a member cannot turn refuse_code_diffs on, and no diff is cleared" do
      {org, _admin} = org_with_admin()
      member = user_fixture()
      organization_member_fixture(org, member)
      entry = %{"path" => "lib/foo.ex", "diff" => "@@ -1 +1 @@\n-old\n+new"}
      task = task_fixture(column_fixture(move_board_to_organization(board_fixture(member), org)))
      store_diff(task, [entry])

      assert SecurityPolicies.update_policy(member, %{"refuse_code_diffs" => "true"}) ==
               {:error, :unauthorized}

      refute SecurityPolicies.policy_for_organization(org.id).refuse_code_diffs
      assert Repo.reload!(task).changed_files == [entry]
    end

    test "invalid values return the changeset and write nothing" do
      {_org, admin} = org_with_admin()

      assert {:error, %Ecto.Changeset{} = cs} =
               SecurityPolicies.update_policy(admin, %{"audit_retention_days" => "30"})

      assert errors_on(cs).audit_retention_days != []
      assert Repo.aggregate(SecurityPolicy, :count) == 0
    end
  end

  describe "grace_deadline/2 and two_factor_status/3" do
    test "the deadline is the later of enforced_at and joining, plus the grace days" do
      policy = %SecurityPolicy{
        two_factor_enforced_at: ~U[2026-10-01 00:00:00Z],
        two_factor_grace_days: 7
      }

      early = %OrganizationMember{inserted_at: ~U[2026-01-01 00:00:00Z]}
      late = %OrganizationMember{inserted_at: ~U[2026-10-10 00:00:00Z]}

      assert SecurityPolicies.grace_deadline(policy, early) == ~U[2026-10-08 00:00:00Z]
      assert SecurityPolicies.grace_deadline(policy, late) == ~U[2026-10-17 00:00:00Z]
    end

    test "reports not_required, grace, overdue and enrolled" do
      {org, admin} = org_with_admin()
      member = user_fixture()
      organization_member_fixture(org, member)

      assert SecurityPolicies.two_factor_status_for_user(member) == :not_required
      assert SecurityPolicies.two_factor_status_for_user(user_fixture()) == :not_required

      {:ok, policy} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})
      deadline = DateTime.add(policy.two_factor_enforced_at, 7 * @day, :second)

      assert SecurityPolicies.two_factor_status_for_user(member) == {:grace, deadline}

      assert SecurityPolicies.two_factor_status_for_user(
               member,
               DateTime.add(deadline, 1, :second)
             ) ==
               {:overdue, deadline}

      assert SecurityPolicies.two_factor_status_for_user(member, deadline) == {:overdue, deadline}

      TwoFactorHelpers.enroll(member)

      assert SecurityPolicies.two_factor_status_for_user(member, DateTime.add(deadline, 1, :day)) ==
               :enrolled
    end

    test "a member who joins after the policy is enabled gets their own grace period" do
      {org, admin} = org_with_admin()
      {:ok, policy} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})

      newcomer = user_fixture()
      organization_member_fixture(org, newcomer)
      joined = DateTime.add(policy.two_factor_enforced_at, 20 * @day, :second)
      backdate_membership(newcomer, joined)

      assert SecurityPolicies.two_factor_status_for_user(
               newcomer,
               DateTime.add(joined, @day, :second)
             ) ==
               {:grace, DateTime.add(joined, 7 * @day, :second)}
    end

    test "turning the policy off, or leaving the Organization, ends the requirement" do
      {org, admin} = org_with_admin()
      member = user_fixture()
      organization_member_fixture(org, member)
      {:ok, _} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})
      later = DateTime.add(DateTime.utc_now(), 30 * @day, :second)

      assert {:overdue, _} = SecurityPolicies.two_factor_status_for_user(member, later)
      assert SecurityPolicies.two_factor_required?(member)

      from(m in OrganizationMember, where: m.user_id == ^member.id) |> Repo.delete_all()
      assert SecurityPolicies.two_factor_status_for_user(member, later) == :not_required
      refute SecurityPolicies.two_factor_required?(member)

      {:ok, _} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "false"})
      assert SecurityPolicies.two_factor_status_for_user(admin, later) == :not_required
      refute SecurityPolicies.two_factor_required?(admin)
    end

    test "re-joining keeps the grace period that already started" do
      {org, admin} = org_with_admin()
      member = user_fixture()
      organization_member_fixture(org, member)
      {:ok, policy} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})
      deadline = DateTime.add(policy.two_factor_enforced_at, 7 * @day, :second)

      # Removed and re-added before their status was ever read, ten days on.
      from(m in OrganizationMember, where: m.user_id == ^member.id) |> Repo.delete_all()
      organization_member_fixture(org, member)
      backdate_membership(member, DateTime.add(policy.two_factor_enforced_at, 10 * @day, :second))

      assert SecurityPolicies.two_factor_status_for_user(
               member,
               DateTime.add(policy.two_factor_enforced_at, 11 * @day, :second)
             ) == {:overdue, deadline}
    end

    test "a newcomer's grace is recorded on first read and kept across a re-join" do
      {org, admin} = org_with_admin()
      {:ok, policy} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})

      newcomer = user_fixture()
      organization_member_fixture(org, newcomer)
      joined = DateTime.add(policy.two_factor_enforced_at, 2 * @day, :second)
      backdate_membership(newcomer, joined)
      deadline = DateTime.add(joined, 7 * @day, :second)

      assert SecurityPolicies.two_factor_status_for_user(newcomer, joined) == {:grace, deadline}

      from(m in OrganizationMember, where: m.user_id == ^newcomer.id) |> Repo.delete_all()
      organization_member_fixture(org, newcomer)
      rejoined = DateTime.add(joined, 8 * @day, :second)
      backdate_membership(newcomer, rejoined)

      assert SecurityPolicies.two_factor_status_for_user(newcomer, rejoined) ==
               {:overdue, deadline}
    end

    test "turning the requirement off and on again starts everyone's grace again" do
      {org, admin} = org_with_admin()
      member = user_fixture()
      organization_member_fixture(org, member)
      {:ok, first} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})
      assert {:grace, _} = SecurityPolicies.two_factor_status_for_user(member)

      {:ok, _off} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "false"})

      later = DateTime.add(first.two_factor_enforced_at, 30 * @day, :second)
      restamp = from(p in SecurityPolicy, where: p.organization_id == ^org.id)
      {:ok, second} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})
      Repo.update_all(restamp, set: [two_factor_enforced_at: later])
      second = %{second | two_factor_enforced_at: later}

      assert SecurityPolicies.two_factor_status_for_user(member, later) ==
               {:grace, DateTime.add(second.two_factor_enforced_at, 7 * @day, :second)}
    end

    test "someone who first joins after the requirement was turned on again gets their own grace" do
      {org, admin} = org_with_admin()
      member = user_fixture()
      organization_member_fixture(org, member)
      {:ok, first} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})
      assert {:grace, _} = SecurityPolicies.two_factor_status_for_user(member)

      # They leave; the requirement is turned off and on again; they come back.
      from(m in OrganizationMember, where: m.user_id == ^member.id) |> Repo.delete_all()
      {:ok, _off} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "false"})
      {:ok, _on} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})

      reenforced = DateTime.add(first.two_factor_enforced_at, 30 * @day, :second)

      from(p in SecurityPolicy, where: p.organization_id == ^org.id)
      |> Repo.update_all(set: [two_factor_enforced_at: reenforced])

      organization_member_fixture(org, member)
      rejoined = DateTime.add(reenforced, 5 * @day, :second)
      backdate_membership(member, rejoined)

      deadline = DateTime.add(rejoined, 7 * @day, :second)
      assert SecurityPolicies.two_factor_status_for_user(member, rejoined) == {:grace, deadline}

      # That start is now the one kept: a further re-join does not extend it.
      from(m in OrganizationMember, where: m.user_id == ^member.id) |> Repo.delete_all()
      organization_member_fixture(org, member)
      again = DateTime.add(rejoined, 8 * @day, :second)
      backdate_membership(member, again)

      assert SecurityPolicies.two_factor_status_for_user(member, again) == {:overdue, deadline}
    end

    test "the org-admin who enables the policy without two-factor gets the same grace period" do
      {_org, admin} = org_with_admin()
      {:ok, policy} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})

      assert SecurityPolicies.two_factor_status_for_user(admin, policy.two_factor_enforced_at) ==
               {:grace, DateTime.add(policy.two_factor_enforced_at, 7 * @day, :second)}
    end
  end

  describe "hide_titles?/1" do
    test "hide_titles? is true for a member of an org with the policy on" do
      {org, admin} = org_with_admin()
      member = user_fixture()
      organization_member_fixture(org, member)
      {_other_org, other_admin} = org_with_admin()

      refute SecurityPolicies.hide_titles?(member)

      {:ok, _} =
        SecurityPolicies.update_policy(admin, %{"hide_titles_in_notifications" => "true"})

      assert SecurityPolicies.hide_titles?(member)
      assert SecurityPolicies.hide_titles?(admin)
      assert Kanban.Organizations.hide_titles?(member)
      refute SecurityPolicies.hide_titles?(other_admin)

      {:ok, _} =
        SecurityPolicies.update_policy(admin, %{"hide_titles_in_notifications" => "false"})

      refute SecurityPolicies.hide_titles?(member)
    end

    test "a user in no organization is false" do
      refute SecurityPolicies.hide_titles?(user_fixture())
    end

    test "a member whose Organization has no policy row, or another setting only, is false" do
      {_org, admin} = org_with_admin()
      refute SecurityPolicies.hide_titles?(admin)

      {:ok, _} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})
      refute SecurityPolicies.hide_titles?(admin)
    end
  end

  describe "list_audit_retention/0" do
    test "lists only Organizations with a retention period" do
      {org, admin} = org_with_admin()
      {_other, other_admin} = org_with_admin()
      {:ok, _} = SecurityPolicies.update_policy(admin, %{"audit_retention_days" => "120"})
      {:ok, _} = SecurityPolicies.update_policy(other_admin, %{"require_two_factor" => "true"})

      assert SecurityPolicies.list_audit_retention() == [
               %{organization_id: org.id, audit_retention_days: 120}
             ]
    end
  end

  describe "archived task retention (W2868)" do
    @retention_fields [
      :archived_task_retention,
      :archived_task_retention_days,
      :pending_archived_task_retention,
      :pending_archived_task_retention_days,
      :archived_task_retention_effective_at,
      :archived_task_retention_requested_by_id
    ]

    defp retention(attrs, policy \\ %SecurityPolicy{organization_id: 1}),
      do: SecurityPolicy.archived_task_retention_changeset(policy, attrs)

    defp pending(attrs, policy \\ %SecurityPolicy{organization_id: 1}),
      do: SecurityPolicy.pending_archived_task_retention_changeset(policy, attrs)

    defp stored_policy,
      do: Repo.insert!(%SecurityPolicy{organization_id: organization_fixture().id})

    defp write_around_changeset(policy, set) do
      from(p in SecurityPolicy, where: p.id == ^policy.id) |> Repo.update_all(set: set)
    end

    defp assert_check_violation(constraint, fun) do
      error = assert_raise Postgrex.Error, fun
      assert error.postgres.code == :check_violation
      assert error.postgres.constraint == constraint
    end

    test "archived_task_retention_days_range/0 is 30..3650" do
      assert SecurityPolicy.archived_task_retention_days_range() == 30..3650
    end

    test "an unsaved default policy follows the site setting" do
      policy = %SecurityPolicy{}
      assert policy.archived_task_retention == :site
      assert policy.archived_task_retention_days == nil
      assert policy.pending_archived_task_retention == nil
    end

    test "archived_task_retention_changeset/2 accepts site, forever and days" do
      assert retention(%{"archived_task_retention" => "site"}).valid?
      assert retention(%{"archived_task_retention" => "forever"}).valid?

      changeset =
        retention(%{"archived_task_retention" => "days", "archived_task_retention_days" => "30"})

      assert changeset.valid?
      assert get_change(changeset, :archived_task_retention) == :days
      assert get_change(changeset, :archived_task_retention_days) == 30
    end

    test "archived_task_retention_changeset/2 refuses an unknown or blank choice" do
      assert %{archived_task_retention: ["is invalid"]} =
               errors_on(retention(%{"archived_task_retention" => "weekly"}))

      assert %{archived_task_retention: ["can't be blank"]} =
               errors_on(retention(%{"archived_task_retention" => nil}))

      on_forever = %SecurityPolicy{organization_id: 1, archived_task_retention: :forever}

      for blank <- ["", "  "] do
        changeset = retention(%{"archived_task_retention" => blank}, on_forever)
        assert %{archived_task_retention: ["can't be blank"]} = errors_on(changeset)
      end
    end

    test "archived_task_retention_changeset/2 rejects 29 and 3651 days and accepts 30 and 3650" do
      days = fn n ->
        retention(%{"archived_task_retention" => "days", "archived_task_retention_days" => n})
      end

      assert %{archived_task_retention_days: ["must be greater than or equal to 30"]} =
               errors_on(days.(29))

      assert %{archived_task_retention_days: ["must be less than or equal to 3650"]} =
               errors_on(days.(3651))

      assert days.(30).valid?
      assert days.(3650).valid?
    end

    test "a string days value casts, and a non-number is a changeset error" do
      changeset =
        retention(%{"archived_task_retention" => "days", "archived_task_retention_days" => "45"})

      assert get_change(changeset, :archived_task_retention_days) == 45

      assert %{archived_task_retention_days: ["is invalid"]} =
               errors_on(
                 retention(%{
                   "archived_task_retention" => "days",
                   "archived_task_retention_days" => "abc"
                 })
               )
    end

    test "days is required for the days choice and cleared for site and forever" do
      assert %{archived_task_retention_days: ["can't be blank"]} =
               errors_on(retention(%{"archived_task_retention" => "days"}))

      was_days = %SecurityPolicy{
        organization_id: 1,
        archived_task_retention: :days,
        archived_task_retention_days: 60
      }

      for choice <- ["site", "forever"] do
        changeset = retention(%{"archived_task_retention" => choice}, was_days)
        assert changeset.valid?
        assert get_change(changeset, :archived_task_retention_days) == nil
        assert get_field(changeset, :archived_task_retention_days) == nil
      end
    end

    test "days equal to the stored days are still refused with the site or forever choice" do
      was_days = %SecurityPolicy{
        organization_id: 1,
        archived_task_retention: :days,
        archived_task_retention_days: 90
      }

      for choice <- ["site", "forever"], days <- ["90", 90, "090"] do
        changeset =
          retention(
            %{"archived_task_retention" => choice, "archived_task_retention_days" => days},
            was_days
          )

        assert %{archived_task_retention_days: ["must be blank unless the choice is days"]} =
                 errors_on(changeset)
      end

      pending_was = %SecurityPolicy{
        organization_id: 1,
        pending_archived_task_retention: :days,
        pending_archived_task_retention_days: 60,
        archived_task_retention_effective_at: @now
      }

      changeset =
        pending(
          %{
            "pending_archived_task_retention" => "forever",
            "pending_archived_task_retention_days" => 60
          },
          pending_was
        )

      assert %{pending_archived_task_retention_days: ["must be blank unless the choice is days"]} =
               errors_on(changeset)
    end

    test "days given with the site or forever choice is refused" do
      for choice <- ["site", "forever"] do
        assert %{archived_task_retention_days: ["must be blank unless the choice is days"]} =
                 errors_on(
                   retention(%{
                     "archived_task_retention" => choice,
                     "archived_task_retention_days" => "60"
                   })
                 )
      end
    end

    test "archived_task_retention_changeset/2 casts none of the pending fields" do
      changeset =
        retention(%{
          "archived_task_retention" => "forever",
          "pending_archived_task_retention" => "days",
          "pending_archived_task_retention_days" => "30",
          "archived_task_retention_effective_at" => @now,
          "archived_task_retention_requested_by_id" => 1
        })

      assert Map.keys(changeset.changes) --
               [:archived_task_retention, :archived_task_retention_days] ==
               []
    end

    test "pending_archived_task_retention_changeset/2 validates the pending choice and days the same way" do
      requester = user_fixture()

      valid =
        pending(%{
          "pending_archived_task_retention" => "days",
          "pending_archived_task_retention_days" => "30",
          "archived_task_retention_effective_at" => @now,
          "archived_task_retention_requested_by_id" => requester.id
        })

      assert valid.valid?
      assert get_change(valid, :pending_archived_task_retention) == :days
      assert get_change(valid, :archived_task_retention_requested_by_id) == requester.id

      base = %{"archived_task_retention_effective_at" => @now}

      assert %{pending_archived_task_retention_days: ["must be greater than or equal to 30"]} =
               errors_on(
                 pending(
                   Map.merge(base, %{
                     "pending_archived_task_retention" => "days",
                     "pending_archived_task_retention_days" => 29
                   })
                 )
               )

      assert %{pending_archived_task_retention_days: ["must be less than or equal to 3650"]} =
               errors_on(
                 pending(
                   Map.merge(base, %{
                     "pending_archived_task_retention" => "days",
                     "pending_archived_task_retention_days" => 3651
                   })
                 )
               )

      assert %{pending_archived_task_retention_days: ["can't be blank"]} =
               errors_on(pending(Map.put(base, "pending_archived_task_retention", "days")))

      assert %{pending_archived_task_retention_days: ["must be blank unless the choice is days"]} =
               errors_on(
                 pending(
                   Map.merge(base, %{
                     "pending_archived_task_retention" => "forever",
                     "pending_archived_task_retention_days" => 60
                   })
                 )
               )

      assert %{pending_archived_task_retention: ["is invalid"]} =
               errors_on(pending(Map.put(base, "pending_archived_task_retention", "weekly")))

      assert %{archived_task_retention_effective_at: ["can't be blank"]} =
               errors_on(pending(%{"pending_archived_task_retention" => "forever"}))
    end

    test "pending_archived_task_retention_changeset/2 with no pending choice withdraws the change" do
      waiting = %SecurityPolicy{
        organization_id: 1,
        pending_archived_task_retention: :days,
        pending_archived_task_retention_days: 30,
        archived_task_retention_effective_at: @now,
        archived_task_retention_requested_by_id: 7
      }

      changeset = pending(%{"pending_archived_task_retention" => nil}, waiting)

      assert changeset.valid?

      for field <- [
            :pending_archived_task_retention,
            :pending_archived_task_retention_days,
            :archived_task_retention_effective_at,
            :archived_task_retention_requested_by_id
          ] do
        assert get_field(changeset, field) == nil
      end
    end

    test "editable_fields/0 includes no archived task retention field" do
      assert SecurityPolicy.editable_fields() -- @retention_fields ==
               SecurityPolicy.editable_fields()
    end

    test "changeset/3 ignores archived task retention params" do
      changeset =
        changeset(%{
          "archived_task_retention" => "days",
          "archived_task_retention_days" => "30",
          "pending_archived_task_retention" => "days",
          "pending_archived_task_retention_days" => "30",
          "archived_task_retention_effective_at" => @now,
          "archived_task_retention_requested_by_id" => 1
        })

      for field <- @retention_fields, do: refute(Map.has_key?(changeset.changes, field))
    end

    test "a policy row inserted before the migration reads as site" do
      org = organization_fixture()

      # The columns the table had before this migration, so the new ones take
      # their database defaults, as existing rows did when it ran.
      Repo.query!(
        "INSERT INTO organization_security_policies " <>
          "(organization_id, require_two_factor, two_factor_grace_days, inserted_at, updated_at) " <>
          "VALUES ($1, false, 7, now(), now())",
        [org.id]
      )

      policy = Repo.get_by!(SecurityPolicy, organization_id: org.id)
      assert policy.archived_task_retention == :site
      assert policy.archived_task_retention_days == nil
      assert policy.pending_archived_task_retention == nil
      assert policy.archived_task_retention_effective_at == nil
    end

    test "the database refuses days outside 30 to 3650 when the changeset is bypassed" do
      policy = stored_policy()

      for days <- [29, 3651] do
        assert_check_violation("archived_task_retention_days_rule", fn ->
          write_around_changeset(policy,
            archived_task_retention: :days,
            archived_task_retention_days: days
          )
        end)

        assert_check_violation("pending_archived_task_retention_days_rule", fn ->
          write_around_changeset(policy,
            pending_archived_task_retention: :days,
            pending_archived_task_retention_days: days,
            archived_task_retention_effective_at: @now
          )
        end)
      end

      assert {1, _} =
               write_around_changeset(policy,
                 archived_task_retention: :days,
                 archived_task_retention_days: 30
               )

      assert {1, _} =
               write_around_changeset(policy,
                 archived_task_retention: :days,
                 archived_task_retention_days: 3650
               )
    end

    test "the database refuses days set with the site or forever choice" do
      policy = stored_policy()

      for choice <- [:site, :forever] do
        assert_check_violation("archived_task_retention_days_rule", fn ->
          write_around_changeset(policy,
            archived_task_retention: choice,
            archived_task_retention_days: 60
          )
        end)

        assert_check_violation("pending_archived_task_retention_days_rule", fn ->
          write_around_changeset(policy,
            pending_archived_task_retention: choice,
            pending_archived_task_retention_days: 60,
            archived_task_retention_effective_at: @now
          )
        end)
      end
    end

    test "the database refuses missing days for the days choice" do
      policy = stored_policy()

      assert_check_violation("archived_task_retention_days_rule", fn ->
        write_around_changeset(policy, archived_task_retention: :days)
      end)

      assert_check_violation("pending_archived_task_retention_days_rule", fn ->
        write_around_changeset(policy,
          pending_archived_task_retention: :days,
          archived_task_retention_effective_at: @now
        )
      end)
    end

    test "the database refuses an unknown choice" do
      policy = stored_policy()

      assert_check_violation("archived_task_retention_choice", fn ->
        Repo.query!(
          "UPDATE organization_security_policies SET archived_task_retention = 'weekly' WHERE id = $1",
          [policy.id]
        )
      end)

      assert_check_violation("pending_archived_task_retention_choice", fn ->
        Repo.query!(
          "UPDATE organization_security_policies " <>
            "SET pending_archived_task_retention = 'weekly', " <>
            "archived_task_retention_effective_at = now() WHERE id = $1",
          [policy.id]
        )
      end)
    end

    test "the database refuses a half-set pending change" do
      policy = stored_policy()

      assert_check_violation("pending_archived_task_retention_complete", fn ->
        write_around_changeset(policy, pending_archived_task_retention: :forever)
      end)

      assert_check_violation("pending_archived_task_retention_complete", fn ->
        write_around_changeset(policy, archived_task_retention_effective_at: @now)
      end)

      requester = user_fixture()

      assert_check_violation("pending_archived_task_retention_complete", fn ->
        write_around_changeset(policy, archived_task_retention_requested_by_id: requester.id)
      end)
    end

    test "the database allows the pending change with archived_task_retention_requested_by_id cleared" do
      policy = stored_policy()

      assert {1, _} =
               write_around_changeset(policy,
                 pending_archived_task_retention: :days,
                 pending_archived_task_retention_days: 30,
                 archived_task_retention_effective_at: @now,
                 archived_task_retention_requested_by_id: nil
               )
    end

    test "deleting the requesting user clears archived_task_retention_requested_by_id" do
      requester = user_fixture()

      {:ok, policy} =
        stored_policy()
        |> SecurityPolicy.pending_archived_task_retention_changeset(%{
          "pending_archived_task_retention" => "forever",
          "archived_task_retention_effective_at" => @now,
          "archived_task_retention_requested_by_id" => requester.id
        })
        |> Repo.update()

      Repo.delete!(requester)

      reloaded = Repo.get!(SecurityPolicy, policy.id)
      assert reloaded.archived_task_retention_requested_by_id == nil
      assert reloaded.pending_archived_task_retention == :forever
      assert reloaded.archived_task_retention_effective_at == @now
    end

    test "the check constraints map to changeset errors" do
      policy = stored_policy()

      {:error, changeset} =
        policy
        |> SecurityPolicy.archived_task_retention_changeset(%{
          "archived_task_retention" => "days",
          "archived_task_retention_days" => 30
        })
        |> Ecto.Changeset.put_change(:archived_task_retention_days, 10)
        |> Repo.update()

      assert %{archived_task_retention_days: ["is invalid"]} = errors_on(changeset)

      valid_pending = %{
        "pending_archived_task_retention" => "days",
        "pending_archived_task_retention_days" => 30,
        "archived_task_retention_effective_at" => @now
      }

      {:error, changeset} =
        policy
        |> SecurityPolicy.pending_archived_task_retention_changeset(valid_pending)
        |> Ecto.Changeset.put_change(:pending_archived_task_retention_days, 10)
        |> Repo.update()

      assert %{pending_archived_task_retention_days: ["is invalid"]} = errors_on(changeset)

      {:error, changeset} =
        policy
        |> SecurityPolicy.pending_archived_task_retention_changeset(valid_pending)
        |> Ecto.Changeset.put_change(:pending_archived_task_retention_days, nil)
        |> Ecto.Changeset.put_change(:pending_archived_task_retention, :forever)
        |> Ecto.Changeset.put_change(:archived_task_retention_effective_at, nil)
        |> Repo.update()

      assert %{pending_archived_task_retention: ["is invalid"]} = errors_on(changeset)
    end

    test "a valid pending change and period save" do
      policy = stored_policy()
      requester = user_fixture()

      {:ok, policy} =
        policy
        |> SecurityPolicy.archived_task_retention_changeset(%{
          "archived_task_retention" => "days",
          "archived_task_retention_days" => 90
        })
        |> Repo.update()

      {:ok, policy} =
        policy
        |> SecurityPolicy.pending_archived_task_retention_changeset(%{
          "pending_archived_task_retention" => "days",
          "pending_archived_task_retention_days" => 30,
          "archived_task_retention_effective_at" => @now,
          "archived_task_retention_requested_by_id" => requester.id
        })
        |> Repo.update()

      reloaded = Repo.get!(SecurityPolicy, policy.id)
      assert reloaded.archived_task_retention == :days
      assert reloaded.archived_task_retention_days == 90
      assert reloaded.pending_archived_task_retention_days == 30
      assert reloaded.archived_task_retention_requested_by_id == requester.id
    end
  end

  describe "the sizes of change a device may approve (W3451)" do
    @mobile_fields [:phone_max_files, :phone_max_lines, :tablet_max_files, :tablet_max_lines]

    defp mobile_limits(policy), do: Map.take(policy, @mobile_fields)

    test "changeset/3 casts all four, and editable_fields/0 lists them" do
      cs =
        changeset(%{
          "phone_max_files" => "4",
          "phone_max_lines" => "60",
          "tablet_max_files" => "20",
          "tablet_max_lines" => "900"
        })

      assert cs.valid?

      assert cs.changes == %{
               phone_max_files: 4,
               phone_max_lines: 60,
               tablet_max_files: 20,
               tablet_max_lines: 900
             }

      assert @mobile_fields -- SecurityPolicy.editable_fields() == []
    end

    test "a new policy has none, and a blank value takes one away" do
      assert mobile_limits(%SecurityPolicy{}) == Map.new(@mobile_fields, &{&1, nil})

      set = struct!(SecurityPolicy, [organization_id: 1] ++ Enum.map(@mobile_fields, &{&1, 5}))
      cs = @mobile_fields |> Map.new(&{to_string(&1), ""}) |> changeset(set)

      assert cs.valid?
      assert cs |> apply_changes() |> mobile_limits() == Map.new(@mobile_fields, &{&1, nil})
    end

    test "changeset/3 accepts zero and the highest value of each range" do
      assert SecurityPolicy.mobile_max_files_range() == 0..10_000
      assert SecurityPolicy.mobile_max_lines_range() == 0..1_000_000

      assert changeset(Map.new(@mobile_fields, &{&1, 0})).valid?

      assert changeset(%{
               phone_max_files: 10_000,
               phone_max_lines: 1_000_000,
               tablet_max_files: 10_000,
               tablet_max_lines: 1_000_000
             }).valid?
    end

    test "changeset/3 refuses a negative value, one above the range, and a fraction" do
      low = errors_on(changeset(Map.new(@mobile_fields, &{&1, -1})))
      assert low == Map.new(@mobile_fields, &{&1, ["must be greater than or equal to 0"]})

      high =
        errors_on(
          changeset(%{
            phone_max_files: 10_001,
            phone_max_lines: 1_000_001,
            tablet_max_files: 10_001,
            tablet_max_lines: 1_000_001
          })
        )

      assert high == %{
               phone_max_files: ["must be less than or equal to 10000"],
               phone_max_lines: ["must be less than or equal to 1000000"],
               tablet_max_files: ["must be less than or equal to 10000"],
               tablet_max_lines: ["must be less than or equal to 1000000"]
             }

      fraction = errors_on(changeset(Map.new(@mobile_fields, &{to_string(&1), "1.5"})))
      assert fraction == Map.new(@mobile_fields, &{&1, ["is invalid"]})
    end

    test "the database refuses a value outside phone_max_files_range" do
      policy = stored_policy()

      assert_check_violation("phone_max_files_range", fn ->
        write_around_changeset(policy, phone_max_files: -1)
      end)

      assert_check_violation("phone_max_files_range", fn ->
        write_around_changeset(policy, phone_max_files: 10_001)
      end)
    end

    test "the database refuses a value outside phone_max_lines_range" do
      policy = stored_policy()

      assert_check_violation("phone_max_lines_range", fn ->
        write_around_changeset(policy, phone_max_lines: -1)
      end)

      assert_check_violation("phone_max_lines_range", fn ->
        write_around_changeset(policy, phone_max_lines: 1_000_001)
      end)
    end

    test "the database refuses a value outside tablet_max_files_range" do
      policy = stored_policy()

      assert_check_violation("tablet_max_files_range", fn ->
        write_around_changeset(policy, tablet_max_files: -1)
      end)

      assert_check_violation("tablet_max_files_range", fn ->
        write_around_changeset(policy, tablet_max_files: 10_001)
      end)
    end

    test "the database refuses a value outside tablet_max_lines_range" do
      policy = stored_policy()

      assert_check_violation("tablet_max_lines_range", fn ->
        write_around_changeset(policy, tablet_max_lines: -1)
      end)

      assert_check_violation("tablet_max_lines_range", fn ->
        write_around_changeset(policy, tablet_max_lines: 1_000_001)
      end)
    end

    test "the check constraints map to changeset errors" do
      # Values the validations accept, then changed past them.
      cs =
        stored_policy()
        |> changeset_for(%{tablet_max_lines: 1})
        |> Ecto.Changeset.put_change(:tablet_max_lines, -1)

      assert {:error, refused} = Repo.update(cs)
      assert %{tablet_max_lines: ["is invalid"]} = errors_on(refused)
    end

    test "a change is audited with the old and new limits, and a save without them keeps them" do
      {_org, admin} = org_with_admin()

      assert {:ok, saved} =
               SecurityPolicies.update_policy(admin, %{
                 "phone_max_files" => "0",
                 "tablet_max_files" => "20"
               })

      assert %{phone_max_files: 0, phone_max_lines: nil, tablet_max_files: 20} = saved
      assert [event] = policy_events()

      assert event.metadata["old_values"] == %{
               "phone_max_files" => nil,
               "tablet_max_files" => nil
             }

      assert event.metadata["new_values"] == %{"phone_max_files" => 0, "tablet_max_files" => 20}

      # The settings page of today sends none of the four.
      assert {:ok, later} =
               SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})

      assert mobile_limits(later) == mobile_limits(saved)
    end

    test "a member cannot change them" do
      {org, _admin} = org_with_admin()
      member = user_fixture()
      organization_member_fixture(org, member)

      assert {:error, _refused} =
               SecurityPolicies.update_policy(member, %{"phone_max_files" => "10000"})

      refute Repo.get_by(SecurityPolicy, organization_id: org.id)
    end

    defp changeset_for(policy, attrs), do: SecurityPolicy.changeset(policy, attrs, @now)
  end
end
