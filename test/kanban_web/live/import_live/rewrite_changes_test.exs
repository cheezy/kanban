defmodule KanbanWeb.ImportLive.RewriteChangesTest do
  @moduledoc """
  The Rewrite page while someone else, the agent or a rebuild moves the
  rewrite: what it says, what it keeps, and what it refuses.
  """
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Review
  alias Kanban.Imports.Review.View
  alias Kanban.Imports.Rewrite.KeptDraft
  alias Kanban.Organizations
  alias Kanban.Repo

  setup do
    organization = organization_fixture()
    [admin, other] = for _ <- 1..2, do: user_fixture()
    workspace = org_workspace_fixture(organization, name: "Platform")

    for user <- [admin, other] do
      organization_member_fixture(organization, user, :org_admin)
      :ok = FeatureFlags.enable_for_user(:jira_import, user)
    end

    run = run_fixture(workspace, %{status: :imported, created_by_id: admin.id})
    board = ai_optimized_board_fixture(admin, %{name: "PAY (from Jira)"})
    rewrite = drafted_rewrite_fixture(run, board)

    %{admin: admin, other: other, workspace: workspace, run: run, rewrite: rewrite}
  end

  defp open_page(ctx, user \\ nil) do
    conn =
      ctx.conn
      |> log_in_user(user || ctx.admin)
      |> post(~p"/workspace/switch", %{"workspace_id" => ctx.workspace.id})
      |> recycle()

    {:ok, view, _html} = live(conn, ~p"/imports/#{ctx.run.id}/rewrites/#{ctx.rewrite.id}")
    view
  end

  defp scope(ctx, user) do
    user
    |> Scope.for_user()
    |> Scope.put_organization_membership(Organizations.get_membership(user))
    |> Scope.put_workspace(ctx.workspace)
  end

  defp stored(ctx), do: Repo.reload!(ctx.rewrite)
  defp review(ctx), do: View.review(stored(ctx).coverage)

  defp seen(ctx) do
    scope = scope(ctx, ctx.other)
    {:ok, page} = Imports.rewrite_page(scope, ctx.run.id, ctx.rewrite.id)
    page
  end

  # What the other org-admin does on their own page, through `Imports`.
  defp by_other(ctx, action, args \\ []) do
    {:ok, _rewrite} = apply(Imports, action, [scope(ctx, ctx.other), seen(ctx).rewrite | args])
  end

  # Stores a move without telling the open pages.
  defp move(ctx, to, changes) do
    {:ok, moved} = ctx |> stored() |> Queries.transition_rewrite(to, changes)
    moved
  end

  defp tell(moved), do: :ok = Review.broadcast_updated(moved)

  defp redraft(ctx) do
    %{draft: draft, coverage: coverage} = stored(ctx)
    draft = put_in(draft, ["tasks", Access.at(0), "title"], "Charge cards again")
    move(ctx, :drafted, draft: draft, draft_sha256: "sha-redraft", coverage: coverage)
  end

  defp rebuilding(ctx), do: move(ctx, :preparing, [])

  # The same issues in other bytes.
  defp rebuilt(ctx, to \\ :drafted) do
    %{bundle_json: json, coverage: coverage} = stored(ctx)

    move(ctx, to,
      bundle_json: json <> "\n",
      mapping_version: 1,
      coverage: coverage,
      stale: to == :drafted
    )
  end

  defp type_note(view, note),
    do: view |> form("#send-back-form", send_back: %{note: note}) |> render_change()

  defp send_note(view, note),
    do: view |> form("#send-back-form", send_back: %{note: note}) |> render_submit()

  # Sent by a browser that still showed `version`.
  defp send_note(view, note, version) do
    render_submit(view, "send_back", %{"send_back" => %{"note" => note, "version" => version}})
  end

  # What a save of the mapping stores.
  defp change_mapping(ctx),
    do: ctx.run |> Ecto.Changeset.change(mapping_version: 1) |> Repo.update!()

  defp version(view) do
    view
    |> element("#send-back-version")
    |> render()
    |> then(&Regex.run(~r/value="([^"]+)"/, &1))
    |> List.last()
  end

  # What a browser sends that has not been given the new page yet.
  defp press_late(view, version) do
    render_click(view, "tick", %{"key" => "PAY-1", "reviewed" => "true", "version" => version})
    render_click(view, "leave_out", %{"index" => "0", "left_out" => "true", "version" => version})
    render_click(view, "open_drop", %{"key" => "PAY-3", "version" => version})
  end

  describe "a press made on an older version" do
    test "of the draft does nothing and says the draft changed", ctx do
      view = open_page(ctx)
      before = version(view)
      ctx |> redraft() |> tell()

      press_late(view, before)

      assert render(view) =~ "This draft changed since you opened it."
      refute has_element?(view, "#drop-modal")
      assert %{"ticks" => [], "left_out" => []} = review(ctx)
    end

    test "of the bundle does nothing", ctx do
      view = open_page(ctx)
      before = version(view)
      rebuilding(ctx)
      ctx |> rebuilt() |> tell()

      press_late(view, before)

      refute has_element?(view, "#drop-modal")
      assert %{"ticks" => [], "left_out" => []} = review(ctx)
    end

    test "or with no version does nothing", ctx do
      view = open_page(ctx)
      press_late(view, nil)
      assert %{"ticks" => [], "left_out" => []} = review(ctx)
    end

    test "each button carries the version shown, so it works on the new one", ctx do
      view = open_page(ctx)
      ctx |> redraft() |> tell()

      view |> element("#tick-PAY-1") |> render_click()
      view |> element("#leave-out-1") |> render_click()
      view |> element("#put-back-1") |> render_click()
      view |> element("#drop-PAY-3") |> render_click()

      assert has_element?(view, "#drop-modal")
      assert %{"ticks" => ["PAY-1"], "left_out" => []} = review(ctx)
    end
  end

  describe "Send back" do
    test "sent on an older version sends nothing and keeps the note", ctx do
      view = open_page(ctx)
      before = version(view)
      ctx |> redraft() |> tell()

      render_submit(view, "send_back", %{
        "send_back" => %{"note" => "Split task 1", "version" => before}
      })

      assert stored(ctx).status == :drafted
      assert render(view) =~ "This draft changed since you opened it."
      assert has_element?(view, "#send-back-note", "Split task 1")
    end

    test "of a note begun before a new draft asks to read it first, then sends it", ctx do
      view = open_page(ctx)
      type_note(view, "Split task 1")
      ctx |> redraft() |> tell()

      # Still there, and still being written.
      assert has_element?(view, "#send-back-note", "Split task 1")
      type_note(view, "Split task 1 please")
      send_note(view, "Split task 1 please")

      assert has_element?(view, "#send-back-error", "The draft changed after you wrote this note")
      assert has_element?(view, "#send-back-note", "Split task 1 please")
      assert stored(ctx).status == :drafted

      send_note(view, "Split task 1 please")
      assert %{status: :pending, send_back_note: "Split task 1 please"} = stored(ctx)
      refute has_element?(view, "#rewrite-unsent-note")
    end

    test "of a note emptied and begun again on the new draft sends at once", ctx do
      view = open_page(ctx)
      type_note(view, "Split task 1")
      ctx |> redraft() |> tell()
      type_note(view, " ")
      type_note(view, "Good, but cover PAY-3")
      send_note(view, "Good, but cover PAY-3")

      assert %{status: :pending, send_back_note: "Good, but cover PAY-3"} = stored(ctx)
    end
  end

  describe "a typed note that can no longer be sent" do
    test "is shown when another org-admin discards the draft, and says so", ctx do
      view = open_page(ctx)
      type_note(view, "Split <b>task</b> 1")

      by_other(ctx, :discard_draft)

      assert has_element?(view, "#flash-error", "This draft was sent back or discarded.")
      refute has_element?(view, "#send-back-form")
      assert has_element?(view, "#rewrite-unsent-note", "Split <b>task</b> 1")
    end

    test "is shown when another org-admin sends the draft back first", ctx do
      view = open_page(ctx)
      type_note(view, "Split task 1")
      ctx |> open_page(ctx.other) |> send_note("Cover PAY-3")

      assert has_element?(view, "#flash-error", "This draft was sent back or discarded.")
      assert has_element?(view, "#rewrite-sent-back", "Cover PAY-3")
      assert has_element?(view, "#rewrite-unsent-note", "Split task 1")
    end

    test "is shown during a rebuild and is back in the form after it", ctx do
      view = open_page(ctx)
      type_note(view, "Split task 1")
      ctx |> rebuilding() |> tell()

      assert has_element?(view, "#rewrite-unsent-note", "Split task 1")

      ctx |> rebuilt() |> tell()
      refute has_element?(view, "#rewrite-unsent-note")
      assert has_element?(view, "#send-back-note", "Split task 1")
    end

    test "is shown when it was sent just after the move", ctx do
      view = open_page(ctx)
      move(ctx, :pending, discard_draft: true)
      send_note(view, "Split task 1")

      assert has_element?(view, "#rewrite-unsent-note", "Split task 1")
      assert stored(ctx).send_back_note == nil
    end

    test "is not there when nothing was typed", ctx do
      view = open_page(ctx)
      type_note(view, "Split")
      type_note(view, "  ")
      send_note(view, "  ")
      ctx |> rebuilding() |> tell()

      refute has_element?(view, "#rewrite-unsent-note")
    end
  end

  describe "a rebuild by another org-admin" do
    test "says the bundle is being built, then that it is ready", ctx do
      view = open_page(ctx)
      ctx |> rebuilding() |> tell()

      building = "The bundle is being built. Nothing can be changed here until it is ready."
      assert has_element?(view, "#flash-error", building)
      assert has_element?(view, "#rewrite-read-only", building)
      refute has_element?(view, "#rewrite-read-only", "until the agent sends a new draft")
      # The issues stay readable, without their buttons.
      assert has_element?(view, "#rewrite-issue-PAY-1")
      refute has_element?(view, "#tick-PAY-1")

      ctx |> rebuilt() |> tell()
      assert has_element?(view, "#flash-info", "The bundle is ready.")
      refute has_element?(view, "#flash-error")
      refute has_element?(view, "#rewrite-read-only")
      assert has_element?(view, "#tick-PAY-1")
    end

    test "says so in the open Leave in Jira dialog's place", ctx do
      view = open_page(ctx)
      view |> element("#leave-rewrite") |> render_click()
      ctx |> rebuilding() |> tell()

      assert has_element?(view, "#flash-error", "The bundle is being built.")
      refute render(view) =~ "This rewrite can no longer be left in Jira."
    end

    test "of a rewrite with no draft says when its bundle is ready", ctx do
      move(ctx, :pending, discard_draft: true)
      view = open_page(ctx)
      ctx |> rebuilding() |> tell()
      assert has_element?(view, "#rewrite-read-only", "The bundle is being built.")
      ctx |> rebuilt(:pending) |> tell()

      assert has_element?(view, "#flash-info", "The bundle is ready.")
      assert has_element?(view, "#rewrite-read-only", "until the agent sends a new draft")
    end

    test "finished while the page heard nothing says the bundle was built again", ctx do
      view = open_page(ctx)
      rebuilding(ctx)
      ctx |> rebuilt() |> tell()

      assert has_element?(view, "#flash-error", "The bundle was built again.")
    end
  end

  describe "a rebuild that built nothing" do
    # As the job leaves the rewrite: the bundle and the mapping it had.
    test "says that the bundle is the one from before, and not that it is ready", ctx do
      change_mapping(ctx)
      view = open_page(ctx)
      %{coverage: coverage, bundle_json: json} = before = stored(ctx)
      ctx |> rebuilding() |> tell()
      assert has_element?(view, "#rewrite-read-only", "The bundle is being built.")

      kept = [bundle_json: json, mapping_version: 0, coverage: coverage, stale: false]
      ctx |> move(:drafted, kept) |> tell()

      assert stored(ctx).bundle_sha256 == before.bundle_sha256
      assert has_element?(view, "#flash-error", "The bundle could not be built again")
      refute has_element?(view, "#flash-info", "The bundle is ready.")
    end
  end

  describe "a draft written before the bundle was rebuilt" do
    test "says so, and names what it was written from that is gone", ctx do
      view = open_page(ctx)
      refute has_element?(view, "#import-rewrite-stale")
      refute has_element?(view, ".missing-note")

      covers = [%{"key" => "PAY-1", "ids" => []}, %{"key" => "PAY-10", "ids" => []}]
      path = ["coverage_map", "tasks", Access.at(0), "covers"]
      stored = stored(ctx)

      stored
      |> Ecto.Changeset.change(stale: true, coverage: put_in(stored.coverage, path, covers))
      |> Repo.update!()

      view = open_page(ctx)
      assert has_element?(view, "#import-rewrite-stale", "Drafted before the bundle was rebuilt")

      gone = "Written from issues that are not in the bundle: PAY-10"
      assert has_element?(view, "#rewrite-task-0 .missing-note", gone)
      assert has_element?(view, "#rewrite-goal .missing-note", gone)
      refute has_element?(view, "#rewrite-task-1 .missing-note")
    end

    test "says nothing while its bundle is being built once more", ctx do
      ctx |> stored() |> Ecto.Changeset.change(stale: true) |> Repo.update!()
      view = open_page(ctx)
      assert has_element?(view, "#import-rewrite-stale")

      ctx |> rebuilding() |> tell()
      assert has_element?(view, "#rewrite-read-only", "The bundle is being built.")
      assert stored(ctx).stale
      refute has_element?(view, "#import-rewrite-stale")
    end
  end

  describe "what the page said before" do
    test "goes when the draft is sent back", ctx do
      view = open_page(ctx)
      send_note(view, "Late", "older:older")
      assert has_element?(view, "#flash-error", "This draft changed since you opened it.")

      send_note(view, "Cover PAY-3")
      assert has_element?(view, "#flash-info", "Sent back.")
      refute has_element?(view, "#flash-error")
    end

    test "goes when the agent sends the next draft", ctx do
      view = open_page(ctx)
      send_note(view, "Cover PAY-3")
      assert has_element?(view, "#flash-info", "Sent back.")

      ctx |> redraft() |> tell()
      assert has_element?(view, "#send-back-form")
      refute has_element?(view, "#flash-info")
    end
  end

  describe "a run that moved on" do
    test "undone in another tab, leaves the page, which says the rewrite is gone", ctx do
      view = open_page(ctx)
      run = ctx.run |> Ecto.Changeset.change(status: :undone) |> Repo.update!()
      ctx |> stored() |> Repo.delete!()
      :ok = Fetch.broadcast(run)

      assert_redirect(view, "/imports/#{ctx.run.id}/rewrites/#{ctx.rewrite.id}")
    end
  end

  test "a drop made by another org-admin does not say it was made by you", ctx do
    view = open_page(ctx)
    by_other(ctx, :mark_dropped, ["PAY-3", nil, "Old"])

    assert has_element?(view, "#rewrite-dropped li[data-by=person]", "by an org-admin: Old")
    assert has_element?(view, "#rewrite-issue-PAY-3", "An org-admin marked it dropped: Old")
  end

  describe "an error at Sign off" do
    # Ready to sign off but for a priority the board refuses.
    defp refused_sign_off(ctx) do
      draft = put_in(stored(ctx).draft, ["tasks", Access.at(1), "priority"], "whenever")
      set(ctx, draft: draft)
      ready(ctx)

      view = open_page(ctx)
      view |> form("#sign-off-form") |> render_submit()
      assert has_element?(view, "#sign-off-error", "Task 2 cannot be written:")
      view
    end

    defp set(ctx, changes),
      do: ctx |> stored() |> Ecto.Changeset.change(changes) |> Repo.update!()

    # Ticks every issue and drops what is uncovered.
    defp ready(ctx) do
      for key <- ["PAY-1", "PAY-2", "PAY-3"], do: by_other(ctx, :tick, [key, true])

      for target <- drop_targets(seen(ctx).coverage.uncovered),
          do: by_other(ctx, :mark_dropped, target ++ ["Not needed"])
    end

    defp drop_targets(%{"keys" => keys, "ids" => ids}) do
      Enum.map(keys, &[&1, nil]) ++
        for(%{"key" => key, "id" => id} <- ids, key not in keys, do: [key, id])
    end

    test "goes when a new draft arrives", ctx do
      view = refused_sign_off(ctx)
      ctx |> redraft() |> tell()
      refute has_element?(view, "#sign-off-error")
    end

    test "goes when a task is left out, and stays through another person's tick", ctx do
      view = refused_sign_off(ctx)

      by_other(ctx, :tick, ["PAY-1", false])
      assert has_element?(view, "#sign-off-error")

      view |> element("#leave-out-1") |> render_click()
      refute has_element?(view, "#sign-off-error")
    end

    test "names a task whose issues all left the rebuilt bundle", ctx do
      gone = [%{"key" => "PAY-9", "ids" => ["PAY-9/description"]}]
      path = ["coverage_map", "tasks", Access.at(1), "covers"]
      set(ctx, coverage: put_in(stored(ctx).coverage, path, gone))

      # Built again as the job does, with a coverage report worked out again.
      preparing = rebuilding(ctx)
      bytes = preparing.bundle_json <> "\n"
      kept = KeptDraft.changes(preparing, bytes)

      assert %{stale: true} =
               move(ctx, :drafted, [bundle_json: bytes, mapping_version: 1] ++ kept)

      ready(ctx)

      view = open_page(ctx)
      view |> form("#sign-off-form") |> render_submit()

      assert has_element?(
               view,
               "#sign-off-error",
               "Task 2 cites only Jira issues that are no longer part of this rewrite."
             )

      assert stored(ctx).status == :drafted
    end
  end

  test "Sign off pressed on an older bundle is refused, and works on the new one", ctx do
    ready(ctx)
    view = open_page(ctx)
    before = version(view)
    rebuilding(ctx)
    ctx |> rebuilt() |> tell()

    render_submit(view, "sign_off", %{"sign_off" => %{"version" => before}})
    assert has_element?(view, "#flash-error", "This draft changed since you opened it.")
    assert stored(ctx).status == :drafted

    view |> form("#sign-off-form") |> render_submit()
    assert stored(ctx).status == :signed_off
  end

  test "one part of an issue dropped by another org-admin does not say it was by you", ctx do
    view = open_page(ctx)
    [%{"key" => key, "id" => id} | _] = seen(ctx).coverage.uncovered["ids"]
    by_other(ctx, :mark_dropped, [key, id, "Old"])

    assert has_element?(view, "#rewrite-issue-#{key}", "An org-admin marked #{id} dropped: Old")
  end
end
