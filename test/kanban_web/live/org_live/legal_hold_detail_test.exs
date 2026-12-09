defmodule KanbanWeb.OrgLive.LegalHoldDetailTest do
  @moduledoc """
  The org-admin page of one legal hold at `/org/legal-holds/:id` (W2882,
  design §6.6, §7.4): its details, its release requests, Release with a note
  and the estimate, Cancel release, and the refusals.

  Not async: hold rows can never be deleted, and the released-hold fixture
  takes a table lock held until the sandbox rolls back.
  """
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.LegalHolds
  alias Kanban.LegalHolds.ReleaseRequest
  alias Kanban.Notifications.LegalHoldEmailWorker
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo

  @refusal "You must be an org-admin of an Organization to access this page."
  @not_found "Legal hold not found."

  setup %{conn: conn} do
    org = organization_fixture(%{name: "Acme Org"})
    org_admin = user_fixture()
    organization_member_fixture(org, org_admin, :org_admin)

    hold =
      legal_hold_fixture(org, org_admin, %{
        matter_name: "Acme v. Initech",
        reason: "Keep the Initech contract records."
      })

    %{conn: log_in_user(conn, org_admin), org: org, org_admin: org_admin, hold: hold}
  end

  defp path(hold), do: ~p"/org/legal-holds/#{hold.id}"

  defp requests(hold),
    do: from(r in ReleaseRequest, where: r.legal_hold_id == ^hold.id) |> Repo.all()

  defp jobs, do: all_enqueued(worker: LegalHoldEmailWorker)

  defp release(lv, note) do
    lv |> form("#legal-hold-release-form", release: %{note: note}) |> render_submit()
  end

  test "shows the hold's details, reason and coverage, and a page title without the matter",
       ctx do
    {:ok, lv, html} = live(ctx.conn, path(ctx.hold))

    assert has_element?(lv, "#legal-hold-title", "Acme v. Initech")
    assert has_element?(lv, "#legal-hold-reason", "Keep the Initech contract records.")
    assert has_element?(lv, "#legal-hold-placed-by", ctx.org_admin.email)
    assert has_element?(lv, "#legal-hold-coverage", "0 boards")
    assert has_element?(lv, "#legal-hold-requests-empty")
    assert has_element?(lv, "#legal-hold-estimate", "about 0 archived tasks")
    assert html =~ "<title"
    refute html =~ ~r/<title[^>]*>[^<]*Initech/
    refute has_element?(lv, "#legal-hold-cancel-release")
  end

  test "requests a release with a note, shows its date and estimate, and Cancel release cancels it",
       ctx do
    {:ok, lv, _html} = live(ctx.conn, path(ctx.hold))

    {:ok, %{release_at: release_at}} =
      ctx.org_admin |> user_scope_fixture() |> LegalHolds.release_estimate(ctx.hold.id)

    assert render(lv) =~ KanbanWeb.LocalTime.format(release_at, :datetime)

    release(lv, "Counsel confirmed the matter settled.")

    assert [request] = requests(ctx.hold)
    assert request.note == "Counsel confirmed the matter settled."
    assert request.requested_by_id == ctx.org_admin.id

    assert has_element?(lv, "#release-request-#{request.id}[data-request-state='open']")
    assert has_element?(lv, "#release-request-#{request.id}", "Counsel confirmed")
    assert has_element?(lv, "#legal-hold-cancel-release")
    refute has_element?(lv, "#legal-hold-release-form")
    assert render(lv) =~ KanbanWeb.LocalTime.format(request.effective_at, :datetime)
    assert jobs() |> Enum.map(& &1.args["kind"]) == ["release_requested"]

    lv |> element("#legal-hold-cancel-release") |> render_click()

    assert [%{cancelled_at: %DateTime{}, cancelled_by_id: cancelled_by}] = requests(ctx.hold)
    assert cancelled_by == ctx.org_admin.id
    assert has_element?(lv, "#release-request-#{request.id}[data-request-state='cancelled']")
    assert has_element?(lv, "#legal-hold-release-form")
    refute has_element?(lv, "#legal-hold-cancel-release")
  end

  test "an empty release note is refused and nothing is requested", ctx do
    {:ok, lv, _html} = live(ctx.conn, path(ctx.hold))

    release(lv, "")
    assert render(lv) =~ "can&#39;t be blank"

    release(lv, String.duplicate("n", 501))
    assert render(lv) =~ "should be at most 500 character"

    assert requests(ctx.hold) == []
    assert jobs() == []
  end

  test "a second release request from a stale page is refused and emails nobody", ctx do
    {:ok, stale, _html} = live(ctx.conn, path(ctx.hold))
    {:ok, fresh, _html} = live(ctx.conn, path(ctx.hold))

    release(fresh, "First request.")
    Repo.delete_all(Oban.Job)

    release(stale, "Second request.")

    assert render(stale) =~ "A release of this hold is already pending."
    assert has_element?(stale, "#legal-hold-cancel-release")
    assert [%{note: "First request."}] = requests(ctx.hold)
    assert jobs() == []
  end

  test "a released hold shows neither Release nor Cancel release", ctx do
    released = released_legal_hold_fixture(ctx.org, ctx.org_admin)
    {:ok, lv, _html} = live(ctx.conn, path(released))

    assert has_element?(lv, "#legal-hold-state[data-hold-state='released']")
    assert has_element?(lv, "[data-request-state='applied']")
    refute has_element?(lv, "#legal-hold-release-form")
    refute has_element?(lv, "#legal-hold-cancel-release")

    render_submit(lv, "request_release", %{"release" => %{"note" => "Again"}})
    assert render(lv) =~ "This hold has already been released."
    render_click(lv, "cancel_release", %{})
    assert render(lv) =~ "This hold has no pending release."
    assert length(requests(released)) == 1
  end

  test "another Organization's hold, a missing id and one that is not a number redirect as not found",
       ctx do
    other = organization_fixture()
    other_hold = legal_hold_fixture(other, user_fixture())

    for target <- [
          path(other_hold),
          ~p"/org/legal-holds/0",
          ~p"/org/legal-holds/abc",
          ~p"/org/legal-holds/9223372036854775808"
        ] do
      assert {:error, {:live_redirect, %{to: "/org/legal-holds", flash: flash}}} =
               live(ctx.conn, target)

      assert flash["error"] == @not_found
    end
  end

  test "a non-string release note re-renders the form instead of crashing", ctx do
    {:ok, lv, _html} = live(ctx.conn, path(ctx.hold))

    for value <- [%{"x" => "1"}, ["a"]], event <- ["validate_note", "request_release"] do
      render_change(lv, event, %{"release" => %{"note" => value}})
      assert has_element?(lv, "#legal-hold-release-form")
    end

    assert requests(ctx.hold) == []
  end

  test "a member is refused on mount, and a demoted org-admin on every event", ctx do
    member = user_fixture()
    organization_member_fixture(ctx.org, member, :member)

    assert {:error, {:redirect, %{to: "/boards", flash: %{"error" => @refusal}}}} =
             ctx.conn |> log_in_user(member) |> live(path(ctx.hold))

    for event <- ["validate_note", "request_release", "cancel_release"] do
      {:ok, lv, _html} = live(ctx.conn, path(ctx.hold))

      from(m in OrganizationMember, where: m.user_id == ^ctx.org_admin.id)
      |> Repo.update_all(set: [role: :member])

      assert {:error, {:redirect, %{to: "/boards"}}} =
               render_click(lv, event, %{"release" => %{"note" => "Settled"}})

      from(m in OrganizationMember, where: m.user_id == ^ctx.org_admin.id)
      |> Repo.update_all(set: [role: :org_admin])
    end

    assert requests(ctx.hold) == []
  end

  test "an org-admin demoted, disabled or removed while the page is open is refused and audited",
       ctx do
    changes = [
      demoted: fn admin ->
        from(m in OrganizationMember, where: m.user_id == ^admin.id)
        |> Repo.update_all(set: [role: :member])
      end,
      disabled: fn admin ->
        admin |> User.disabled_changeset(DateTime.utc_now(:second)) |> Repo.update!()
      end,
      removed: fn admin ->
        from(m in OrganizationMember, where: m.user_id == ^admin.id) |> Repo.delete_all()
      end
    ]

    for {_change, apply_change} <- changes do
      admin = user_fixture()
      organization_member_fixture(ctx.org, admin, :org_admin)
      {:ok, lv, _html} = ctx.conn |> log_in_user(admin) |> live(path(ctx.hold))

      apply_change.(admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               render_click(lv, "request_release", %{"release" => %{"note" => "Settled"}})

      assert [_ | _] = AuditLog.list_events(action: :permission_denied, actor_user_id: admin.id)
    end

    assert requests(ctx.hold) == []
  end

  describe "signed and unsigned exports (W2884)" do
    setup ctx do
      saved = Application.fetch_env(:kanban, Kanban.AuditLog.Signing)

      on_exit(fn ->
        case saved do
          {:ok, config} -> Application.put_env(:kanban, Kanban.AuditLog.Signing, config)
          :error -> Application.delete_env(:kanban, Kanban.AuditLog.Signing)
        end
      end)

      workspace = Kanban.WorkspacesFixtures.org_workspace_fixture(ctx.org, name: "Held workspace")
      now = DateTime.truncate(DateTime.utc_now(), :second)

      insert = fn attrs ->
        %Kanban.Workspaces.Export.WorkspaceExport{
          workspace_id: workspace.id,
          legal_hold_id: ctx.hold.id,
          requested_by_id: ctx.org_admin.id,
          board_ids: []
        }
        |> struct(attrs)
        |> Repo.insert!()
      end

      ready = %{status: "succeeded", file_path: "/nowhere.zip", byte_size: 10, completed_at: now}
      ready = Map.put(ready, :expires_at, DateTime.add(now, 7, :day))

      %{
        signed: ready |> Map.put(:signed_key_id, "k-signed-key") |> insert.(),
        unsigned: insert.(ready),
        key_changed: insert.(%{status: "failed", error: "signing_key_changed"})
      }
    end

    defp signature(lv, export), do: element(lv, "#legal-hold-export-signature-#{export.id}")

    test "each export is marked signed or unsigned from its own row, even after a key is added, and a key-changed failure says to request it again",
         ctx do
      Application.put_env(:kanban, Kanban.AuditLog.Signing, [])
      {:ok, lv, _html} = live(ctx.conn, path(ctx.hold))

      assert has_element?(
               lv,
               ~s(#legal-hold-export-signature-#{ctx.signed.id}[data-signed="true"])
             )

      assert render(signature(lv, ctx.signed)) =~ "Signed with key k-signed-key"

      assert has_element?(
               lv,
               ~s(#legal-hold-export-signature-#{ctx.unsigned.id}[data-signed="false"])
             )

      assert render(signature(lv, ctx.unsigned)) =~
               "Unsigned: this archive can&#39;t be verified."

      refute has_element?(lv, "#legal-hold-export-signature-#{ctx.key_changed.id}")

      assert has_element?(
               lv,
               "#legal-hold-export-error-#{ctx.key_changed.id}",
               "The signing key changed while this archive was being built. Request the export again."
             )

      # A key added later changes nothing an existing export says.
      Application.put_env(:kanban, Kanban.AuditLog.Signing,
        private_key: :crypto.strong_rand_bytes(32)
      )

      {:ok, lv, _html} = live(ctx.conn, path(ctx.hold))

      assert has_element?(
               lv,
               ~s(#legal-hold-export-signature-#{ctx.unsigned.id}[data-signed="false"])
             )

      assert has_element?(
               lv,
               ~s(#legal-hold-export-signature-#{ctx.signed.id}[data-signed="true"])
             )
    end

    test "the signed, unsigned and key-changed messages read in every supported locale", ctx do
      checks = [
        {"#legal-hold-export-signature-#{ctx.unsigned.id}",
         "Unsigned: this archive can't be verified."},
        {"#legal-hold-export-error-#{ctx.key_changed.id}",
         "The signing key changed while this archive was being built. Request the export again."}
      ]

      for locale <- ~w(de en es fr ja pt zh) do
        {:ok, lv, _html} =
          ctx.conn |> Plug.Test.init_test_session(%{"locale" => locale}) |> live(path(ctx.hold))

        for {selector, msgid} <- checks do
          translated =
            Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
              Gettext.gettext(KanbanWeb.Gettext, msgid)
            end)

          if locale != "en", do: assert(translated != msgid, "#{locale} lacks #{msgid}")
          assert has_element?(lv, selector, translated), "#{locale}: #{msgid}"
        end

        signed =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            Gettext.gettext(KanbanWeb.Gettext, "Signed with key %{key_id}",
              key_id: "k-signed-key"
            )
          end)

        if locale != "en", do: assert(signed != "Signed with key k-signed-key", locale)
        assert has_element?(lv, "#legal-hold-export-signature-#{ctx.signed.id}", signed)
      end
    end
  end
end
