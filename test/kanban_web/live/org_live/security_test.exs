defmodule KanbanWeb.OrgLive.SecurityTest do
  # Not async: the archived task retention tests set the site setting through
  # Application.put_env/3, which is global.
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.ArchivedTaskRetentionFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.Devices.Attestation
  alias Kanban.Notifications.LegalHoldEmailWorker
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Repo
  alias Kanban.Reviews.Approval
  alias Kanban.Reviews.MobileGuard
  alias Kanban.Reviews.MobileLimits
  alias Kanban.Tasks
  alias KanbanWeb.LocalTime
  alias KanbanWeb.OrgLive.ArchivedRetentionCard

  @refusal "You must be an org-admin of an Organization to access this page."

  setup %{conn: conn} do
    org = organization_fixture(%{name: "Acme Widgets"})
    org_admin = user_fixture()
    organization_member_fixture(org, org_admin, :org_admin)

    %{conn: log_in_user(conn, org_admin), org: org, org_admin: org_admin}
  end

  defp submit(lv, params) do
    lv |> form("#security-policy-form", security_policy: params) |> render_submit()
  end

  describe "access control" do
    test "a member is refused on the server and the refusal is audited", %{conn: conn, org: org} do
      member = user_fixture()
      organization_member_fixture(org, member)

      assert {:error, {:redirect, %{to: "/boards", flash: flash}}} =
               live(log_in_user(conn, member), ~p"/org/security")

      assert flash["error"] == @refusal
      assert [event] = AuditLog.list_events(action: :permission_denied, actor_user_id: member.id)
      assert event.metadata["gate"] == "require_org_admin"
    end

    test "a user outside the Organization and a site admin are refused", %{conn: conn} do
      for user <- [user_fixture(), admin_fixture()] do
        assert {:error, {:redirect, %{to: "/boards"}}} =
                 live(log_in_user(conn, user), ~p"/org/security")
      end
    end

    test "a visitor is sent to log in" do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(build_conn(), ~p"/org/security")
    end

    test "an org-admin demoted while the page is open is refused on validate",
         %{conn: conn, org_admin: org_admin} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      demote(org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               lv
               |> form("#security-policy-form",
                 security_policy: %{"two_factor_grace_days" => "3"}
               )
               |> render_change()
    end

    test "an org-admin demoted while the page is open is refused on save and nothing is written",
         %{conn: conn, org: org, org_admin: org_admin} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      demote(org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               submit(lv, %{"require_two_factor" => "true"})

      assert SecurityPolicies.policy_for_organization(org.id).id == nil

      assert [event] =
               AuditLog.list_events(action: :permission_denied, actor_user_id: org_admin.id)

      assert event.metadata["gate"] == "require_org_admin"
    end
  end

  defp demote(user) do
    from(m in OrganizationMember, where: m.user_id == ^user.id)
    |> Repo.update_all(set: [role: :member])
  end

  describe "the policy form" do
    test "shows the defaults and the console links to it", %{conn: conn} do
      {:ok, lv, html} = live(conn, ~p"/org/security")

      assert html =~ "Security policy for Acme Widgets"
      assert html =~ "Members who sign in through single sign-on are not affected."
      assert has_element?(lv, ~s(input[name="security_policy[two_factor_grace_days]"][value="7"]))
      refute has_element?(lv, "#two-factor-enforced-at")

      {:ok, console, _html} = live(conn, ~p"/org")
      assert has_element?(console, ~s(#org-security-link[href="/org/security"]))
    end

    test "the 2FA enforcement time renders local and localised", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      submit(lv, %{"require_two_factor" => "true"})

      {1, _} =
        from(p in SecurityPolicy, where: p.organization_id == ^org.id)
        |> Repo.update_all(set: [two_factor_enforced_at: ~U[2026-10-01 09:00:00Z]])

      {:ok, lv, _html} =
        conn
        |> Plug.Test.init_test_session(%{"timezone" => "America/Toronto", "locale" => "es"})
        |> live(~p"/org/security")

      assert has_element?(lv, "#two-factor-enforced-at", "1 de octubre de 2026, 05:00")
      refute lv |> element("#two-factor-enforced-at") |> render() =~ "UTC"
    end

    test "an org-admin saves require-2FA, grace days and retention, and it is audited",
         %{conn: conn, org: org, org_admin: org_admin} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      html =
        submit(lv, %{
          "require_two_factor" => "true",
          "two_factor_grace_days" => "14",
          "audit_retention_days" => "365"
        })

      assert html =~ "Security policy saved."
      assert has_element?(lv, "#two-factor-enforced-at")

      policy = SecurityPolicies.policy_for_organization(org.id)
      assert %SecurityPolicy{require_two_factor: true, two_factor_grace_days: 14} = policy
      assert policy.audit_retention_days == 365

      assert [event] =
               AuditLog.list_events(
                 action: :organization_policy_updated,
                 actor_user_id: org_admin.id
               )

      assert event.organization_id == org.id
    end

    test "an org admin toggles the policy and an audit row is written",
         %{conn: conn, org: org, org_admin: org_admin} do
      {:ok, lv, html} = live(conn, ~p"/org/security")

      assert html =~ "Notification privacy"

      assert has_element?(
               lv,
               ~s(#notification-privacy-policy input[type="checkbox"][name="security_policy[hide_titles_in_notifications]"])
             )

      refute has_element?(
               lv,
               ~s(input[name="security_policy[hide_titles_in_notifications]"][checked])
             )

      assert submit(lv, %{"hide_titles_in_notifications" => "true"}) =~ "Security policy saved."

      assert SecurityPolicies.policy_for_organization(org.id).hide_titles_in_notifications
      assert SecurityPolicies.hide_titles?(org_admin)

      assert has_element?(
               lv,
               ~s(input[name="security_policy[hide_titles_in_notifications]"][checked])
             )

      assert [event] =
               AuditLog.list_events(
                 action: :organization_policy_updated,
                 actor_user_id: org_admin.id
               )

      assert event.organization_id == org.id
      assert event.metadata["old_values"] == %{"hide_titles_in_notifications" => false}
      assert event.metadata["new_values"] == %{"hide_titles_in_notifications" => true}
    end

    test "a member can't change it", %{conn: conn, org: org} do
      member = user_fixture()
      organization_member_fixture(org, member)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(log_in_user(conn, member), ~p"/org/security")

      assert {:error, :unauthorized} =
               SecurityPolicies.update_policy(member, %{"hide_titles_in_notifications" => "true"})

      assert SecurityPolicies.policy_for_organization(org.id).id == nil
      refute SecurityPolicies.hide_titles?(member)
      assert AuditLog.list_events(action: :organization_policy_updated) == []
    end

    test "out-of-range values show errors and save nothing", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      html =
        lv
        |> form("#security-policy-form",
          security_policy: %{"two_factor_grace_days" => "31", "audit_retention_days" => "30"}
        )
        |> render_change()

      assert html =~ "must be less than or equal to 30"
      assert html =~ "must be greater than or equal to 90"

      html = submit(lv, %{"two_factor_grace_days" => "0", "audit_retention_days" => "4000"})
      assert html =~ "must be greater than or equal to 1"
      assert html =~ "must be less than or equal to 3650"
      assert SecurityPolicies.policy_for_organization(org.id).id == nil
    end

    # D5: saving the form unchanged shows the flash and writes nothing.
    test "a no-op save by another admin shows the saved flash and keeps the last editor",
         %{conn: conn, org: org, org_admin: org_admin} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      submit(lv, %{"require_two_factor" => "true", "two_factor_grace_days" => "14"})
      saved = SecurityPolicies.policy_for_organization(org.id)

      stamped = ~U[2026-10-01 09:00:00Z]

      {1, _} =
        from(p in SecurityPolicy, where: p.id == ^saved.id)
        |> Repo.update_all(set: [updated_at: stamped])

      other_admin = user_fixture()
      organization_member_fixture(org, other_admin, :org_admin)
      {:ok, other_lv, _html} = live(log_in_user(build_conn(), other_admin), ~p"/org/security")

      html =
        submit(other_lv, %{
          "require_two_factor" => "true",
          "two_factor_grace_days" => "14",
          "audit_retention_days" => "",
          "hide_titles_in_notifications" => "false"
        })

      assert html =~ "Security policy saved."
      reloaded = Repo.get!(SecurityPolicy, saved.id)
      assert reloaded.updated_by_id == org_admin.id
      assert reloaded.updated_at == stamped

      assert [_one] = AuditLog.list_events(action: :organization_policy_updated)

      assert AuditLog.list_events(
               action: :organization_policy_updated,
               actor_user_id: other_admin.id
             ) == []
    end

    test "an empty retention keeps audit events forever", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      submit(lv, %{"audit_retention_days" => "400"})
      submit(lv, %{"audit_retention_days" => ""})

      assert SecurityPolicies.policy_for_organization(org.id).audit_retention_days == nil
    end
  end

  # D441: a value that is not a string failed the cast but stayed in the
  # changeset params, so the re-rendered input raised and crashed the view.
  describe "the refuse-code-diffs checkbox (W2991)" do
    test "an org admin turns the policy on and off, and both changes are audited",
         %{conn: conn, org: org, org_admin: org_admin} do
      {:ok, lv, html} = live(conn, ~p"/org/security")

      assert html =~ "Code diffs"

      assert has_element?(
               lv,
               ~s(#code-diff-policy input[type="checkbox"][name="security_policy[refuse_code_diffs]"])
             )

      refute has_element?(lv, ~s(input[name="security_policy[refuse_code_diffs]"][checked]))

      assert submit(lv, %{"refuse_code_diffs" => "true"}) =~ "Security policy saved."
      assert SecurityPolicies.policy_for_organization(org.id).refuse_code_diffs
      assert has_element?(lv, ~s(input[name="security_policy[refuse_code_diffs]"][checked]))

      assert submit(lv, %{"refuse_code_diffs" => "false"}) =~ "Security policy saved."
      refute SecurityPolicies.policy_for_organization(org.id).refuse_code_diffs

      events =
        AuditLog.list_events(action: :organization_policy_updated, actor_user_id: org_admin.id)

      assert [on, off] = Enum.sort_by(events, & &1.id)

      assert on.metadata["new_values"] == %{"refuse_code_diffs" => true}
      assert off.metadata["new_values"] == %{"refuse_code_diffs" => false}
    end

    test "Only an Organization admin can change the policy", %{conn: conn, org: org} do
      member = user_fixture()
      organization_member_fixture(org, member)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(log_in_user(conn, member), ~p"/org/security")

      assert {:error, :unauthorized} =
               SecurityPolicies.update_policy(member, %{"refuse_code_diffs" => "true"})

      refute SecurityPolicies.policy_for_organization(org.id).refuse_code_diffs
      assert AuditLog.list_events(action: :organization_policy_updated) == []
    end

    test "a demoted admin's save of the policy is refused and nothing is written",
         %{conn: conn, org: org, org_admin: org_admin} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      demote(org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               submit(lv, %{"refuse_code_diffs" => "true"})

      refute SecurityPolicies.policy_for_organization(org.id).refuse_code_diffs
    end

    test "the setting is translated", %{conn: conn} do
      {:ok, lv, _html} =
        conn
        |> Plug.Test.init_test_session(%{"locale" => "de"})
        |> live(~p"/org/security")

      assert has_element?(lv, "#code-diff-policy", "Alle Code-Diffs ablehnen")
      assert has_element?(lv, "#code-diff-policy", "Code-Diffs")
    end
  end

  describe "the mobile approvals card (W3452)" do
    @limit_fields ~w(phone_max_files phone_max_lines tablet_max_files tablet_max_lines)

    defp limit_name(field), do: ~s|input[name="security_policy[#{field}]"]|
    defp limit_input(field), do: "#mobile-approval-policy " <> limit_name(field)

    defp shown?(lv, field, value),
      do: has_element?(lv, ~s|#{limit_input(field)}[value="#{value}"]|)

    # Where this field's own errors show, not those of any other field.
    defp error_place(field), do: "div.fieldset:has(#{limit_name(field)}) > p"
    defp error_beside?(lv, field, message), do: has_element?(lv, error_place(field), message)

    defp fields_with_errors(lv),
      do: Enum.filter(@limit_fields, &has_element?(lv, error_place(&1)))

    defp limits(org) do
      org.id
      |> SecurityPolicies.policy_for_organization()
      |> Map.take([:phone_max_files, :phone_max_lines, :tablet_max_files, :tablet_max_lines])
    end

    @no_limits %{
      phone_max_files: nil,
      phone_max_lines: nil,
      tablet_max_files: nil,
      tablet_max_lines: nil
    }

    # Each save's old and new values, oldest first.
    defp policy_changes do
      [action: :organization_policy_updated]
      |> AuditLog.list_events(order: :asc)
      |> Enum.map(&{&1.actor_user_id, &1.metadata["old_values"], &1.metadata["new_values"]})
    end

    defp second_admin!(org) do
      admin = user_fixture()
      organization_member_fixture(org, admin, :org_admin)
      admin
    end

    test "an admin saves the four limits", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      assert submit(lv, %{
               "phone_max_files" => "4",
               "phone_max_lines" => "200",
               "tablet_max_files" => "40",
               "tablet_max_lines" => "3000"
             }) =~ "Security policy saved."

      assert limits(org) == %{
               phone_max_files: 4,
               phone_max_lines: 200,
               tablet_max_files: 40,
               tablet_max_lines: 3000
             }

      # Shown after the save, and to whoever opens the page next.
      assert shown?(lv, "phone_max_files", 4)
      {:ok, reopened, _html} = live(conn, ~p"/org/security")
      assert shown?(reopened, "phone_max_files", 4)
      assert shown?(reopened, "phone_max_lines", 200)
      assert shown?(reopened, "tablet_max_files", 40)
      assert shown?(reopened, "tablet_max_lines", 3000)
    end

    test "each field is a whole number in the policy's range, empty at first", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      assert has_element?(lv, "#mobile-approval-policy h2", "Mobile approvals")
      assert has_element?(lv, "#mobile-approval-phone legend", "Phone")
      assert has_element?(lv, "#mobile-approval-tablet legend", "Tablet")

      files = ~s|[type="number"][min="0"][max="10000"]:not([value]):not([step])|
      lines = ~s|[type="number"][min="0"][max="1000000"]:not([value]):not([step])|

      assert has_element?(lv, "#mobile-approval-phone " <> limit_name("phone_max_files") <> files)
      assert has_element?(lv, "#mobile-approval-phone " <> limit_name("phone_max_lines") <> lines)

      assert has_element?(
               lv,
               "#mobile-approval-tablet " <> limit_name("tablet_max_files") <> files
             )

      assert has_element?(
               lv,
               "#mobile-approval-tablet " <> limit_name("tablet_max_lines") <> lines
             )

      assert has_element?(lv, "#mobile-approval-phone label", "Changed files (0 to 10000)")
      assert has_element?(lv, "#mobile-approval-tablet label", "Changed lines (0 to 1000000)")
    end

    # The browser stops a half-typed number, a fraction and a number out of range
    # at the submit, unless the form says novalidate.
    test "the form leaves the browser's own number check on", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      assert has_element?(lv, "#security-policy-form")
      refute has_element?(lv, "#security-policy-form[novalidate]")
      refute has_element?(lv, "#save-security-policy[formnovalidate]")
    end

    test "the help says what empty means, with Stride's own numbers", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      files = MobileGuard.max_files()
      lines = MobileGuard.max_changed_lines()

      assert has_element?(
               lv,
               "#mobile-approval-empty",
               "An empty field keeps Stride's rule: #{files} files and #{lines} lines on a phone, and no limit on a tablet."
             )

      assert has_element?(
               lv,
               ~s(#{limit_input("phone_max_files")}[placeholder="Stride's limit: #{files}"])
             )

      assert has_element?(
               lv,
               ~s(#{limit_input("phone_max_lines")}[placeholder="Stride's limit: #{lines}"])
             )

      assert has_element?(lv, ~s(#{limit_input("tablet_max_files")}[placeholder="No limit"]))
      assert has_element?(lv, ~s(#{limit_input("tablet_max_lines")}[placeholder="No limit"]))
    end

    test "the help says when a higher phone limit counts", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      assert has_element?(
               lv,
               "#mobile-approval-raised",
               "A phone limit above #{MobileGuard.max_files()} files or #{MobileGuard.max_changed_lines()} lines counts only on a phone that Apple or Google confirmed."
             )

      assert has_element?(lv, "#mobile-approval-raised", "A lower limit counts on every phone.")
    end

    test "the help says to use files when code diffs are refused", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      assert has_element?(
               lv,
               "#mobile-approval-no-diffs",
               "Stride has no lines to count, so set the limits of files."
             )
    end

    test "both groups of fields point a screen reader at the help", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      described = ~s([aria-describedby="mobile-approval-help"])
      assert has_element?(lv, "fieldset#mobile-approval-phone" <> described)
      assert has_element?(lv, "fieldset#mobile-approval-tablet" <> described)
      assert has_element?(lv, "#mobile-approval-help #mobile-approval-zero")
    end

    test "clearing a field restores the default", %{conn: conn, org: org} do
      security_policy_fixture(org, %{phone_max_files: 4, tablet_max_files: 40})
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      submit(lv, %{"phone_max_files" => "", "tablet_max_files" => ""})

      assert limits(org) == @no_limits
      refute has_element?(lv, limit_input("phone_max_files") <> "[value]")

      policy = SecurityPolicies.policy_for_organization(org.id)
      assert MobileLimits.resolve(policy, :phone, false).max_files == MobileGuard.max_files()
      assert MobileLimits.resolve(policy, :tablet, false).max_files == nil
    end

    test "clearing one field keeps the other three", %{conn: conn, org: org} do
      security_policy_fixture(org, %{
        phone_max_files: 4,
        phone_max_lines: 200,
        tablet_max_files: 40,
        tablet_max_lines: 3000
      })

      {:ok, lv, _html} = live(conn, ~p"/org/security")
      submit(lv, %{"phone_max_lines" => ""})

      assert limits(org) == %{
               phone_max_files: 4,
               phone_max_lines: nil,
               tablet_max_files: 40,
               tablet_max_lines: 3000
             }
    end

    test "a field of spaces is empty", %{conn: conn, org: org} do
      security_policy_fixture(org, %{phone_max_files: 4})
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      submit(lv, %{"phone_max_files" => "   "})

      assert limits(org) == @no_limits
      assert fields_with_errors(lv) == []
    end

    test "a saved change is in the audit log with both values",
         %{conn: conn, org: org, org_admin: org_admin} do
      security_policy_fixture(org, %{phone_max_files: 4, tablet_max_lines: 3000})
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      submit(lv, %{"phone_max_files" => "6", "tablet_max_lines" => ""})

      assert policy_changes() == [
               {org_admin.id, %{"phone_max_files" => 4, "tablet_max_lines" => 3000},
                %{"phone_max_files" => 6, "tablet_max_lines" => nil}}
             ]

      assert [%{organization_id: organization_id}] =
               AuditLog.list_events(action: :organization_policy_updated)

      assert organization_id == org.id
    end

    test "saving the same limits again writes no second audit event", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      submit(lv, %{"phone_max_files" => "4"})
      assert submit(lv, %{"phone_max_files" => "4"}) =~ "Security policy saved."

      assert [_one] = policy_changes()
    end

    test "zero is saved and explained", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      submit(lv, %{"phone_max_files" => "0", "tablet_max_lines" => "0"})

      assert limits(org) == %{@no_limits | phone_max_files: 0, tablet_max_lines: 0}
      assert shown?(lv, "phone_max_files", 0)
      assert shown?(lv, "tablet_max_lines", 0)
      refute has_element?(lv, limit_input("phone_max_lines") <> "[value]")

      assert has_element?(
               lv,
               "#mobile-approval-zero",
               "Zero, for files or for lines, stops every approval on that kind of device."
             )
    end

    test "zero and empty are two different values in the audit log",
         %{conn: conn, org_admin: org_admin} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      submit(lv, %{"tablet_max_files" => "0"})
      submit(lv, %{"tablet_max_files" => ""})

      assert policy_changes() == [
               {org_admin.id, %{"tablet_max_files" => nil}, %{"tablet_max_files" => 0}},
               {org_admin.id, %{"tablet_max_files" => 0}, %{"tablet_max_files" => nil}}
             ]
    end

    test "a negative number, a fraction and text are each refused", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      submit(lv, %{
        "phone_max_files" => "-1",
        "phone_max_lines" => "1.5",
        "tablet_max_files" => "ten"
      })

      assert error_beside?(lv, "phone_max_files", "must be greater than or equal to 0")
      assert error_beside?(lv, "phone_max_lines", "is invalid")
      assert error_beside?(lv, "tablet_max_files", "is invalid")
      assert fields_with_errors(lv) == ~w(phone_max_files phone_max_lines tablet_max_files)

      assert limits(org) == @no_limits
      assert policy_changes() == []
    end

    test "every field refuses a negative number while it is typed", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      lv
      |> form("#security-policy-form", security_policy: Map.new(@limit_fields, &{&1, "-1"}))
      |> render_change()

      assert fields_with_errors(lv) == @limit_fields
    end

    test "one wrong field keeps the right ones from being saved, and what was typed stays",
         %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      submit(lv, %{"phone_max_files" => "4", "phone_max_lines" => "2e3x"})

      assert limits(org) == @no_limits
      assert fields_with_errors(lv) == ["phone_max_lines"]
      assert shown?(lv, "phone_max_files", 4)
      assert shown?(lv, "phone_max_lines", "2e3x")
    end

    test "the largest values are saved and one more is refused", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      submit(lv, %{"phone_max_files" => "10000", "tablet_max_lines" => "1000000"})
      assert limits(org) == %{@no_limits | phone_max_files: 10_000, tablet_max_lines: 1_000_000}

      submit(lv, %{"phone_max_files" => "10001", "tablet_max_lines" => "1000001"})
      assert error_beside?(lv, "phone_max_files", "must be less than or equal to 10000")
      assert error_beside?(lv, "tablet_max_lines", "must be less than or equal to 1000000")
      assert limits(org) == %{@no_limits | phone_max_files: 10_000, tablet_max_lines: 1_000_000}
    end

    test "a number no database column holds is refused, not raised", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      submit(lv, %{
        "phone_max_files" => "9223372036854775808",
        "tablet_max_files" => String.duplicate("9", 40)
      })

      assert fields_with_errors(lv) == ~w(phone_max_files tablet_max_files)
      assert limits(org) == @no_limits
    end

    test "the later save wins and the page shows it", %{conn: conn, org: org} do
      {:ok, first, _html} = live(conn, ~p"/org/security")

      {:ok, second, _html} =
        live(log_in_user(build_conn(), second_admin!(org)), ~p"/org/security")

      submit(first, %{"phone_max_files" => "5"})
      submit(second, %{"phone_max_files" => "8"})

      assert limits(org).phone_max_files == 8
      assert shown?(second, "phone_max_files", 8)

      {:ok, reopened, _html} = live(conn, ~p"/org/security")
      assert shown?(reopened, "phone_max_files", 8)
    end

    test "both changes are in the audit log", %{conn: conn, org: org, org_admin: org_admin} do
      other_admin = second_admin!(org)
      {:ok, first, _html} = live(conn, ~p"/org/security")
      {:ok, second, _html} = live(log_in_user(build_conn(), other_admin), ~p"/org/security")

      submit(first, %{"phone_max_files" => "5"})
      submit(second, %{"phone_max_files" => "8"})

      assert policy_changes() == [
               {org_admin.id, %{"phone_max_files" => nil}, %{"phone_max_files" => 5}},
               {other_admin.id, %{"phone_max_files" => 5}, %{"phone_max_files" => 8}}
             ]
    end

    # The form sends every field, so a page opened before another admin's save puts
    # back what it was opened with. The audit log says so, and the page shows it.
    test "a page opened earlier puts back the fields it shows, and the audit log names them",
         %{conn: conn, org: org, org_admin: org_admin} do
      other_admin = second_admin!(org)
      {:ok, first, _html} = live(conn, ~p"/org/security")
      {:ok, second, _html} = live(log_in_user(build_conn(), other_admin), ~p"/org/security")

      submit(first, %{"phone_max_files" => "5"})
      submit(second, %{"tablet_max_files" => "20"})

      assert limits(org) == %{@no_limits | tablet_max_files: 20}
      refute has_element?(second, limit_input("phone_max_files") <> "[value]")

      assert policy_changes() == [
               {org_admin.id, %{"phone_max_files" => nil}, %{"phone_max_files" => 5}},
               {other_admin.id, %{"phone_max_files" => 5, "tablet_max_files" => nil},
                %{"phone_max_files" => nil, "tablet_max_files" => 20}}
             ]
    end

    test "Only an Organization admin may save; a member sees no field and saves nothing",
         %{conn: conn, org: org} do
      member = user_fixture()
      organization_member_fixture(org, member)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(log_in_user(conn, member), ~p"/org/security")

      assert {:error, :unauthorized} =
               SecurityPolicies.update_policy(member, %{"phone_max_files" => "4"})

      assert limits(org) == @no_limits
      assert policy_changes() == []
    end

    test "an admin demoted while the page is open is refused on the save event",
         %{conn: conn, org: org, org_admin: org_admin} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      demote(org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               submit(lv, %{"phone_max_files" => "4", "tablet_max_files" => "0"})

      assert limits(org) == @no_limits
      assert policy_changes() == []

      assert [event] =
               AuditLog.list_events(action: :permission_denied, actor_user_id: org_admin.id)

      assert event.metadata["gate"] == "require_org_admin"
    end

    test "an admin demoted while the page is open is refused while typing a limit",
         %{conn: conn, org_admin: org_admin} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      demote(org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               lv
               |> form("#security-policy-form", security_policy: %{"phone_max_files" => "4"})
               |> render_change()
    end

    test "a save reads only the policy's own fields",
         %{conn: conn, org: org, org_admin: org_admin} do
      other_org = organization_fixture()
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      render_hook(lv, "save", %{
        "security_policy" => %{
          "phone_max_files" => "4",
          "organization_id" => to_string(other_org.id),
          "updated_by_id" => "0",
          "archived_task_retention" => "forever",
          "max_files" => "9000"
        }
      })

      policy = SecurityPolicies.policy_for_organization(org.id)
      assert policy.phone_max_files == 4
      assert policy.updated_by_id == org_admin.id
      assert policy.archived_task_retention == :site
      assert SecurityPolicies.policy_for_organization(other_org.id).id == nil

      assert policy_changes() == [
               {org_admin.id, %{"phone_max_files" => nil}, %{"phone_max_files" => 4}}
             ]
    end

    # As for the retention days: a value that is not a string is a blank one.
    test "a crafted list, map or number clears the limit and is audited",
         %{conn: conn, org: org, org_admin: org_admin} do
      security_policy_fixture(org, %{
        phone_max_files: 4,
        phone_max_lines: 200,
        tablet_max_files: 40,
        tablet_max_lines: 3000
      })

      {:ok, lv, _html} = live(conn, ~p"/org/security")

      crafted = %{
        "phone_max_files" => ["9000"],
        "phone_max_lines" => %{"a" => "1"},
        "tablet_max_files" => 9000
      }

      assert render_hook(lv, "validate", %{"security_policy" => crafted}) =~ "Mobile approvals"
      assert render_hook(lv, "save", %{"security_policy" => crafted}) =~ "Security policy saved."

      # A field that was not sent keeps its value.
      assert limits(org) == %{@no_limits | tablet_max_lines: 3000}

      assert policy_changes() == [
               {org_admin.id,
                %{"phone_max_files" => 4, "phone_max_lines" => 200, "tablet_max_files" => 40},
                %{"phone_max_files" => nil, "phone_max_lines" => nil, "tablet_max_files" => nil}}
             ]
    end

    defp in_locale(conn, locale) do
      {:ok, lv, _html} =
        conn
        |> Plug.Test.init_test_session(%{"locale" => locale})
        |> live(~p"/org/security")

      lv
    end

    test "the German page shows the translated help", %{conn: conn} do
      lv = in_locale(conn, "de")

      assert has_element?(lv, "#mobile-approval-policy h2", "Mobile Genehmigungen")
      assert has_element?(lv, "#mobile-approval-phone legend", "Telefon")
      assert has_element?(lv, "#mobile-approval-phone label", "Geänderte Dateien (0 bis 10000)")
      assert has_element?(lv, "#mobile-approval-empty", "10 Dateien und 500 Zeilen")
      assert has_element?(lv, "#mobile-approval-zero", "verhindert jede Genehmigung")
      assert has_element?(lv, "#mobile-approval-raised", "das Apple oder Google bestätigt hat")
    end

    test "the Japanese page shows the translated help", %{conn: conn} do
      lv = in_locale(conn, "ja")

      assert has_element?(lv, "#mobile-approval-policy h2", "モバイルでの承認")
      assert has_element?(lv, "#mobile-approval-tablet legend", "タブレット")
      assert has_element?(lv, "#mobile-approval-tablet label", "変更行数（0〜1000000）")
      assert has_element?(lv, "#mobile-approval-empty", "10 ファイルと 500 行")
      assert has_element?(lv, "#mobile-approval-zero", "一切承認できなくなります")
      assert has_element?(lv, "#mobile-approval-raised", "Apple または Google が確認した")
    end

    test "the errors are in the reader's language", %{conn: conn} do
      german = in_locale(conn, "de")
      submit(german, %{"phone_max_files" => "-1", "phone_max_lines" => "x"})
      assert error_beside?(german, "phone_max_files", "muss größer oder gleich 0 sein")
      refute error_beside?(german, "phone_max_lines", "is invalid")

      japanese = in_locale(conn, "ja")
      submit(japanese, %{"tablet_max_files" => "10001", "tablet_max_lines" => "x"})
      assert error_beside?(japanese, "tablet_max_files", "10000")
      refute error_beside?(japanese, "tablet_max_files", "must be less than")
      refute error_beside?(japanese, "tablet_max_lines", "is invalid")
    end

    # A label never wraps, so the two fields sit side by side only from the sm
    # breakpoint up and each group may shrink.
    test "the fields stack on a narrow screen in German and Japanese", %{conn: conn} do
      stacked = ".min-w-0 > .grid.grid-cols-1.sm\\:grid-cols-2 > .fieldset"

      assert has_element?(in_locale(conn, "de"), "#mobile-approval-phone" <> stacked)
      assert has_element?(in_locale(conn, "ja"), "#mobile-approval-tablet" <> stacked)
    end
  end

  # The phone's side is what the app does: read the review, ask for a challenge,
  # sign it and approve.
  describe "a limit saved on the page, on the approval route (W3452)" do
    setup %{org: org, org_admin: org_admin} do
      board = board_fixture(org_admin)
      review = column_fixture(board, %{name: "Review", position: 1})
      column_fixture(board, %{name: "Done", position: 2})
      move_board_to_organization(board, org)

      %{review: review, phone: device!(org_admin, :phone), tablet: device!(org_admin, :tablet)}
    end

    defp device!(user, device_class) do
      key = approval_keypair_fixture()

      {device, tokens} =
        device_with_tokens_fixture(Scope.for_user(user), %{
          device_class: device_class,
          approval_public_key: key.public_key
        })

      %{device: device, token: tokens.access_token, private_key: key.private_key}
    end

    # Stores the check as Google's route does once it passes.
    defp confirmed_by_google!(%{device: device}) do
      device
      |> Attestation.passed_changeset(:play_integrity, :production, [], DateTime.utc_now())
      |> Repo.update!()
    end

    # A task waiting for review that changed `files` files, one line in each.
    defp pending_task!(column, files) do
      {:ok, task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{needs_review: true, completed_by_agent: "Claude"})

      task
      |> Ecto.Changeset.change(
        review_requested_at: ~U[2026-11-18 09:30:00Z],
        changed_files:
          Enum.map(1..files, &%{"path" => "lib/f#{&1}.ex", "diff" => "@@ -0,0 +1 @@\n+line"})
      )
      |> Repo.update!()
    end

    defp as_device(device) do
      build_conn()
      |> put_req_header("authorization", "Bearer " <> device.token)
      |> put_req_header("content-type", "application/json")
    end

    defp challenge(device, task) do
      detail = device |> as_device() |> get("/api/me/reviews/#{task.id}") |> json_response(200)
      body = %{"review_fingerprint" => detail["data"]["review_fingerprint"]}

      device
      |> as_device()
      |> post("/api/me/reviews/#{task.id}/approval_challenge", Jason.encode!(body))
    end

    # The body of an approval signed for a challenge the server just gave.
    defp signed!(device, task) do
      data = device |> challenge(task) |> json_response(201) |> Map.fetch!("data")
      {:ok, requested_at, 0} = DateTime.from_iso8601(data["review_requested_at"])
      message = Approval.signing_string(data["nonce"], task.id, requested_at)

      %{
        "review_requested_at" => data["review_requested_at"],
        "nonce" => data["nonce"],
        "signature" => sign_approval(device.private_key, message)
      }
    end

    defp approve(device, task, body),
      do: device |> as_device() |> post("/api/me/reviews/#{task.id}/approve", Jason.encode!(body))

    defp review_status(task), do: Repo.get!(Tasks.Task, task.id).review_status

    test "the limit saved here refuses the next phone approval over it", ctx do
      task = pending_task!(ctx.review, 3)
      # Three files are within Stride's limit, so the server gives a challenge.
      body = signed!(ctx.phone, task)

      {:ok, lv, _html} = live(ctx.conn, ~p"/org/security")
      submit(lv, %{"phone_max_files" => "2"})

      assert %{
               "error" => "too_large_for_phone",
               "device_limits" => %{"max_files" => 2, "max_files_set_by" => "organization"}
             } = ctx.phone |> approve(task, body) |> json_response(422)

      refute review_status(task) == :approved

      # Clearing it on the page lets the same phone approve the same change.
      submit(lv, %{"phone_max_files" => ""})
      assert ctx.phone |> approve(task, signed!(ctx.phone, task)) |> json_response(200)
      assert review_status(task) == :approved
    end

    test "zero saved here stops phones, and tablets still approve", ctx do
      task = pending_task!(ctx.review, 1)
      {:ok, lv, _html} = live(ctx.conn, ~p"/org/security")
      submit(lv, %{"phone_max_lines" => "0"})

      assert %{"error" => "too_large_for_phone", "message" => message} =
               ctx.phone |> challenge(task) |> json_response(422)

      assert message =~ "does not allow approving on a phone"
      assert ctx.tablet |> approve(task, signed!(ctx.tablet, task)) |> json_response(200)
    end

    test "a tablet limit saved here refuses a tablet and leaves phones alone", ctx do
      task = pending_task!(ctx.review, 3)
      {:ok, lv, _html} = live(ctx.conn, ~p"/org/security")
      submit(lv, %{"tablet_max_files" => "2"})

      assert %{"device_limits" => %{"max_files" => 2}} =
               ctx.tablet |> challenge(task) |> json_response(422)

      assert ctx.phone |> approve(task, signed!(ctx.phone, task)) |> json_response(200)
    end

    test "a phone limit above Stride's does nothing on a phone nobody confirmed", ctx do
      task = pending_task!(ctx.review, MobileGuard.max_files() + 1)
      {:ok, lv, _html} = live(ctx.conn, ~p"/org/security")
      submit(lv, %{"phone_max_files" => "9000"})

      assert %{"device_limits" => %{"max_files" => max_files, "max_files_set_by" => "stride"}} =
               ctx.phone |> challenge(task) |> json_response(422)

      assert max_files == MobileGuard.max_files()
    end

    test "a phone limit above Stride's counts on a phone Google confirmed", ctx do
      task = pending_task!(ctx.review, MobileGuard.max_files() + 1)
      {:ok, lv, _html} = live(ctx.conn, ~p"/org/security")
      submit(lv, %{"phone_max_files" => "9000"})
      confirmed_by_google!(ctx.phone)

      assert ctx.phone |> approve(task, signed!(ctx.phone, task)) |> json_response(200)
    end
  end

  describe "malformed params" do
    test "a map- or list-valued field does not crash the policy form", %{
      conn: conn,
      org: org,
      org_admin: org_admin
    } do
      # Stored as true, so a checkbox value that was blanked instead of
      # dropped shows: Ecto casts a blank to the schema default, false.
      {:ok, _policy} =
        SecurityPolicies.update_policy(org_admin, %{"hide_titles_in_notifications" => "true"})

      {:ok, lv, _html} = live(conn, ~p"/org/security")

      for event <- ["validate", "save"],
          field <- [
            "require_two_factor",
            "two_factor_grace_days",
            "audit_retention_days",
            "hide_titles_in_notifications"
          ],
          value <- [%{"a" => "1"}, [%{"a" => "1"}], 42] do
        html = render_hook(lv, event, %{"security_policy" => %{field => value}})

        assert Process.alive?(lv.pid)
        assert html =~ "security-policy-form"
      end

      policy = SecurityPolicies.policy_for_organization(org.id)
      refute policy.require_two_factor
      # the crafted values were dropped, so the stored true stands
      assert policy.hide_titles_in_notifications
    end

    test "a missing or non-map security_policy param is ignored", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      for event <- ["validate", "save"],
          payload <- [%{}, %{"security_policy" => "x"}, %{"security_policy" => [1]}] do
        assert render_hook(lv, event, payload) =~ "security-policy-form"
        assert Process.alive?(lv.pid)
      end

      assert SecurityPolicies.policy_for_organization(org.id).id == nil
    end

    test "a demoted admin sending malformed params is refused and audited",
         %{conn: conn, org_admin: org_admin} do
      events =
        for event <- ["validate", "save"],
            payload <- [
              %{"security_policy" => "x"},
              %{"security_policy" => %{"two_factor_grace_days" => %{"a" => "1"}}}
            ],
            do: {event, payload}

      for {event, payload} <- events do
        from(m in OrganizationMember, where: m.user_id == ^org_admin.id)
        |> Repo.update_all(set: [role: :org_admin])

        {:ok, lv, _html} = live(conn, ~p"/org/security")
        demote(org_admin)

        assert {:error, {:redirect, %{to: "/boards"}}} = render_hook(lv, event, payload)
      end

      assert length(AuditLog.list_events(action: :permission_denied, actor_user_id: org_admin.id)) ==
               length(events)
    end
  end

  describe "the hide-titles checkbox" do
    @hide_titles_input ~s(input[name="security_policy[hide_titles_in_notifications]"])

    defp hide_titles_on!(org_admin) do
      {:ok, _policy} =
        SecurityPolicies.update_policy(org_admin, %{"hide_titles_in_notifications" => "true"})
    end

    test "every org admin sees the hide-titles checkbox",
         %{conn: conn, org: org, org_admin: org_admin} do
      # No flag and the policy off: the card and the checkbox still show.
      {:ok, lv, html} = live(conn, ~p"/org/security")

      assert html =~ "Notification privacy"
      assert has_element?(lv, ~s(#notification-privacy-policy input[type="checkbox"]))
      assert has_element?(lv, "#notification-privacy-policy #{@hide_titles_input}")
      refute has_element?(lv, "#{@hide_titles_input}[checked]")

      assert submit(lv, %{"hide_titles_in_notifications" => "true"}) =~ "Security policy saved."

      assert SecurityPolicies.policy_for_organization(org.id).hide_titles_in_notifications
      assert SecurityPolicies.hide_titles?(org_admin)
      assert has_element?(lv, ~s(#notification-privacy-policy #{@hide_titles_input}[checked]))
    end

    test "an org admin can turn an active policy off, and the checkbox stays",
         %{conn: conn, org: org, org_admin: org_admin} do
      hide_titles_on!(org_admin)
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      assert has_element?(lv, ~s(#notification-privacy-policy #{@hide_titles_input}[checked]))

      assert submit(lv, %{"hide_titles_in_notifications" => "false"}) =~ "Security policy saved."

      refute SecurityPolicies.policy_for_organization(org.id).hide_titles_in_notifications
      assert has_element?(lv, "#notification-privacy-policy #{@hide_titles_input}")
      refute has_element?(lv, "#{@hide_titles_input}[checked]")
    end

    test "saving other fields keeps the stored hide-titles value",
         %{conn: conn, org: org, org_admin: org_admin} do
      hide_titles_on!(org_admin)
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      html = submit(lv, %{"require_two_factor" => "true", "two_factor_grace_days" => "14"})
      assert html =~ "Security policy saved."

      policy = SecurityPolicies.policy_for_organization(org.id)
      assert policy.require_two_factor
      assert policy.hide_titles_in_notifications
      assert has_element?(lv, "#{@hide_titles_input}[checked]")
    end
  end

  describe "archived task retention card" do
    setup %{org: org, org_admin: org_admin} do
      put_site_days(nil)
      name(org_admin, "Ada Admin")
      %{column: org_column(org)}
    end

    defp name(user, name) do
      from(u in User, where: u.id == ^user.id) |> Repo.update_all(set: [name: name])
    end

    defp choose(lv, choice) do
      lv
      |> form("#archived-task-retention-form",
        archived_retention: %{"archived_task_retention" => choice}
      )
      |> render_change()
    end

    defp save_retention(lv, %{"archived_task_retention" => "days"} = params) do
      choose(lv, "days")
      lv |> form("#archived-task-retention-form", archived_retention: params) |> render_submit()
    end

    defp save_retention(lv, params) do
      choose(lv, params["archived_task_retention"])
      lv |> form("#archived-task-retention-form", archived_retention: params) |> render_submit()
    end

    defp stored(org), do: SecurityPolicies.policy_for_organization(org.id)

    defp retention_events do
      from(e in Kanban.AuditLog.AuditEvent, where: like(e.action, "archived_task_retention%"))
      |> Repo.all()
    end

    defp old_tasks(column, n) do
      at = :second |> DateTime.utc_now() |> DateTime.add(-40 * 24 * 60 * 60, :second)
      for _ <- 1..n, do: archived_task(column, at)
    end

    test "the card shows the three choices, the site setting's current value and the no-recovery line",
         %{conn: conn} do
      put_site_days(90)
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      assert has_element?(lv, "#archived-task-retention", "Archived task retention")
      refute has_element?(lv, "#security-policy-form #archived-task-retention")
      refute has_element?(lv, "#security-policy-form [name*=archived]")

      for {value, label} <- [
            {"site", "Follow the site setting"},
            {"forever", "Forever"},
            {"days", "A number of days"}
          ] do
        assert has_element?(lv, ~s(#archived-task-retention-form option[value="#{value}"]), label)
      end

      assert has_element?(lv, "#archived-task-retention-form option[value=site][selected]")

      assert has_element?(
               lv,
               "#archived-retention-site-value",
               "Follow the site setting: currently 90 days."
             )

      assert has_element?(
               lv,
               "#archived-task-retention",
               "Deleted archived tasks can't be recovered, and their files are deleted with them."
             )

      refute has_element?(lv, ~s(input[name="archived_retention[archived_task_retention_days]"]))
      refute has_element?(lv, "#archived-retention-pending")

      choose(lv, "days")

      assert has_element?(
               lv,
               ~s(input[name="archived_retention[archived_task_retention_days]"][min="30"][max="3650"])
             )
    end

    test "Follow the site setting says kept forever when the site setting is unset", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      assert has_element?(
               lv,
               "#archived-retention-site-value",
               "Follow the site setting: currently kept forever."
             )
    end

    test "saving a longer period applies at once and shows it", %{
      conn: conn,
      org: org,
      org_admin: admin
    } do
      put_site_days(90)
      {:ok, _} = SecurityPolicies.set_archived_task_retention(admin, days_attrs(120))
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      assert has_element?(
               lv,
               ~s(input[name="archived_retention[archived_task_retention_days]"][value="120"])
             )

      html = save_retention(lv, %{"archived_task_retention" => "forever"})

      assert html =~ "Archived task retention saved. It applies now."
      refute has_element?(lv, "#confirm-archived-retention")
      refute has_element?(lv, "#archived-retention-pending")
      assert %{archived_task_retention: :forever, archived_task_retention_days: nil} = stored(org)
      assert has_element?(lv, "#archived-task-retention-form option[value=forever][selected]")
    end

    test "saving the period already in force says nothing changed", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      assert save_retention(lv, %{"archived_task_retention" => "forever"}) =~
               "Nothing changed. That period is already in force."

      assert retention_events() == []
    end

    test "saving a shorter period opens the confirmation with the estimated count and date",
         %{conn: conn, org: org, column: column} do
      old_tasks(column, 2)
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      save_retention(lv, days_attrs(30))

      effective = :second |> DateTime.utc_now() |> DateTime.add(7 * 24 * 60 * 60, :second)

      assert has_element?(
               lv,
               "#archived-retention-confirm-text",
               "This shorter period applies from #{LocalTime.format(effective, :date)}. It will delete about 2 archived tasks then."
             )

      assert stored(org).id == nil
      assert retention_events() == []
    end

    test "confirming schedules the change and shows the pending notice with who asked and its date",
         %{conn: conn, org: org, column: column} do
      old_tasks(column, 1)
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      save_retention(lv, days_attrs(30))

      html = lv |> element("#confirm-archived-retention") |> render_click()

      policy = stored(org)
      date = LocalTime.format(policy.archived_task_retention_effective_at, :date)
      assert html =~ "The shorter period is scheduled. It applies from #{date}."

      assert %{
               archived_task_retention: :site,
               pending_archived_task_retention: :days,
               pending_archived_task_retention_days: 30
             } = policy

      refute has_element?(lv, "#confirm-archived-retention")
      assert has_element?(lv, "#archived-retention-pending", "A shorter period is waiting")
      assert has_element?(lv, "#archived-retention-pending-period", "30 days")
      assert has_element?(lv, "#archived-retention-pending-requester", "Ada Admin")
      assert has_element?(lv, "#archived-retention-pending-date", date)
      assert has_element?(lv, "#cancel-archived-retention-change", "Cancel change")
    end

    test "cancelling the confirmation saves nothing", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      save_retention(lv, days_attrs(30))
      assert has_element?(lv, "#confirm-archived-retention")
      lv |> element("#cancel-archived-retention-confirm") |> render_click()
      refute has_element?(lv, "#confirm-archived-retention")

      # Escape and click-away run the modal's on_cancel, which pushes the same event.
      save_retention(lv, days_attrs(30))
      render_click(lv, "cancel_archived_task_retention", %{})
      refute has_element?(lv, "#confirm-archived-retention")

      assert stored(org).id == nil
      assert retention_events() == []
      assert all_enqueued(worker: LegalHoldEmailWorker) == []
    end

    test "a confirm with no confirmation open does nothing", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      render_click(lv, "confirm_archived_task_retention", %{
        "archived_retention" => days_attrs(30)
      })

      assert stored(org).id == nil
      refute has_element?(lv, "#archived-retention-pending")
    end

    test "Cancel change clears the pending notice", %{conn: conn, org: org, org_admin: admin} do
      {:ok, _} = SecurityPolicies.set_archived_task_retention(admin, days_attrs(30))
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      assert has_element?(lv, "#archived-retention-pending")

      html = lv |> element("#cancel-archived-retention-change") |> render_click()

      assert html =~ "The waiting change was cancelled."
      refute has_element?(lv, "#archived-retention-pending")
      assert stored(org).pending_archived_task_retention == nil
    end

    test "Cancel change after another org-admin already cancelled says none waits",
         %{conn: conn, org: org, org_admin: admin} do
      {:ok, _} = SecurityPolicies.set_archived_task_retention(admin, days_attrs(30))
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      other = user_fixture()
      organization_member_fixture(org, other, :org_admin)
      {:ok, _} = SecurityPolicies.cancel_archived_task_retention_change(other)

      html = lv |> element("#cancel-archived-retention-change") |> render_click()

      assert html =~ "No change is waiting now."
      refute has_element?(lv, "#archived-retention-pending")
    end

    test "the days input refuses 29 and 3651 with the changeset's message", %{
      conn: conn,
      org: org
    } do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      for {days, message} <- [
            {29, "must be greater than or equal to 30"},
            {3651, "must be less than or equal to 3650"}
          ] do
        choose(lv, "days")

        assert lv
               |> form("#archived-task-retention-form", archived_retention: days_attrs(days))
               |> render_change() =~ message

        assert save_retention(lv, days_attrs(days)) =~ message
        refute has_element?(lv, "#confirm-archived-retention")
      end

      assert stored(org).id == nil
    end

    test "a crafted save with too few days or an unknown choice gets an error and writes nothing",
         %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      render_hook(lv, "save_archived_task_retention", %{"archived_retention" => days_attrs(10)})
      assert render(lv) =~ "must be greater than or equal to 30"

      render_hook(lv, "save_archived_task_retention", %{
        "archived_retention" => %{"archived_task_retention" => "weekly"}
      })

      assert render(lv) =~ "is invalid"

      assert stored(org).id == nil
      assert retention_events() == []
    end

    test "a member demoted while the page is open is refused and redirected on save, confirm and cancel",
         %{conn: conn, org: org, org_admin: admin} do
      events = [
        {"validate_archived_task_retention", %{"archived_retention" => days_attrs(30)}},
        {"save_archived_task_retention", %{"archived_retention" => days_attrs(30)}},
        {"confirm_archived_task_retention", %{}},
        {"cancel_archived_task_retention", %{}},
        {"cancel_archived_task_retention_change", %{}}
      ]

      for {event, payload} <- events do
        promote(admin)
        {:ok, lv, _html} = live(conn, ~p"/org/security")
        save_retention(lv, days_attrs(30))
        assert has_element?(lv, "#confirm-archived-retention")
        demote(admin)

        assert {:error, {:redirect, %{to: "/boards"}}} = render_hook(lv, event, payload), event
      end

      assert stored(org).id == nil

      assert length(AuditLog.list_events(action: :permission_denied, actor_user_id: admin.id)) ==
               5
    end

    test "the shared policy form's save leaves the archived task retention unchanged even with crafted params",
         %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      render_hook(lv, "save", %{
        "security_policy" => %{
          "audit_retention_days" => "",
          "archived_task_retention" => "days",
          "archived_task_retention_days" => "30",
          "pending_archived_task_retention" => "days",
          "archived_task_retention_requested_by_id" => "1"
        }
      })

      policy = stored(org)
      assert policy.archived_task_retention == :site
      assert policy.archived_task_retention_days == nil
      assert policy.pending_archived_task_retention == nil
    end

    test "a save after another org-admin scheduled a change replaces it and the card shows the new pending notice",
         %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      other = user_fixture()
      organization_member_fixture(org, other, :org_admin)
      name(other, "Bo Other")
      {:ok, _} = SecurityPolicies.set_archived_task_retention(other, days_attrs(60))

      save_retention(lv, days_attrs(30))
      html = lv |> element("#confirm-archived-retention") |> render_click()

      policy = stored(org)
      date = LocalTime.format(policy.archived_task_retention_effective_at, :date)
      assert html =~ "Your shorter period replaced the waiting change. It applies from #{date}."
      assert policy.pending_archived_task_retention_days == 30
      assert has_element?(lv, "#archived-retention-pending-requester", "Ada Admin")
      assert has_element?(lv, "#archived-retention-pending-period", "30 days")
    end

    test "a longer save while a change waits replaces it and applies at once",
         %{conn: conn, org: org, org_admin: admin} do
      put_site_days(90)
      {:ok, _} = SecurityPolicies.set_archived_task_retention(admin, days_attrs(30))
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      assert save_retention(lv, %{"archived_task_retention" => "forever"}) =~
               "The waiting change was replaced. The new period applies now."

      assert %{pending_archived_task_retention: nil, archived_task_retention: :forever} =
               stored(org)

      refute has_element?(lv, "#archived-retention-pending")
    end

    test "confirming after the waiting change was applied meanwhile still follows the rules",
         %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      save_retention(lv, days_attrs(30))

      # The nightly run (or another tab) puts 30 days in force meanwhile; the
      # preview wrote nothing, so this is the Organization's first policy row.
      Repo.insert!(%SecurityPolicy{
        organization_id: org.id,
        archived_task_retention: :days,
        archived_task_retention_days: 30
      })

      html = lv |> element("#confirm-archived-retention") |> render_click()

      assert html =~ "Nothing changed. That period is already in force."
      assert %{archived_task_retention: :days, pending_archived_task_retention: nil} = stored(org)
    end

    test "a crafted non-string param is treated as blank and does not crash", %{
      conn: conn,
      org: org
    } do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      for value <- [%{"x" => "1"}, ["days"], 42],
          event <- ["validate_archived_task_retention", "save_archived_task_retention"] do
        render_hook(lv, event, %{
          "archived_retention" => %{
            "archived_task_retention" => value,
            "archived_task_retention_days" => value
          }
        })

        assert render(lv) =~ "can&#39;t be blank"
      end

      for payload <- [%{}, %{"archived_retention" => "days"}, %{"archived_retention" => [1]}] do
        render_hook(lv, "save_archived_task_retention", payload)
        render_hook(lv, "validate_archived_task_retention", payload)
      end

      assert stored(org).id == nil
    end

    test "the pending notice shows a deleted requester as a deleted account",
         %{conn: conn, org: org, org_admin: admin} do
      {:ok, _} = SecurityPolicies.set_archived_task_retention(admin, days_attrs(30))

      from(p in SecurityPolicy, where: p.organization_id == ^org.id)
      |> Repo.update_all(set: [archived_task_retention_requested_by_id: nil])

      {:ok, lv, _html} = live(conn, ~p"/org/security")
      assert has_element?(lv, "#archived-retention-pending-requester", "A deleted account")
    end

    test "the card works with no policy row yet", %{conn: conn, org: org} do
      assert Repo.get_by(SecurityPolicy, organization_id: org.id) == nil
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      assert has_element?(lv, "#archived-task-retention-form option[value=site][selected]")
    end

    test "the card renders translated in ja", %{conn: conn, org_admin: admin, column: column} do
      put_site_days(90)
      old_tasks(column, 2)
      {:ok, _} = SecurityPolicies.set_archived_task_retention(admin, days_attrs(60))
      conn = Plug.Test.init_test_session(conn, %{"locale" => "ja"})
      {:ok, _lv, html} = live(conn, ~p"/org/security")

      assert html =~ "アーカイブ済みタスクの保持"
      refute html =~ "Archived task retention"
      refute html =~ "Follow the site setting"
    end

    test "the pending date, plural counts and site value line read correctly in every locale",
         %{conn: conn, org: org, org_admin: admin, column: column} do
      put_site_days(90)
      old_tasks(column, 2)

      for locale <- ~w(de en es fr ja pt zh) do
        {:ok, _} = SecurityPolicies.set_archived_task_retention(admin, days_attrs(60))
        policy = stored(org)
        locale_conn = Plug.Test.init_test_session(conn, %{"locale" => locale})
        {:ok, lv, _html} = live(locale_conn, ~p"/org/security")
        save_retention(lv, days_attrs(30))
        effective = :second |> DateTime.utc_now() |> DateTime.add(7 * 24 * 60 * 60, :second)

        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          site =
            Gettext.ngettext(
              KanbanWeb.Gettext,
              "Follow the site setting: currently %{count} day.",
              "Follow the site setting: currently %{count} days.",
              90
            )

          period = Gettext.ngettext(KanbanWeb.Gettext, "%{count} day", "%{count} days", 60)
          pending_date = LocalTime.format(policy.archived_task_retention_effective_at, :date)

          assert has_element?(lv, "#archived-retention-site-value", site), locale
          assert has_element?(lv, "#archived-retention-pending-period", period), locale
          assert has_element?(lv, "#archived-retention-pending-date", pending_date), locale

          assert has_element?(
                   lv,
                   "#archived-retention-confirm-text",
                   ArchivedRetentionCard.confirmation_sentence(2, effective)
                 ),
                 locale

          refute site =~ "%{count}", locale
        end)

        {:ok, _} = SecurityPolicies.cancel_archived_task_retention_change(admin)
      end
    end
  end

  describe "ArchivedRetentionCard.confirmation_sentence/2" do
    test "the confirmation sentence uses the singular for one task" do
      at = ~U[2026-12-15 12:00:00Z]
      date = LocalTime.format(at, :date)

      assert ArchivedRetentionCard.confirmation_sentence(1, at) ==
               "This shorter period applies from #{date}. It will delete about 1 archived task then."

      assert ArchivedRetentionCard.confirmation_sentence(3, at) =~ "about 3 archived tasks then."
    end
  end

  describe "ArchivedRetentionCard.params/1" do
    test "drops the days unless the choice is days and blanks non-strings" do
      assert ArchivedRetentionCard.params(%{
               "archived_task_retention" => "forever",
               "archived_task_retention_days" => "30"
             }) ==
               %{"archived_task_retention" => "forever"}

      attrs = days_attrs(30)
      assert ArchivedRetentionCard.params(attrs) == attrs

      assert ArchivedRetentionCard.params(%{"archived_task_retention" => 42}) == %{
               "archived_task_retention" => ""
             }
    end
  end

  # "Security policy saved." beside a refused save reads as if it was saved.
  describe "the message of an earlier save (W3452)" do
    test "a refused limit clears it, and nothing is stored", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      assert submit(lv, %{"phone_max_files" => "5"}) =~ "Security policy saved."

      html = submit(lv, %{"phone_max_files" => "1e0", "phone_max_lines" => "7"})

      refute html =~ "Security policy saved."
      assert error_beside?(lv, "phone_max_files", "is invalid")
      assert limits(org) == %{@no_limits | phone_max_files: 5}
    end

    test "a refused field of another card clears it", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      assert submit(lv, %{"phone_max_files" => "5"}) =~ "Security policy saved."

      refute submit(lv, %{"audit_retention_days" => "30"}) =~ "Security policy saved."
    end

    test "a good save after a refused one shows it again", %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      submit(lv, %{"tablet_max_lines" => "-1"})

      assert submit(lv, %{"tablet_max_lines" => "0"}) =~ "Security policy saved."
      assert limits(org).tablet_max_lines == 0
    end

    test "a refused archived task retention clears it", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      assert submit(lv, %{"phone_max_files" => "5"}) =~ "Security policy saved."

      refute save_retention(lv, days_attrs(0)) =~ "Security policy saved."
    end
  end

  defp promote(user) do
    from(m in OrganizationMember, where: m.user_id == ^user.id)
    |> Repo.update_all(set: [role: :org_admin])
  end
end
