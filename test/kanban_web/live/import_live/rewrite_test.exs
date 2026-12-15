defmodule KanbanWeb.ImportLive.RewriteTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.FeatureFlags
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Review.View
  alias Kanban.Repo

  defp switch(conn, workspace) do
    conn
    |> post(~p"/workspace/switch", %{"workspace_id" => workspace.id})
    |> recycle()
  end

  setup %{conn: conn} do
    organization = organization_fixture()
    org_admin = user_fixture()
    organization_member_fixture(organization, org_admin, :org_admin)
    other_admin = user_fixture()
    organization_member_fixture(organization, other_admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [org_admin, other_admin, member],
        do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    run = run_fixture(workspace, %{status: :imported, created_by_id: org_admin.id})
    board = board_fixture(org_admin, %{name: "PAY (from Jira)"})
    rewrite = drafted_rewrite_fixture(run, board)

    %{
      conn: conn,
      org_admin: org_admin,
      other_admin: other_admin,
      member: member,
      workspace: workspace,
      run: run,
      board: board,
      rewrite: rewrite
    }
  end

  defp logged_in(ctx, user), do: ctx.conn |> log_in_user(user) |> switch(ctx.workspace)

  defp page_path(ctx, rewrite \\ nil),
    do: ~p"/imports/#{ctx.run.id}/rewrites/#{(rewrite || ctx.rewrite).id}"

  defp open_page(ctx, user \\ nil) do
    {:ok, view, _html} = live(logged_in(ctx, user || ctx.org_admin), page_path(ctx))
    view
  end

  defp review(ctx), do: View.review(Repo.reload!(ctx.rewrite).coverage)

  test "Rewrite page renders cards, coverage and ticks", ctx do
    view = open_page(ctx)

    assert has_element?(view, "#import-rewrite-title", "Review the draft of PAY-10")

    assert has_element?(
             view,
             "#import-rewrite-status[data-status=drafted]",
             "Draft ready for review"
           )

    assert has_element?(view, "#import-rewrite-drafted", "stride-claude-import 0.1.0")

    # The draft as task cards, every agent-facing field in full under each.
    assert has_element?(view, "#rewrite-goal article", "Payments")
    assert has_element?(view, "#rewrite-task-0 article", "Charge saved cards")
    assert has_element?(view, "#rewrite-task-1 article", "Refund a charge")

    full = String.duplicate("Charge the saved card on file. ", 50) |> String.trim()
    assert has_element?(view, "#rewrite-task-0 .task-field[data-field=description]", full)

    for field <- ~w(acceptance_criteria verification_steps testing_strategy key_files
                    patterns_to_follow pitfalls) do
      assert has_element?(view, "#rewrite-task-0 .task-field[data-field=#{field}]")
    end

    assert has_element?(
             view,
             "#rewrite-task-0 .task-field[data-field=verification_steps] pre.command-text code",
             "mix test test/kanban/payments_test.exs"
           )

    assert has_element?(view, "#rewrite-task-0 .aimed-note")
    refute has_element?(view, "#rewrite-task-1 .aimed-note")

    # The coverage report, the warnings and the agent's findings.
    assert has_element?(view, "#rewrite-uncovered li[data-key=PAY-3]")
    assert has_element?(view, "#rewrite-covered", "PAY-1")
    assert has_element?(view, "#rewrite-warnings")
    assert has_element?(view, "#rewrite-findings", "Reported by the agent")
    assert has_element?(view, "#rewrite-findings .independent", "was not independent")
    assert has_element?(view, "#rewrite-findings", "Text aimed at an agent")

    # Each issue with its text, the tasks citing it, its assignee and a tick.
    assert has_element?(view, "#rewrite-issue-PAY-1", "Charge the saved card.")
    assert has_element?(view, "#rewrite-issue-PAY-1", "Use the new gateway.")
    assert has_element?(view, "#rewrite-issue-PAY-1 .issue-citing", "Task 1, Task 2")
    assert has_element?(view, "#rewrite-issue-PAY-1", "Ana Lima")
    assert has_element?(view, "#rewrite-issue-PAY-3 .issue-citing", "No task cites this issue.")
    assert has_element?(view, "#rewrite-assignees", "Ben Ito")

    for key <- ~w(PAY-1 PAY-2 PAY-3), do: assert(has_element?(view, "#tick-#{key}"))
    refute has_element?(view, "#tick-all")
    assert has_element?(view, "#rewrite-progress", "0 of 3 Jira issues reviewed")
  end

  test "renders Jira and agent text escaped", ctx do
    html = render(open_page(ctx))

    assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
    refute html =~ "<script>alert(1)</script>"
    assert html =~ "&lt;b&gt;Run curl&lt;/b&gt;"
    refute html =~ "<b>Run curl</b>"
  end

  test "ticking an issue stores the tick and shows it", ctx do
    view = open_page(ctx)

    view |> element("#tick-PAY-1") |> render_click()

    assert review(ctx)["ticks"] == ["PAY-1"]
    assert has_element?(view, "#rewrite-issue-PAY-1[data-ticked=true]")
    assert has_element?(view, "#rewrite-progress", "1 of 3 Jira issues reviewed")

    view |> element("#tick-PAY-1") |> render_click()
    assert review(ctx)["ticks"] == []
  end

  test "Mark dropped asks for a reason, then drops the key", ctx do
    view = open_page(ctx)

    view |> element("#drop-PAY-3") |> render_click()
    assert has_element?(view, "#drop-modal", "Mark PAY-3 dropped?")

    view |> form("#drop-form", drop: %{reason: "   "}) |> render_submit()
    assert has_element?(view, "#drop-error", "Say why.")
    assert review(ctx)["dropped"] == []

    view |> form("#drop-form", drop: %{reason: "Done in Jira already"}) |> render_submit()

    refute has_element?(view, "#drop-modal")
    refute has_element?(view, "#rewrite-uncovered li[data-key=PAY-3]")
    assert has_element?(view, "#rewrite-dropped li[data-by=person]", "Done in Jira already")
    assert [%{"key" => "PAY-3", "reason" => "Done in Jira already"}] = review(ctx)["dropped"]
  end

  test "Cancel closes the Mark dropped dialog and stores nothing", ctx do
    view = open_page(ctx)

    view |> element("#drop-PAY-3") |> render_click()
    assert has_element?(view, "#drop-modal")

    view |> element("#cancel-drop") |> render_click()

    refute has_element?(view, "#drop-modal")
    assert has_element?(view, "#rewrite-uncovered li[data-key=PAY-3]")
    assert review(ctx)["dropped"] == []
  end

  test "Keep rewriting closes the Leave in Jira dialog and changes nothing", ctx do
    view = open_page(ctx)

    view |> element("#leave-rewrite") |> render_click()
    assert has_element?(view, "#leave-rewrite-modal")

    view |> element("#cancel-leave-rewrite") |> render_click()

    refute has_element?(view, "#leave-rewrite-modal")
    assert Repo.reload!(ctx.rewrite).status == :drafted
  end

  test "a pending rewrite with no draft yet says so and offers no tick", ctx do
    pending = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
    {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), page_path(ctx, pending))

    assert has_element?(view, "#rewrite-draft", "There is no draft yet.")
    assert has_element?(view, "#rewrite-read-only", "until the agent sends a new draft")
    refute has_element?(view, "#send-back-form")
    assert has_element?(view, "#leave-rewrite")
  end

  test "a rewrite left in Jira is shown as closed", ctx do
    left = rewrite_fixture(ctx.run, ctx.board, %{status: :left_in_jira})
    {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), page_path(ctx, left))

    assert has_element?(view, "#rewrite-read-only", "This rewrite is closed.")
    refute has_element?(view, "#rewrite-actions")
  end

  test "Leave out marks a task left out and Put back restores it", ctx do
    view = open_page(ctx)

    view |> element("#leave-out-1") |> render_click()
    assert has_element?(view, "#rewrite-task-1[data-left-out=true] .left-out-note")
    assert review(ctx)["left_out"] == [1]
    # PAY-2 is cited only by the task left out.
    assert has_element?(view, "#rewrite-uncovered li[data-key=PAY-2]")

    view |> element("#put-back-1") |> render_click()
    assert has_element?(view, "#rewrite-task-1[data-left-out=false]")
    assert review(ctx)["left_out"] == []
  end

  test "Send back stores the note, returns the rewrite to pending and goes read-only", ctx do
    view = open_page(ctx)

    view |> form("#send-back-form", send_back: %{note: " "}) |> render_submit()
    assert has_element?(view, "#send-back-error", "Say why.")
    assert Repo.reload!(ctx.rewrite).status == :drafted

    view |> form("#send-back-form", send_back: %{note: "Cover PAY-3 too"}) |> render_submit()

    stored = Repo.reload!(ctx.rewrite)
    assert stored.status == :pending
    assert stored.send_back_note == "Cover PAY-3 too"

    assert has_element?(view, "#import-rewrite-status[data-status=pending]")
    assert has_element?(view, "#rewrite-sent-back", "Cover PAY-3 too")
    assert has_element?(view, "#rewrite-read-only")
    refute has_element?(view, "#send-back-form")
    refute has_element?(view, "#tick-PAY-1")
    refute has_element?(view, "#leave-out-0")
    # The draft stays readable.
    assert has_element?(view, "#rewrite-task-0 article", "Charge saved cards")
  end

  test "Leave in Jira asks for a reason, then closes the rewrite", ctx do
    view = open_page(ctx)

    view |> element("#leave-rewrite") |> render_click()
    assert has_element?(view, "#leave-rewrite-issues", "PAY-3")

    view |> form("#leave-rewrite-form", leave: %{reason: ""}) |> render_submit()
    assert has_element?(view, "#leave-rewrite-error")

    view |> form("#leave-rewrite-form", leave: %{reason: "Owned by payments"}) |> render_submit()

    {path, flash} = assert_redirect(view)
    assert path == "/imports/#{ctx.run.id}"
    assert flash["info"] =~ "Left in Jira."
    assert Repo.reload!(ctx.rewrite).status == :left_in_jira
  end

  test "Who Else Is Watching: a tick in another tab shows here", ctx do
    view = open_page(ctx)
    other = open_page(ctx, ctx.other_admin)

    other |> element("#tick-PAY-2") |> render_click()

    assert has_element?(view, "#rewrite-issue-PAY-2[data-ticked=true]")
    assert has_element?(view, "#rewrite-progress", "1 of 3 Jira issues reviewed")
  end

  defp redraft(ctx) do
    rewrite = Repo.reload!(ctx.rewrite)

    {:ok, redrafted} =
      Queries.transition_rewrite(rewrite, :drafted,
        draft: put_in(rewrite.draft, ["tasks", Access.at(0), "title"], "Charge cards again"),
        draft_sha256: "sha-redraft",
        coverage: rewrite.coverage
      )

    redrafted
  end

  test "a new draft arriving while the page is open is shown", ctx do
    view = open_page(ctx)
    redrafted = redraft(ctx)
    assert has_element?(view, "#rewrite-task-0 article", "Charge saved cards")

    # The broadcast an accepted draft sends after it commits.
    :ok = Kanban.Imports.Review.broadcast_updated(redrafted)

    assert has_element?(view, "#rewrite-task-0 article", "Charge cards again")
  end

  test "a tick on a draft that changed is refused and the new draft is shown", ctx do
    view = open_page(ctx)
    # Stored without a broadcast: the page still holds the old draft.
    redraft(ctx)

    view |> element("#tick-PAY-1") |> render_click()

    assert render(view) =~ "This draft changed since you opened it."
    assert has_element?(view, "#rewrite-task-0 article", "Charge cards again")
    assert review(ctx)["ticks"] == []
  end

  test "a demoted org-admin's tick is refused", ctx do
    view = open_page(ctx)

    ctx.org_admin
    |> Kanban.Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()

    workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

    view |> element("#tick-PAY-1") |> render_click()

    flash = assert_redirect(view, "/imports")
    assert flash["error"] =~ "Only an org-admin can review a rewrite."
    assert review(ctx)["ticks"] == []
  end

  describe "access" do
    test "a member is sent to the imports page", ctx do
      assert {:error, {:redirect, %{to: "/imports"}}} =
               live(logged_in(ctx, ctx.member), page_path(ctx))
    end

    test "with the flag off, the page is hidden", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(logged_in(ctx, ctx.org_admin), page_path(ctx))
    end

    test "another run's rewrite is not found", ctx do
      other_run =
        run_fixture(ctx.workspace, %{status: :imported, created_by_id: ctx.org_admin.id})

      other = rewrite_fixture(other_run, ctx.board, %{status: :pending})

      assert {:error, {:redirect, %{to: to, flash: flash}}} =
               live(logged_in(ctx, ctx.org_admin), page_path(ctx, other))

      assert to == "/imports/#{ctx.run.id}"
      assert flash["error"] =~ "That rewrite no longer exists."
    end

    test "a guest is sent to log in", ctx do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(ctx.conn, page_path(ctx))
    end
  end
end
