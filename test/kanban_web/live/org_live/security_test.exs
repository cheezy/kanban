defmodule KanbanWeb.OrgLive.SecurityTest do
  # Not async: the archived task retention tests set the site setting through
  # Application.put_env/3, which is global.
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.ArchivedTaskRetentionFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Notifications.LegalHoldEmailWorker
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Repo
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
      :ok = FeatureFlags.enable_for_user(:mobile_app_preview, org_admin)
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
      :ok = FeatureFlags.enable_for_user(:mobile_app_preview, other_admin)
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

    test "a crafted hide_titles_in_notifications value is dropped, not saved or shown",
         %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      html =
        render_hook(lv, "save", %{
          "security_policy" => %{"hide_titles_in_notifications" => "maybe"}
        })

      assert html =~ "Security policy saved."
      refute html =~ "is invalid"
      refute SecurityPolicies.policy_for_organization(org.id).hide_titles_in_notifications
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

  describe "when the hide-titles checkbox shows (W2911)" do
    @hide_titles_input ~s(input[name="security_policy[hide_titles_in_notifications]"])

    defp hide_titles_on!(org_admin) do
      {:ok, _policy} =
        SecurityPolicies.update_policy(org_admin, %{"hide_titles_in_notifications" => "true"})
    end

    test "the hide-titles checkbox is hidden for an unflagged org admin while the policy is off",
         %{conn: conn} do
      {:ok, lv, html} = live(conn, ~p"/org/security")

      assert has_element?(lv, "#security-policy-form")
      refute has_element?(lv, "#notification-privacy-policy")
      # the core checkbox's hidden "false" input goes with it
      refute has_element?(lv, @hide_titles_input)
      refute html =~ "Notification privacy"
    end

    test "it shows for a flagged org admin, and for anyone while the policy is already on",
         %{conn: conn, org_admin: org_admin} do
      :ok = FeatureFlags.enable_for_user(:mobile_app_preview, org_admin)
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      assert has_element?(lv, ~s(#notification-privacy-policy input[type="checkbox"]))
      refute has_element?(lv, "#{@hide_titles_input}[checked]")

      # the flag turned off while the policy is on keeps the checkbox visible
      hide_titles_on!(org_admin)
      :ok = FeatureFlags.disable_for_user(:mobile_app_preview, org_admin)
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      assert has_element?(lv, ~s(#notification-privacy-policy #{@hide_titles_input}[checked]))
    end

    test "an unflagged org admin can turn an active policy off, and the checkbox then goes",
         %{conn: conn, org: org, org_admin: org_admin} do
      hide_titles_on!(org_admin)
      {:ok, lv, _html} = live(conn, ~p"/org/security")

      assert submit(lv, %{"hide_titles_in_notifications" => "false"}) =~ "Security policy saved."

      refute SecurityPolicies.policy_for_organization(org.id).hide_titles_in_notifications
      refute has_element?(lv, "#notification-privacy-policy")
    end

    test "a crafted hide-titles value sent while the checkbox is hidden is refused",
         %{conn: conn, org: org} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      refute has_element?(lv, @hide_titles_input)

      for event <- ["validate", "save"] do
        render_hook(lv, event, %{
          "security_policy" => %{
            "require_two_factor" => "true",
            "hide_titles_in_notifications" => "true"
          }
        })
      end

      policy = SecurityPolicies.policy_for_organization(org.id)
      # the visible field still saved; the hidden one did not
      assert policy.require_two_factor
      refute policy.hide_titles_in_notifications
      refute has_element?(lv, "#notification-privacy-policy")
    end

    test "saving the form while the checkbox is hidden leaves hide_titles_in_notifications unchanged",
         %{conn: conn, org: org, org_admin: org_admin} do
      {:ok, lv, _html} = live(conn, ~p"/org/security")
      refute has_element?(lv, @hide_titles_input)

      # The policy goes on behind the open page, which still has no checkbox
      # and so sends no value for it.
      hide_titles_on!(org_admin)

      lv
      |> form("#security-policy-form",
        security_policy: %{"require_two_factor" => "true", "two_factor_grace_days" => "14"}
      )
      |> render_change()

      html = submit(lv, %{"require_two_factor" => "true", "two_factor_grace_days" => "14"})
      assert html =~ "Security policy saved."

      policy = SecurityPolicies.policy_for_organization(org.id)
      assert policy.require_two_factor
      assert policy.hide_titles_in_notifications
      assert SecurityPolicies.hide_titles?(org_admin)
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

  defp promote(user) do
    from(m in OrganizationMember, where: m.user_id == ^user.id)
    |> Repo.update_all(set: [role: :org_admin])
  end
end
