defmodule KanbanWeb.OrgLive.LegalHoldsTest do
  @moduledoc """
  The org-admin Legal holds list at `/org/legal-holds` (W2882, design §13):
  active holds first with any pending release, then released ones, the empty
  state, Place a hold at the limit, and the refusals.

  Not async: hold rows can never be deleted, and the released-hold fixture
  takes a table lock held until the sandbox rolls back.
  """
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.AuditLog.AuditEvent
  alias Kanban.LegalHolds
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo

  @refusal "You must be an org-admin of an Organization to access this page."

  setup %{conn: conn} do
    org = organization_fixture(%{name: "Acme Org"})
    org_admin = user_fixture()
    organization_member_fixture(org, org_admin, :org_admin)

    %{conn: log_in_user(conn, org_admin), org: org, org_admin: org_admin}
  end

  test "lists active holds first with any pending release, then released ones, and shows an empty state with no holds",
       ctx do
    {:ok, lv, html} = live(ctx.conn, ~p"/org/legal-holds")
    assert html =~ "Legal holds"
    assert has_element?(lv, "#legal-holds-empty")
    assert has_element?(lv, "a#place-legal-hold")

    board = ctx.org |> org_workspace_fixture() |> place_board_in_workspace()
    released = released_legal_hold_fixture(ctx.org, ctx.org_admin, %{matter_name: "Old matter"})
    active = legal_hold_fixture(ctx.org, ctx.org_admin, %{matter_name: "Open matter"})

    pending =
      legal_hold_fixture(ctx.org, ctx.org_admin, %{
        matter_name: "Closing matter",
        scope_type: :board,
        scope_id: board.id
      })

    {:ok, request} =
      ctx.org_admin
      |> user_scope_fixture()
      |> LegalHolds.request_release(pending.id, %{note: "Done"})

    {:ok, lv, _html} = live(ctx.conn, ~p"/org/legal-holds")

    refute has_element?(lv, "#legal-holds-empty")
    assert has_element?(lv, "#legal-holds-active-rows #legal-hold-#{active.id}", "Open matter")

    assert has_element?(
             lv,
             "#legal-holds-active-rows #legal-hold-#{pending.id}",
             "Closing matter"
           )

    assert has_element?(lv, "#legal-holds-released-rows #legal-hold-#{released.id}", "Old matter")
    assert has_element?(lv, "#legal-hold-pending-#{pending.id}", "Release pending")

    assert has_element?(
             lv,
             "#legal-hold-pending-#{pending.id}",
             KanbanWeb.LocalTime.format(request.effective_at, :date)
           )

    refute has_element?(lv, "#legal-hold-pending-#{active.id}")

    assert has_element?(
             lv,
             "#legal-hold-#{active.id} [data-hold-scope]",
             "Organization: Acme Org"
           )

    assert has_element?(lv, "#legal-hold-#{pending.id} [data-hold-scope]", "Board: #{board.name}")
    assert has_element?(lv, "#legal-hold-#{active.id} [data-hold-placed]", ctx.org_admin.email)
    assert has_element?(lv, "#legal-hold-#{pending.id} [data-hold-counts]", "1 board")
    assert has_element?(lv, "#legal-hold-link-#{active.id}[href='/org/legal-holds/#{active.id}']")

    html = render(lv)
    assert :binary.match(html, "Open matter") < :binary.match(html, "Old matter")
    refute html =~ "Preserve every record"
  end

  test "Place a hold is disabled at the limit of active holds", ctx do
    for _n <- 1..LegalHolds.max_active_holds(), do: legal_hold_fixture(ctx.org, ctx.org_admin)

    {:ok, lv, _html} = live(ctx.conn, ~p"/org/legal-holds")

    assert has_element?(lv, "button#place-legal-hold[disabled]")
    assert has_element?(lv, "#legal-holds-limit-reason", "the most it can have")
  end

  test "a member, a demoted org-admin and another Organization's org-admin are refused on mount and on every event",
       ctx do
    hold = legal_hold_fixture(ctx.org, ctx.org_admin, %{matter_name: "Secret matter"})

    member = user_fixture()
    organization_member_fixture(ctx.org, member, :member)

    assert {:error, {:redirect, %{to: "/boards", flash: %{"error" => @refusal}}}} =
             ctx.conn |> log_in_user(member) |> live(~p"/org/legal-holds")

    # Another Organization's org-admin sees only their own Organization's holds.
    other_admin = user_fixture()
    organization_member_fixture(organization_fixture(), other_admin, :org_admin)

    {:ok, other_lv, other_html} =
      ctx.conn |> log_in_user(other_admin) |> live(~p"/org/legal-holds")

    refute other_html =~ "Secret matter"
    assert has_element?(other_lv, "#legal-holds-empty")

    assert {:error, {:live_redirect, %{to: "/org/legal-holds"}}} =
             ctx.conn |> log_in_user(other_admin) |> live(~p"/org/legal-holds/#{hold.id}")

    {:ok, lv, _html} = live(ctx.conn, ~p"/org/legal-holds")

    from(m in OrganizationMember, where: m.user_id == ^ctx.org_admin.id)
    |> Repo.update_all(set: [role: :member])

    assert {:error, {:redirect, %{to: "/boards"}}} = render_click(lv, "anything", %{})

    assert from(e in AuditEvent,
             where: e.action == "permission_denied" and e.actor_user_id == ^ctx.org_admin.id
           )
           |> Repo.aggregate(:count) == 1
  end
end
