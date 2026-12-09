defmodule KanbanWeb.OrgLive.LegalHoldsViewTest do
  use ExUnit.Case, async: true

  alias Kanban.LegalHolds.ReleaseRequest
  alias KanbanWeb.OrgLive.LegalHoldsView

  describe "scope_label/2" do
    test "names the scope type and its name, or says it is gone" do
      assert LegalHoldsView.scope_label(:organization, "Acme") == "Organization: Acme"
      assert LegalHoldsView.scope_label(:workspace, "Legal") == "Workspace: Legal"
      assert LegalHoldsView.scope_label(:board, "Deals") == "Board: Deals"
      assert LegalHoldsView.scope_label(:board, nil) == "Board: no longer in this Organization"
    end
  end

  test "person/1 shows an email or a deleted account" do
    assert LegalHoldsView.person("ada@example.com") == "ada@example.com"
    assert LegalHoldsView.person(nil) == "A deleted account"
  end

  test "request_state/1, its label and its token" do
    at = ~U[2026-12-01 10:00:00Z]

    assert LegalHoldsView.request_state(%ReleaseRequest{}) == :open
    assert LegalHoldsView.request_state(%ReleaseRequest{cancelled_at: at}) == :cancelled
    assert LegalHoldsView.request_state(%ReleaseRequest{applied_at: at}) == :applied

    assert Enum.map([:open, :cancelled, :applied], &LegalHoldsView.request_state_label/1) ==
             ["Pending", "Cancelled", "Applied"]

    assert Enum.map([:open, :cancelled, :applied], &LegalHoldsView.request_state_token/1) ==
             ["doing", "backlog", "done"]
  end

  test "counts/1 joins the board, task and revision counts with plurals" do
    assert LegalHoldsView.counts(%{board_count: 1, task_count: 2, revision_count: 0}) ==
             "1 board · 2 tasks · 0 kept revisions"
  end

  test "estimate_sentence/2 and date/1 format the date and pluralise the count" do
    at = ~U[2026-12-16 15:00:00Z]

    assert LegalHoldsView.estimate_sentence(at, 1) =~ "about 1 archived task that is"
    assert LegalHoldsView.estimate_sentence(at, 3) =~ "about 3 archived tasks that are"
    assert LegalHoldsView.estimate_sentence(at, 3) =~ "2026"
    assert LegalHoldsView.date(at) =~ "2026"
  end
end
