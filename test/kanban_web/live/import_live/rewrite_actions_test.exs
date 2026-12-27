defmodule KanbanWeb.ImportLive.RewriteActionsTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures
  import Phoenix.LiveViewTest

  alias Kanban.FeatureFlags
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Review
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Freeze
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Workers.RewriteFileWorker
  alias Kanban.Imports.Writer
  alias Kanban.Organizations
  alias Kanban.Repo
  alias KanbanWeb.ImportLive.RewriteActions

  @stale "This rewrite changed since you opened the page."

  setup %{conn: conn} do
    organization = organization_fixture()
    org_admin = user_fixture()
    organization_member_fixture(organization, org_admin, :org_admin)
    workspace = org_workspace_fixture(organization, name: "Platform")
    :ok = FeatureFlags.enable_for_user(:jira_import, org_admin)

    run =
      run_fixture(workspace, %{
        status: :imported,
        connection_id: connection_fixture(workspace, org_admin).id,
        created_by_id: org_admin.id,
        scope: %{"projects" => ["STRA"], "epics" => []},
        last_fetched_at: ~U[2026-12-13 02:00:00Z]
      })

    board = board_fixture(org_admin, %{name: "STRA (from Jira)"})
    %{conn: conn, org_admin: org_admin, workspace: workspace, run: run, board: board}
  end

  defp open_page(ctx) do
    conn =
      ctx.conn
      |> log_in_user(ctx.org_admin)
      |> post(~p"/workspace/switch", %{"workspace_id" => ctx.workspace.id})
      |> recycle()

    {:ok, view, _html} = live(conn, ~p"/imports/#{ctx.run.id}")
    view
  end

  defp update_run(run, attrs), do: run |> Ecto.Changeset.change(attrs) |> Repo.update!()

  # What a save of the mapping stores.
  defp change_mapping(ctx), do: update_run(ctx.run, mapping_version: 1)

  defp rewrite(ctx, status, fields \\ %{}),
    do: rewrite_fixture(ctx.run, ctx.board, Map.put(fields, :status, status))

  # A rewrite whose board and bundle were made the real way, with the mapping
  # changed since.
  defp real_rewrite(ctx) do
    run = update_run(ctx.run, status: :importing)

    stage_full_items(run, [
      jira_epic("STRA-50", jira_status(:todo)),
      jira_item("STRA-51", jira_under("STRA-50") ++ [body: "Charge the saved card."])
    ])

    {:ok, %{board: board}} = Writer.write_board(run, "STRA", ctx.org_admin)
    %{frozen: 1} = Freeze.freeze_board(run, board.id)
    update_run(run, status: :imported, mapping_version: 1)
    Repo.get_by!(Rewrite, run_id: run.id)
  end

  defp restage(ctx, items) do
    from(s in StagedItem, where: s.run_id == ^ctx.run.id) |> Repo.delete_all()
    stage_full_items(ctx.run, items)
  end

  defp rebuild(view, rewrite),
    do: view |> element("#rebuild-rewrite-#{rewrite.id}") |> render_click()

  defp discard(view, rewrite),
    do: view |> element("#discard-draft-#{rewrite.id}") |> render_click()

  defp demote(ctx) do
    ctx.org_admin
    |> Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()

    workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)
  end

  describe "the buttons" do
    test "are on open rewrites only: hidden for preparing and final states", ctx do
      change_mapping(ctx)

      rows =
        for status <- [:drafted, :left_in_jira, :pending, :preparing, :signed_off],
            do: rewrite(ctx, status)

      view = open_page(ctx)

      shown = fn prefix ->
        for row <- rows, has_element?(view, "##{prefix}-#{row.id}"), do: row.status
      end

      assert shown.("rebuild-rewrite") == [:drafted, :pending]
      assert shown.("discard-draft") == [:drafted]
    end

    test "Rebuild bundle appears when the mapping changes, without a reload", ctx do
      pending = rewrite(ctx, :pending)
      drafted = rewrite(ctx, :drafted)
      view = open_page(ctx)

      for row <- [pending, drafted], do: refute(has_element?(view, "#rebuild-rewrite-#{row.id}"))
      assert has_element?(view, "#discard-draft-#{drafted.id}", "Discard draft")

      ctx |> change_mapping() |> Fetch.broadcast()

      for row <- [pending, drafted],
          do: assert(has_element?(view, "#rebuild-rewrite-#{row.id}", "Rebuild bundle"))
    end

    test "are not offered in a run whose rewrites cannot be built again", ctx do
      drafted = rewrite(ctx, :drafted)
      update_run(ctx.run, status: :failed, mapping_version: 1)
      view = open_page(ctx)

      assert has_element?(view, "#rebuild-needed-#{drafted.id}")
      refute has_element?(view, "#rebuild-rewrite-#{drafted.id}")
      refute has_element?(view, "#discard-draft-#{drafted.id}")
    end

    test "ask first when a draft or its marks can be lost", ctx do
      change_mapping(ctx)
      pending = rewrite(ctx, :pending)
      drafted = rewrite(ctx, :drafted)
      view = open_page(ctx)

      assert has_element?(view, "#rebuild-rewrite-#{drafted.id}[data-confirm*='ticked again']")
      assert has_element?(view, "#discard-draft-#{drafted.id}[data-confirm*='are deleted']")
      refute has_element?(view, "#rebuild-rewrite-#{pending.id}[data-confirm]")
    end

    test "a draft written before the bundle was rebuilt says so", ctx do
      stale = rewrite(ctx, :drafted, %{stale: true})
      fresh = rewrite(ctx, :drafted)
      sent_back = rewrite(ctx, :pending, %{stale: true})
      view = open_page(ctx)

      assert has_element?(view, "#stale-draft-#{stale.id}", "Drafted before the bundle")
      refute has_element?(view, "#stale-draft-#{fresh.id}")
      refute has_element?(view, "#stale-draft-#{sent_back.id}")
    end
  end

  describe "Rebuild bundle" do
    test "moves the rewrite to preparing, and back when the bundle is frozen", ctx do
      rewrite = real_rewrite(ctx)
      view = open_page(ctx)

      assert rebuild(view, rewrite) =~ "The bundle is being built again."

      assert has_element?(view, "#import-rewrite-#{rewrite.id}[data-status=preparing]")
      refute has_element?(view, "#rebuild-rewrite-#{rewrite.id}")
      assert Repo.reload!(rewrite).status == :preparing

      [job] = all_enqueued(worker: RewriteFileWorker)
      assert :ok = perform_job(RewriteFileWorker, job.args)

      assert has_element?(view, "#import-rewrite-#{rewrite.id}[data-status=pending]")
      refute has_element?(view, "#rebuild-needed-#{rewrite.id}")
      refute has_element?(view, "#rebuild-rewrite-#{rewrite.id}")
    end

    test "closes another person's Leave in Jira dialog as a wait, not an end", ctx do
      rewrite = real_rewrite(ctx)
      other = open_page(ctx)
      other |> element("#leave-rewrite-#{rewrite.id}") |> render_click()

      ctx |> open_page() |> rebuild(rewrite)

      refute has_element?(other, "#leave-rewrite-modal")
      html = render(other)
      assert html =~ "it cannot be left in Jira yet"
      refute html =~ "can no longer be left in Jira"

      # Ready again, it is left in Jira, and nothing says that it could not be.
      [job] = all_enqueued(worker: RewriteFileWorker)
      assert :ok = perform_job(RewriteFileWorker, job.args)
      other |> element("#leave-rewrite-#{rewrite.id}") |> render_click()
      html = other |> form("#leave-rewrite-form", leave: %{reason: "Not ours"}) |> render_submit()

      assert html =~ "Left in Jira."
      refute html =~ "it cannot be left in Jira yet"
      assert Repo.reload!(rewrite).status == :left_in_jira
    end

    test "that the page has not heard of refuses Leave in Jira as a wait", ctx do
      rewrite = real_rewrite(ctx)
      view = open_page(ctx)
      view |> element("#leave-rewrite-#{rewrite.id}") |> render_click()
      rewrite |> Ecto.Changeset.change(status: :preparing) |> Repo.update!()

      html = view |> form("#leave-rewrite-form", leave: %{reason: "Not ours"}) |> render_submit()

      assert html =~ "it cannot be left in Jira yet"
      refute has_element?(view, "#leave-rewrite-modal")
      assert Repo.reload!(rewrite).status == :preparing
    end

    test "says why a bundle cannot be built again, and changes nothing", ctx do
      rewrite = real_rewrite(ctx)
      view = open_page(ctx)
      before = Repo.reload!(rewrite)

      done = jira_under("STRA-50") ++ [status: jira_status(:done)]

      restage(ctx, [
        jira_epic("STRA-50", jira_status(:in_progress)),
        jira_item("STRA-51", done)
      ])

      assert rebuild(view, rewrite) =~ "none of its issues needs a rewrite"

      restage(ctx, [])
      html = rebuild(view, rewrite)
      assert html =~ "Stride no longer has the issues it fetched for it"
      refute html =~ "none of its issues needs a rewrite"

      stage_items(ctx.run, [%{key: "STRA-52", epic_key: "STRA-50"}])
      assert rebuild(view, rewrite) =~ "Stride cannot read one of the issues"

      assert Repo.reload!(rewrite) == before
      assert has_element?(view, "#rebuild-rewrite-#{rewrite.id}")
    end

    test "that could build nothing says so when the job is done", ctx do
      rewrite = real_rewrite(ctx)
      view = open_page(ctx)
      rebuild(view, rewrite)

      # The staging went between the press and the job.
      restage(ctx, [])
      [job] = all_enqueued(worker: RewriteFileWorker)
      capture_log(fn -> perform_job(RewriteFileWorker, job.args) end)

      assert has_element?(view, "#import-rewrite-#{rewrite.id}[data-status=pending]")
      assert has_element?(view, "#flash-error", "The bundle could not be built again")
    end

    test "after a mapping change, Leave in Jira lists the issues it has now", ctx do
      rewrite = real_rewrite(ctx)
      view = open_page(ctx)
      view |> element("#leave-rewrite-#{rewrite.id}") |> render_click()
      assert has_element?(view, "#leave-rewrite-modal", "STRA-51")
      view |> element("#cancel-leave-rewrite") |> render_click()

      done = jira_under("STRA-50") ++ [status: jira_status(:done)]
      restage(ctx, [jira_epic("STRA-50", jira_status(:todo)), jira_item("STRA-51", done)])
      ctx.run |> Repo.reload!() |> update_run(mapping_version: 2) |> Fetch.broadcast()

      view |> element("#leave-rewrite-#{rewrite.id}") |> render_click()
      assert has_element?(view, "#leave-rewrite-modal", "STRA-50")
      refute has_element?(view, "#leave-rewrite-modal", "STRA-51")
    end

    test "by another org-admin leads a demoted one away, with the true reason", ctx do
      rewrite = real_rewrite(ctx)
      view = open_page(ctx)
      demote(ctx)
      :ok = Review.broadcast_updated(rewrite)

      assert_redirect(view, "/imports/#{ctx.run.id}")
    end

    test "a demoted org-admin is refused", ctx do
      rewrite = real_rewrite(ctx)
      view = open_page(ctx)
      demote(ctx)

      rebuild(view, rewrite)

      flash = assert_redirect(view, "/imports")
      assert flash["error"] == "Only an org-admin can rebuild a bundle."
      assert Repo.reload!(rewrite).status == :pending
    end
  end

  describe "Discard draft" do
    test "deletes the draft and shows the rewrite waiting for the agent", ctx do
      drafted = rewrite(ctx, :drafted)
      view = open_page(ctx)

      assert discard(view, drafted) =~ "Draft discarded."

      assert has_element?(view, "#import-rewrite-#{drafted.id}[data-status=pending]")
      refute has_element?(view, "#discard-draft-#{drafted.id}")
      assert %{status: :pending, draft: nil, draft_sha256: nil} = Repo.reload!(drafted)
    end

    test "a draft that changed since the page showed it is kept", ctx do
      drafted = rewrite(ctx, :drafted)
      view = open_page(ctx)

      # The agent sends another draft, and the page has not heard yet.
      drafted |> Ecto.Changeset.change(draft_sha256: "another") |> Repo.update!()

      assert discard(view, drafted) =~ @stale
      assert %{status: :drafted, draft_sha256: "another"} = Repo.reload!(drafted)

      # Shown as it is now, so the same button is about the new draft.
      assert has_element?(view, "#discard-draft-#{drafted.id}[phx-value-version^='another:']")
      assert discard(view, drafted) =~ "Draft discarded."
    end

    test "a press sent before the page updated is not taken for the new draft", ctx do
      drafted = rewrite(ctx, :drafted)
      view = open_page(ctx)

      press = %{"rewrite" => to_string(drafted.id), "version" => "older:older"}
      assert render_click(view, "discard_draft", press) =~ @stale
      assert Repo.reload!(drafted).status == :drafted
    end

    test "a demoted org-admin is refused", ctx do
      drafted = rewrite(ctx, :drafted)
      view = open_page(ctx)
      demote(ctx)

      discard(view, drafted)

      flash = assert_redirect(view, "/imports")
      assert flash["error"] == "Only an org-admin can discard a draft."
      assert Repo.reload!(drafted).status == :drafted
    end

    test "with imports turned off, the page is left", ctx do
      drafted = rewrite(ctx, :drafted)
      view = open_page(ctx)
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      discard(view, drafted)

      assert assert_redirect(view, "/boards")["error"] == "Imports are not available."
      assert Repo.reload!(drafted).status == :drafted
    end
  end

  test "either button of a rewrite whose board was deleted says that it is gone", ctx do
    for press <- [&rebuild/2, &discard/2] do
      board = board_fixture(ctx.org_admin, %{name: "Deleted board"})
      drafted = rewrite(%{ctx | board: board}, :drafted, %{group_key: "epic:#{board.id}"})
      change_mapping(%{ctx | run: Repo.reload!(ctx.run)})
      view = open_page(ctx)
      Repo.delete!(board)

      html = press.(view, drafted)

      assert html =~ "This rewrite no longer exists."
      refute html =~ @stale
      refute has_element?(view, "#import-rewrite-#{drafted.id}")
    end
  end

  describe "a press the page did not offer" do
    test "of a rewrite of another run, or of none, does nothing", ctx do
      other = run_fixture(ctx.workspace, %{status: :imported})
      foreign = rewrite_fixture(other, ctx.board, %{status: :drafted})
      rewrite(ctx, :drafted)
      view = open_page(ctx)

      version = "#{foreign.draft_sha256}:#{foreign.bundle_sha256}"

      for id <- [to_string(foreign.id), "0", "x", nil] do
        html = render_click(view, "discard_draft", %{"rewrite" => id, "version" => version})
        refute html =~ "Draft discarded."
      end

      assert Repo.reload!(foreign).status == :drafted
    end

    test "of Rebuild while the mapping is unchanged, does nothing but say so", ctx do
      pending = rewrite(ctx, :pending)
      view = open_page(ctx)
      press = %{"rewrite" => to_string(pending.id), "version" => ":#{pending.bundle_sha256}"}

      assert render_click(view, "rebuild_rewrite", press) =~ @stale
      assert Repo.reload!(pending).status == :pending
      assert all_enqueued(worker: RewriteFileWorker) == []
    end
  end

  test "press/5 ignores a rewrite that is not on the page" do
    for event <- ["rebuild_rewrite", "discard_draft"] do
      assert RewriteActions.press(event, %{"rewrite" => "1"}, nil, %Run{}, []) == :ignore
    end
  end
end
