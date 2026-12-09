defmodule KanbanWeb.OrgLive.LegalHoldFormTest do
  @moduledoc """
  The org-admin Place a hold page at `/org/legal-holds/new` (W2882, design
  §6.1, §6.3): the matter, reason and scope fields, Pause audit log retention
  for an Organization hold only, the confirmation, and the refusals.

  Not async: hold rows can never be deleted, and the hold limit takes a lock.
  """
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.LegalHolds
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.Notifications.LegalHoldEmailWorker
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo

  @refusal "You must be an org-admin of an Organization to access this page."
  @matter "Acme v. Initech"
  @reason "Counsel asked us to keep every record."

  setup %{conn: conn} do
    org = organization_fixture(%{name: "Acme Org"})
    org_admin = user_fixture()
    other_admin = user_fixture()
    organization_member_fixture(org, org_admin, :org_admin)
    organization_member_fixture(org, other_admin, :org_admin)

    workspace = org_workspace_fixture(org)
    board = place_board_in_workspace(workspace)

    other_org = organization_fixture()
    other_board = other_org |> org_workspace_fixture() |> place_board_in_workspace()

    %{
      conn: log_in_user(conn, org_admin),
      org: org,
      org_admin: org_admin,
      other_admin: other_admin,
      workspace: workspace,
      board: board,
      other_board: other_board
    }
  end

  defp holds(org), do: from(h in LegalHold, where: h.organization_id == ^org.id) |> Repo.all()

  defp review(lv, params) do
    lv
    |> form("#legal-hold-form", hold: Map.merge(%{matter_name: @matter, reason: @reason}, params))
    |> render_submit()
  end

  test "places an Organization hold with Pause audit log retention and emails every org-admin",
       ctx do
    {:ok, lv, html} = live(ctx.conn, ~p"/org/legal-holds/new")

    assert html =~ "Place a legal hold"
    assert has_element?(lv, "#hold_pauses_audit_retention[checked]")
    assert has_element?(lv, "#hold_scope option[value='organization']", "Acme Org")
    assert has_element?(lv, "#hold_scope option[value='workspace:#{ctx.workspace.id}']")
    assert has_element?(lv, "#hold_scope option[value='board:#{ctx.board.id}']")

    review(lv, %{scope: "organization"})

    assert has_element?(lv, "#legal-hold-confirm-matter", @matter)
    assert has_element?(lv, "#legal-hold-confirm-scope", "Acme Org")
    assert has_element?(lv, "#legal-hold-confirm-pause")
    assert has_element?(lv, "#legal-hold-confirm-stops")
    assert render(lv) =~ "A hold covers deletes that start after it is saved."
    assert holds(ctx.org) == []

    lv |> element("#legal-hold-place") |> render_click()

    [hold] = holds(ctx.org)
    assert hold.scope_type == :organization
    assert hold.scope_id == ctx.org.id
    assert hold.pauses_audit_retention
    assert hold.placed_by_id == ctx.org_admin.id

    {path, flash} = assert_redirect(lv)
    assert path == ~p"/org/legal-holds/#{hold.id}"
    assert flash["info"] =~ "Legal hold placed"
    refute flash["info"] =~ @matter

    recipients =
      [worker: LegalHoldEmailWorker]
      |> all_enqueued()
      |> Enum.map(& &1.args["user_id"])
      |> Enum.sort()

    assert recipients == Enum.sort([ctx.org_admin.id, ctx.other_admin.id])
  end

  test "a board hold has no pause, and the box can be turned off for an Organization hold", ctx do
    {:ok, lv, _html} = live(ctx.conn, ~p"/org/legal-holds/new")

    lv
    |> form("#legal-hold-form", hold: %{scope: "board:#{ctx.board.id}"})
    |> render_change()

    refute has_element?(lv, "#hold_pauses_audit_retention")
    refute has_element?(lv, "#legal-hold-form-pause-error")

    review(lv, %{scope: "board:#{ctx.board.id}"})
    refute has_element?(lv, "#legal-hold-confirm-pause")
    lv |> element("#legal-hold-place") |> render_click()

    assert [%{scope_type: :board, pauses_audit_retention: false} = board_hold] = holds(ctx.org)
    assert board_hold.scope_id == ctx.board.id

    {:ok, lv, _html} = live(ctx.conn, ~p"/org/legal-holds/new")
    review(lv, %{scope: "organization", pauses_audit_retention: "false"})
    refute has_element?(lv, "#legal-hold-confirm-pause")
    lv |> element("#legal-hold-place") |> render_click()

    assert ctx.org
           |> holds()
           |> Enum.any?(&(&1.scope_type == :organization and not &1.pauses_audit_retention))
  end

  test "a pause sent for a board is refused and places nothing", ctx do
    {:ok, lv, _html} = live(ctx.conn, ~p"/org/legal-holds/new")

    render_submit(lv, "review", %{
      "hold" => %{
        "matter_name" => @matter,
        "reason" => @reason,
        "scope" => "board:#{ctx.board.id}",
        "pauses_audit_retention" => "true"
      }
    })

    assert has_element?(lv, "#legal-hold-form-pause-error")
    refute has_element?(lv, "#legal-hold-confirm")
    render_click(lv, "place", %{})
    assert holds(ctx.org) == []
  end

  test "refuses a 101st active hold and the matter name and reason length limits with a translated message",
       ctx do
    {:ok, lv, _html} = live(ctx.conn, ~p"/org/legal-holds/new")

    review(lv, %{matter_name: String.duplicate("m", 121), scope: "organization"})
    assert render(lv) =~ "should be at most 120 character"
    refute has_element?(lv, "#legal-hold-confirm")

    review(lv, %{reason: String.duplicate("r", 2001), scope: "organization"})
    assert render(lv) =~ "should be at most 2000 character"
    refute has_element?(lv, "#legal-hold-confirm")

    review(lv, %{matter_name: "", scope: "organization"})
    assert render(lv) =~ "can&#39;t be blank"

    review(lv, %{
      matter_name: String.duplicate("m", 120),
      reason: String.duplicate("r", 2000),
      scope: "organization"
    })

    assert has_element?(lv, "#legal-hold-confirm")

    for _n <- 1..LegalHolds.max_active_holds(), do: legal_hold_fixture(ctx.org, ctx.org_admin)
    count = length(holds(ctx.org))

    lv |> element("#legal-hold-place") |> render_click()

    assert has_element?(lv, "#legal-hold-form-error", "the most it can have")
    assert length(holds(ctx.org)) == count

    Gettext.put_locale(KanbanWeb.Gettext, "de")
    assert KanbanWeb.OrgLive.LegalHoldForm.error_text(:hold_limit_reached) =~ "100"

    refute KanbanWeb.OrgLive.LegalHoldForm.error_text(:hold_limit_reached) =~
             "the most it can have"
  after
    Gettext.put_locale(KanbanWeb.Gettext, "en")
  end

  test "a board or workspace id from another Organization places nothing", ctx do
    {:ok, lv, _html} = live(ctx.conn, ~p"/org/legal-holds/new")

    for scope <- [
          "board:#{ctx.other_board.id}",
          "workspace:#{ctx.other_board.workspace_id}",
          "board:abc",
          "team:#{ctx.board.id}"
        ] do
      render_submit(lv, "review", %{
        "hold" => %{"matter_name" => @matter, "reason" => @reason, "scope" => scope}
      })

      render_click(lv, "place", %{})
    end

    assert holds(ctx.org) == []
    assert all_enqueued(worker: LegalHoldEmailWorker) == []
  end

  test "an Organization with no workspaces offers only the Organization and can place it",
       %{conn: conn} do
    lonely = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(lonely, admin, :org_admin)

    {:ok, lv, _html} = conn |> log_in_user(admin) |> live(~p"/org/legal-holds/new")

    assert has_element?(lv, "#hold_scope option[value='organization']")
    refute has_element?(lv, "#hold_scope optgroup")

    review(lv, %{scope: "organization"})
    assert has_element?(lv, "#legal-hold-confirm")
    render_click(lv, "place", %{})

    assert [%{scope_type: :organization, pauses_audit_retention: true}] = holds(lonely)
    {path, _flash} = assert_redirect(lv)
    assert path =~ "/org/legal-holds/"
  end

  test "a non-string matter name or reason re-renders the form instead of crashing", ctx do
    {:ok, lv, _html} = live(ctx.conn, ~p"/org/legal-holds/new")

    for value <- [%{"x" => "1"}, ["a"]], event <- ["validate", "review"] do
      render_change(lv, event, %{
        "hold" => %{"matter_name" => value, "reason" => value, "scope" => "organization"}
      })

      assert has_element?(lv, "#legal-hold-form")
      refute has_element?(lv, "#legal-hold-confirm")
    end

    assert holds(ctx.org) == []
  end

  test "a member is refused on mount, and a demoted org-admin on every event", ctx do
    member = user_fixture()
    organization_member_fixture(ctx.org, member, :member)

    assert {:error, {:redirect, %{to: "/boards", flash: %{"error" => @refusal}}}} =
             ctx.conn |> log_in_user(member) |> live(~p"/org/legal-holds/new")

    for event <- ["validate", "review", "edit", "place"] do
      {:ok, lv, _html} = live(ctx.conn, ~p"/org/legal-holds/new")
      review(lv, %{scope: "organization"})

      from(m in OrganizationMember, where: m.user_id == ^ctx.org_admin.id)
      |> Repo.update_all(set: [role: :member])

      assert {:error, {:redirect, %{to: "/boards"}}} =
               render_click(lv, event, %{"hold" => %{"scope" => "organization"}})

      from(m in OrganizationMember, where: m.user_id == ^ctx.org_admin.id)
      |> Repo.update_all(set: [role: :org_admin])
    end

    assert holds(ctx.org) == []
  end
end
