defmodule KanbanWeb.OrgLive.SecurityLegalHoldsTest do
  @moduledoc """
  The legal hold notices on `/org/security`: how many archived tasks past the
  period holds keep, and that audit log retention is paused, never naming a
  matter, in every supported locale.

  Not async: the site setting is application env, and the hold fixtures take
  table locks held until the sandbox rolls back.
  """
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.ArchivedTaskRetentionFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Repo

  @locales ~w(de en es fr ja pt zh)

  setup %{conn: conn} do
    put_site_days(30)
    org = organization_fixture()
    org_admin = user_fixture()
    organization_member_fixture(org, org_admin, :org_admin)
    column = org_column(org)
    board_id = Repo.get!(Column, column.id).board_id

    # Joined long ago, so the join grace does not apply.
    from(b in Board, where: b.id == ^board_id)
    |> Repo.update_all(set: [organization_joined_at: days_ago(365)])

    %{
      conn: log_in_user(conn, org_admin),
      org: org,
      org_admin: org_admin,
      column: column,
      board_id: board_id
    }
  end

  defp days_ago(days), do: :second |> DateTime.utc_now() |> DateTime.add(-days, :day)

  defp in_locale(conn, locale), do: Plug.Test.init_test_session(conn, %{"locale" => locale})

  defp matter_hold(ctx, attrs) do
    legal_hold_fixture(ctx.org, ctx.org_admin, Enum.into(attrs, %{matter_name: "Secret Matter"}))
  end

  test "the Archived task retention card says how many archived tasks past the period are kept by legal holds",
       %{conn: conn} = ctx do
    for _ <- 1..2, do: archived_task(ctx.column, days_ago(60))
    # Archived on a held board but not past the period: not counted.
    archived_task(ctx.column, days_ago(5))

    {:ok, lv, _html} = live(conn, ~p"/org/security")
    refute has_element?(lv, "#archived-retention-held")

    matter_hold(ctx, scope_type: :board, scope_id: ctx.board_id)
    {:ok, lv, _html} = live(conn, ~p"/org/security")

    assert has_element?(
             lv,
             "#archived-retention-held",
             "2 archived tasks are past this period and kept by legal holds."
           )

    assert SecurityPolicies.archived_task_retention_view(ctx.org.id).held_count == 2
  end

  test "the held count uses the singular for one task", %{conn: conn} = ctx do
    archived_task(ctx.column, days_ago(60))
    matter_hold(ctx, %{})

    {:ok, lv, _html} = live(conn, ~p"/org/security")

    assert has_element?(
             lv,
             "#archived-retention-held",
             "1 archived task is past this period and kept by legal holds."
           )
  end

  test "the Audit log retention card says retention is paused by a legal hold only while an Organization-wide pause applies",
       %{conn: conn} = ctx do
    matter_hold(ctx, scope_type: :board, scope_id: ctx.board_id)
    {:ok, lv, _html} = live(conn, ~p"/org/security")
    refute has_element?(lv, "#audit-retention-paused")

    hold = matter_hold(ctx, pauses_audit_retention: true)
    {:ok, lv, _html} = live(conn, ~p"/org/security")

    assert has_element?(
             lv,
             "#audit-retention-policy #audit-retention-paused",
             "Audit log retention is paused by a legal hold"
           )

    release_legal_hold_fixture(hold, ctx.org_admin)
    {:ok, lv, _html} = live(conn, ~p"/org/security")
    refute has_element?(lv, "#audit-retention-paused")
  end

  test "neither notice names a matter, and both render in every supported locale",
       %{conn: conn} = ctx do
    archived_task(ctx.column, days_ago(60))
    matter_hold(ctx, pauses_audit_retention: true)

    for locale <- @locales do
      {:ok, lv, _html} = conn |> in_locale(locale) |> live(~p"/org/security")

      held = lv |> element("#archived-retention-held") |> render()
      paused = lv |> element("#audit-retention-paused") |> render()

      refute held =~ "Secret Matter"
      refute paused =~ "Secret Matter"
      assert held =~ "1"

      if locale != "en" do
        refute held =~ "kept by legal holds"
        refute paused =~ "paused by a legal hold"
      end
    end
  end

  test "a member never sees either notice", %{conn: conn} = ctx do
    archived_task(ctx.column, days_ago(60))
    matter_hold(ctx, pauses_audit_retention: true)
    member = user_fixture()
    organization_member_fixture(ctx.org, member, :member)

    assert {:error, {:redirect, %{to: "/boards"}}} =
             conn |> log_in_user(member) |> live(~p"/org/security")
  end
end
