defmodule KanbanWeb.ImportLive.ShowTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Phoenix.LiveViewTest
  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures

  import Kanban.RunArchiveFixtures,
    only: [archive_of: 1, run_archive_fixture: 1, run_archive_fixture: 2]

  import Kanban.WorkspacesFixtures
  import KanbanWeb.PageReads

  alias Kanban.Accounts.Scope
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Retention
  alias Kanban.Imports.Review
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Undo.Changes
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.Organizations.Organization
  alias Kanban.Repo
  alias KanbanWeb.ImportLive.UndoDialog

  defp switch(conn, workspace) do
    conn
    |> post(~p"/workspace/switch", %{"workspace_id" => workspace.id})
    |> recycle()
  end

  setup %{conn: conn} do
    organization = organization_fixture()
    org_admin = user_fixture()
    organization_member_fixture(organization, org_admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [org_admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    connection = connection_fixture(workspace, org_admin)

    run =
      run_fixture(workspace, %{
        status: :fetching,
        connection_id: connection.id,
        created_by_id: org_admin.id,
        scope: %{"projects" => ["STRA"], "epics" => []},
        last_fetched_at: ~U[2026-12-13 02:00:00Z]
      })

    %{conn: conn, org_admin: org_admin, member: member, workspace: workspace, run: run}
  end

  defp logged_in(ctx, user), do: ctx.conn |> log_in_user(user) |> switch(ctx.workspace)

  defp open_page(ctx, run \\ nil) do
    {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), ~p"/imports/#{(run || ctx.run).id}")
    view
  end

  defp stage_rows(run, count) do
    now = DateTime.utc_now(:second)

    rows =
      for n <- 1..count do
        %{
          run_id: run.id,
          external_id: "#{10_000 + n}",
          data: %{},
          byte_size: 2,
          inserted_at: now,
          updated_at: now
        }
      end

    Repo.insert_all(StagedItem, rows)
  end

  defp staged_count(run) do
    query = from(s in StagedItem, where: s.run_id == ^run.id)
    Repo.aggregate(query, :count)
  end

  defp update_run(run, attrs), do: run |> Ecto.Changeset.change(attrs) |> Repo.update!()

  describe "the fetch" do
    test "a fetch that finishes while the page loads is not missed", ctx do
      after_page_reads("import_runs", fn ->
        ctx.run |> update_run(status: :fetched) |> Fetch.broadcast()
      end)

      view = open_page(ctx)
      assert_received {:page_read, "import_runs"}
      refute has_element?(view, "#import-run-state", "Fetching from Jira")
    end

    test "Run page shows progress from the PubSub broadcast and Cancel purges", ctx do
      stage_rows(ctx.run, 4)
      view = open_page(ctx)

      assert has_element?(view, "#import-run-state", "Fetching from Jira")
      assert has_element?(view, "#import-run-started")
      assert has_element?(view, "#import-run-count", "0 issues fetched")

      progress = %{"phase" => "issues", "done" => 4, "total" => 12, "pages" => 1}
      ctx.run |> update_run(progress: progress) |> Fetch.broadcast()

      assert has_element?(view, "#import-run-count", "4 of about 12 issues fetched")
      assert has_element?(view, "#import-run-progress [role=progressbar][aria-valuenow='33']")

      view |> element("#cancel-import") |> render_click()

      assert has_element?(view, "#import-run-state", "Cancelled")
      assert render(view) =~ "Import cancelled. The data it fetched was deleted."
      refute has_element?(view, "#cancel-import")
      assert Repo.get!(Run, ctx.run.id).status == :cancelled
      assert staged_count(ctx.run) == 0
    end

    test "a run waiting for another fetch says Queued until its own goes on", ctx do
      view = open_page(ctx)
      refute has_element?(view, "#import-run-queued")

      progress = %{"phase" => "queued", "done" => 4, "total" => 12, "pages" => 1}
      ctx.run |> update_run(progress: progress) |> Fetch.broadcast()

      assert has_element?(view, "#import-run-state[data-status=fetching]", "Queued")
      assert has_element?(view, "#import-run-queued", "Only one import at a time fetches")
      # The time Fetch was pressed is not when this fetch ran.
      refute has_element?(view, "#import-run-started")
      assert has_element?(view, "#import-run-count", "4 of about 12 issues fetched")
      assert has_element?(view, "#cancel-import")

      # The same after a reload: the wait is read from the run.
      assert has_element?(open_page(ctx), "#import-run-state", "Queued")

      ctx.run |> update_run(progress: %{progress | "phase" => "issues"}) |> Fetch.broadcast()

      assert has_element?(view, "#import-run-state", "Fetching from Jira")
      refute has_element?(view, "#import-run-queued")
      assert has_element?(view, "#import-run-started")
    end

    test "the run moving to fetched is shown live", ctx do
      view = open_page(ctx)

      progress = %{"phase" => "issues", "done" => 12, "total" => 12, "pages" => 2}
      ctx.run |> update_run(status: :fetched, progress: progress) |> Fetch.broadcast()

      assert has_element?(view, "#import-run-state", "Fetched")
      assert has_element?(view, "#import-run-fetched")
      assert has_element?(view, "#import-run-paths-link[href='/imports/#{ctx.run.id}/paths']")
      # A fetched run's bar is full whatever Jira's estimate said.
      assert has_element?(
               view,
               "#import-run-progress [role=progressbar] > span[style*='height: 100%; width: 100%']"
             )

      assert has_element?(view, "#cancel-import")
    end

    test "a broadcast about another run changes nothing", ctx do
      other = run_fixture(ctx.workspace, %{status: :fetching})
      view = open_page(ctx)

      # Straight to the page, so its own check of the id is what is tested,
      # not the topic it subscribed to.
      send(
        view.pid,
        {:import_run_updated,
         %{id: other.id, status: :failed, progress: %{}, error: "staging_limit"}}
      )

      assert has_element?(view, "#import-run-state", "Fetching from Jira")
      refute has_element?(view, "#import-run-error")
    end

    test "Cancel on a run that has moved on shows it as it is now", ctx do
      view = open_page(ctx)
      update_run(ctx.run, status: :failed, error: "unauthorized")

      view |> element("#cancel-import") |> render_click()

      assert render(view) =~ "This import can no longer be cancelled."
      assert has_element?(view, "#import-run-state", "Failed")
      assert has_element?(view, "#import-run-error", "Jira did not accept the saved API token")
    end
  end

  describe "the import" do
    setup ctx do
      run =
        update_run(ctx.run,
          status: :fetched,
          scope: %{"projects" => ["STRA", "OPS"], "epics" => []}
        )

      stage_full_items(run, jira_board_items())
      %{run: run}
    end

    test "Run page shows progress and Open board after the import", ctx do
      view = open_page(ctx)
      run = start_import(ctx)

      assert has_element?(view, "#import-run-state", "Importing")
      assert has_element?(view, "#import-run-importing")
      assert has_element?(view, "#import-run-board-count", "0 of 2 boards done")
      assert has_element?(view, "#import-board-STRA[data-status=pending]", "Waiting")
      assert has_element?(view, "#import-board-OPS[data-status=pending]", "Waiting")
      refute has_element?(view, "#cancel-import")

      assert :ok = perform_board(run, "STRA")

      assert has_element?(view, "#import-run-board-count", "1 of 2 boards done")
      assert has_element?(view, "#import-board-STRA[data-status=written]", "Written")

      assert has_element?(
               view,
               "#import-run-board-progress [role=progressbar][aria-valuenow='50']"
             )

      assert :ok = perform_board(run, "OPS")

      assert has_element?(view, "#import-run-state", "Imported")
      assert has_element?(view, "#import-run-imported", "The import has finished.")
      assert has_element?(view, "#import-run-board-count", "2 of 2 boards done")

      for {key, entry} <- boards_by_key(run) do
        assert has_element?(view, "#import-board-#{key}[data-status=written]")

        assert has_element?(
                 view,
                 "#import-board-#{key} #open-board-#{entry.board_id}[href='/boards/#{entry.board_id}']",
                 "Open board"
               )
      end
    end

    test "Run page shows the report after an import", ctx do
      view = open_page(ctx)
      refute has_element?(view, "#import-report")

      run = start_import(ctx)
      assert has_element?(view, "#import-report-count-writing[data-count='11']")

      assert :ok = perform_board(run, "STRA")
      assert :ok = perform_board(run, "OPS")

      assert has_element?(view, "#import-report-total", "11 fetched issues")
      assert has_element?(view, "#import-report-count-imported[data-count='11']", "Imported")
      refute has_element?(view, "#import-report-count-writing")
      refute has_element?(view, "#import-report-not-written")
      refute has_element?(view, "#import-report-failures")

      for {key, entry} <- boards_by_key(run) do
        assert has_element?(
                 view,
                 "#import-report-board-#{key} #import-report-open-board-#{entry.board_id}[href='/boards/#{entry.board_id}']"
               )
      end

      assert has_element?(view, "#import-report-people-none")
      assert has_element?(view, "#import-report-restricted", "were not fetched")
      refute has_element?(view, "#import-report-restricted-not-sent")
    end

    test "the report of an import with restricted issues lists those the agent was not sent",
         ctx do
      scope = Map.put(ctx.run.scope, "restricted", true)
      stage_full_items(ctx.run, [jira_item("STRA-90", restricted?: true)])
      run = start_import(%{ctx | run: update_run(ctx.run, scope: scope)})
      assert :ok = perform_board(run, "STRA")
      view = open_page(ctx)

      assert has_element?(
               view,
               "#import-report-left #import-report-restricted-not-sent",
               "STRA-90"
             )

      assert has_element?(view, "#import-report-count-restricted_not_sent[data-count='1']")
      assert has_element?(view, "#import-report-restricted", "was set to include")
      # Nobody left work in Jira, so that text is not there.
      refute has_element?(view, "#import-report-left > ul")
      refute has_element?(view, "#import-report-restricted-purged")

      # Once the fetched issues are gone it says they are not listed any more.
      Repo.delete_all(StagedItem)
      view = open_page(ctx)
      assert has_element?(view, "#import-report-purged")
      assert has_element?(view, "#import-report-restricted-purged", "no longer listed")

      # With no issue to list there is no CSV, and the JSON says so.
      json = "#import-report-json[aria-describedby='import-report-purged']"
      assert has_element?(view, json, "Download as JSON")
      refute has_element?(view, "#import-report-csv")
      refute has_element?(view, "#import-report-download-note")

      update_run(run, scope: Map.delete(scope, "restricted"))
      refute has_element?(open_page(ctx), "#import-report-restricted-purged")
    end

    test "the report is offered as a file once there is one", ctx do
      refute has_element?(open_page(ctx), "#import-report-json")

      run = start_import(ctx)
      view = open_page(ctx)

      for {format, label} <- [{"json", "Download as JSON"}, {"csv", "Download as CSV"}] do
        link =
          "#import-report-#{format}[href='/imports/#{run.id}/report.#{format}']" <>
            "[aria-describedby='import-report-download-note']"

        assert has_element?(view, link, label)
      end

      assert has_element?(view, "#import-report-download-note", "every issue and every file")
    end

    test "the report still counts every issue once the fetched ones are deleted", ctx do
      run = start_import(ctx)
      for key <- ["STRA", "OPS"], do: assert(:ok = perform_board(run, key))
      view = open_page(ctx)
      assert has_element?(view, "#import-report-people")
      refute has_element?(view, "#import-report-kept")
      total = view |> element("#import-report-total") |> render()

      later = :second |> DateTime.utc_now() |> DateTime.add(15, :day)
      assert Retention.purge_staging(later, 14) > 0

      view = open_page(ctx)
      assert view |> element("#import-report-total") |> render() == total
      # Only the staged copy went: the archive can still be downloaded.
      assert has_element?(view, "#import-report-kept", "Stride's working copy")
      refute has_element?(view, "#import-report-purged")
      refute has_element?(view, "#import-report-people")
    end

    test "the report counts the issues of a board deleted since on their own", ctx do
      run = start_import(ctx)
      assert :ok = perform_board(run, "STRA")
      assert :ok = perform_board(run, "OPS")
      Board |> Repo.get!(boards_by_key(run)["OPS"].board_id) |> Repo.delete!()

      view = open_page(ctx)
      assert has_element?(view, "#import-report-count-imported")

      assert has_element?(
               view,
               "#import-report-count-board_deleted",
               "On a board deleted since"
             )

      refute has_element?(view, "#import-report-not-written")
    end

    test "a failed board is listed with why", ctx do
      run = start_import(ctx)
      from(s in StagedItem, where: s.run_id == ^run.id and s.key == "OPS-3") |> Repo.delete_all()
      view = open_page(ctx)

      ExUnit.CaptureLog.capture_log(fn ->
        assert :ok = perform_board(run, "STRA")
        assert :ok = perform_board(run, "OPS")
      end)

      assert has_element?(view, "#import-run-state", "Imported")
      assert has_element?(view, "#import-run-imported", "some boards could not be written")
      assert has_element?(view, "#import-board-OPS[data-status=failed]", "Not written")
      assert has_element?(view, "#import-board-OPS", "Nothing was left to write to this board.")
      refute has_element?(view, "#import-board-OPS a")

      assert has_element?(
               view,
               "#import-report-failure-OPS",
               "Nothing was left to write to this board."
             )

      refute has_element?(view, "#import-report-board-OPS a")
    end

    test "every board failing fails the run", ctx do
      run = start_import(ctx)
      Repo.delete!(%Kanban.Imports.Connection{id: run.connection_id})
      view = open_page(ctx)

      ExUnit.CaptureLog.capture_log(fn ->
        assert :ok = perform_board(run, "STRA")
        assert :ok = perform_board(run, "OPS")
      end)

      assert has_element?(view, "#import-run-state", "Failed")
      assert has_element?(view, "#import-run-error", "No board could be written.")

      assert has_element?(
               view,
               "#import-board-STRA",
               "This import's Jira connection was deleted."
             )
    end
  end

  defp start_import(ctx) do
    {:ok, run} = ctx.org_admin |> Scope.for_user() |> Imports.start_import(ctx.run)
    run
  end

  defp display_name(user), do: Kanban.Imports.Paths.user_names([user.id])[user.id]

  defp perform_board(run, key),
    do: perform_job(ImportWorker, %{run_id: run.id, container_key: key})

  defp boards_by_key(run) do
    run
    |> Repo.reload!()
    |> Imports.import_boards()
    |> Map.new(&{&1.key, &1})
  end

  describe "each state" do
    test "a failed run says why from its error code", ctx do
      view = open_page(ctx, update_run(ctx.run, status: :failed, error: "staging_limit"))

      assert has_element?(view, "#import-run-error", "more than one import can hold")
      refute has_element?(view, "#cancel-import")
    end

    test "a run whose query Jira refused says that something chosen may be gone", ctx do
      view = open_page(ctx, update_run(ctx.run, status: :failed, error: "invalid_query"))

      assert has_element?(view, "#import-run-error", "may have been deleted or hidden in Jira")
    end

    test "an unknown error code gets the general message", ctx do
      view = open_page(ctx, update_run(ctx.run, status: :failed, error: "invalid_response"))

      assert has_element?(view, "#import-run-error", "could not finish")
    end

    test "a draft run links to its Scope page", ctx do
      view = open_page(ctx, update_run(ctx.run, status: :draft, last_fetched_at: nil))

      assert has_element?(view, "#import-run-scope-link[href='/imports/#{ctx.run.id}/scope']")
      refute has_element?(view, "#import-run-progress")
      refute has_element?(view, "#import-run-started")
    end
  end

  describe "the rewrites" do
    setup ctx do
      run = update_run(ctx.run, status: :imported)
      board = board_fixture(ctx.org_admin, %{name: "STRA (from Jira)"})
      %{run: run, board: board}
    end

    defp rewrite(ctx, status), do: rewrite_fixture(ctx.run, ctx.board, %{status: status})

    # The whole text of one element, so a command with more in it fails.
    defp text(view, selector) do
      view
      |> element(selector)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> String.trim()
    end

    test "Run page lists rewrites with the command and Leave in Jira", ctx do
      [pending, other_pending, drafted, left, preparing] =
        Enum.map([:pending, :pending, :drafted, :left_in_jira, :preparing], &rewrite(ctx, &1))

      view = open_page(ctx)

      assert has_element?(view, "#import-run-rewrites", "Claude Code")

      for {rewrite, label} <- [
            {pending, "Waiting for the agent"},
            {drafted, "Draft ready for review"},
            {left, "Left in Jira"},
            {preparing, "Preparing"}
          ] do
        row = "#import-rewrite-#{rewrite.id}[data-status=#{rewrite.status}]"
        assert has_element?(view, row <> " .rewrite-status", label)
        assert has_element?(view, row <> " a[href='/boards/#{ctx.board.id}']", "STRA (from Jira)")
      end

      # The command and Leave in Jira only while the agent can run it.
      for rewrite <- [pending, drafted] do
        assert has_element?(
                 view,
                 "#rewrite-command-#{rewrite.id}",
                 "/stride-import:rewrite-epic #{rewrite.id}"
               )

        assert has_element?(view, "#leave-rewrite-#{rewrite.id}", "Leave in Jira")
      end

      for rewrite <- [left, preparing] do
        refute has_element?(view, "#rewrite-command-#{rewrite.id}")
        refute has_element?(view, "#leave-rewrite-#{rewrite.id}")
        refute has_element?(view, "#review-rewrite-#{rewrite.id}")
      end

      # The Rewrite page is linked while there is a draft to read.
      assert has_element?(
               view,
               "#review-rewrite-#{drafted.id}[href='/imports/#{ctx.run.id}/rewrites/#{drafted.id}']",
               "Review the draft"
             )

      assert has_element?(view, "#review-rewrite-#{pending.id}", "Open the rewrite")

      assert has_element?(
               view,
               "#rewrite-command-all",
               "/stride-import:rewrite-epic #{pending.id} #{other_pending.id}"
             )
    end

    test "Run page shows the runtime tabs", ctx do
      [first, second] = Enum.map([:pending, :pending], &rewrite(ctx, &1))
      view = open_page(ctx)

      assert has_element?(view, "[role=tablist][aria-label='Coding agents']")

      # Claude Code first, then each tab in turn, back to the first at the end.
      for {runtime, name, plugin, entry_point} <- [
            {"claude_code", "Claude Code", "stride-import", "/stride-import:rewrite-epic"},
            {"codex_cli", "Codex CLI", "stride-codex-import", "$stride-import-rewrite-epic"},
            {"copilot_cli", "GitHub Copilot CLI", "stride-copilot-import",
             "/stride-import-rewrite-epic"},
            {"gemini_cli", "Gemini CLI", "stride-gemini-import", "/rewrite-epic"},
            {"opencode", "OpenCode", "stride-opencode-import", "/rewrite-epic"},
            {"pi", "Pi", "stride-pi-import", "/skill:stride-import-rewrite-epic"},
            {"claude_code", "Claude Code", "stride-import", "/stride-import:rewrite-epic"}
          ] do
        tab = "#rewrite-runtime-#{runtime}[role=tab]"
        view |> element(tab, name) |> render_click()

        assert has_element?(view, tab <> "[aria-selected=true]")
        # element/2 raises unless exactly one tab is selected.
        assert text(view, "[role=tab][aria-selected=true]") == name

        panel =
          "#rewrite-runtime-panel[role=tabpanel][aria-labelledby=rewrite-runtime-#{runtime}]"

        assert has_element?(view, panel, "Run a command in #{name},")
        assert has_element?(view, panel, "with the #{plugin} plugin installed")

        assert text(view, "#rewrite-command-#{first.id}") == "#{entry_point} #{first.id}"

        assert text(view, "#rewrite-command-all") ==
                 "#{entry_point} #{first.id} #{second.id}"

        # A copy button of its own, so no "Copied!" from another runtime.
        for {id, target} <- [
              {"copy-rewrite-command-all-#{runtime}", "#rewrite-command-all"},
              {"copy-rewrite-command-#{first.id}-#{runtime}", "#rewrite-command-#{first.id}"}
            ],
            do: assert(view |> element("##{id}") |> render() =~ target)
      end
    end

    test "the chosen runtime stays when the rewrites are read again", ctx do
      rewrite = rewrite(ctx, :preparing)
      view = open_page(ctx)
      view |> element("#rewrite-runtime-codex_cli") |> render_click()

      {:ok, pending} =
        Queries.transition_rewrite(rewrite, :pending,
          bundle_json: ~s({"items":[]}),
          mapping_version: 0
        )

      Review.broadcast_updated(pending)

      assert text(view, "#rewrite-command-#{rewrite.id}") ==
               "$stride-import-rewrite-epic #{rewrite.id}"
    end

    test "an unknown runtime changes nothing", ctx do
      rewrite = rewrite(ctx, :pending)
      view = open_page(ctx)
      view |> element("#rewrite-runtime-copilot_cli") |> render_click()

      for params <- [%{"runtime" => "unknown_cli"}, %{"runtime" => ["codex_cli"]}, %{}] do
        render_click(view, "select_runtime", params)

        assert has_element?(view, "#rewrite-runtime-copilot_cli[aria-selected=true]")

        assert text(view, "#rewrite-command-#{rewrite.id}") ==
                 "/stride-import-rewrite-epic #{rewrite.id}"
      end
    end

    test "every language names the agents in its tabs and the plugin of the chosen one", ctx do
      rewrite(ctx, :pending)

      sentences =
        for locale <- ~w(en de es fr ja pt zh) do
          {:ok, view, _html} =
            ctx
            |> Map.update!(:conn, &Plug.Test.init_test_session(&1, %{"locale" => locale}))
            |> logged_in(ctx.org_admin)
            |> live(~p"/imports/#{ctx.run.id}")

          for {runtime, name} <- [
                {"claude_code", "Claude Code"},
                {"codex_cli", "Codex CLI"},
                {"copilot_cli", "GitHub Copilot CLI"},
                {"gemini_cli", "Gemini CLI"},
                {"opencode", "OpenCode"},
                {"pi", "Pi"}
              ],
              do: assert(text(view, "#rewrite-runtime-#{runtime}") == name)

          view |> element("#rewrite-runtime-codex_cli") |> render_click()
          sentence = text(view, "#rewrite-runtime-panel > p")
          assert sentence =~ "Codex CLI"
          assert sentence =~ "stride-codex-import"
          sentence
        end

      # No language falls back to another's words.
      assert sentences |> Enum.uniq() |> length() == 7
    end

    test "a rewrite whose files are copied shows its command without a reload", ctx do
      rewrite = rewrite(ctx, :preparing)
      view = open_page(ctx)
      refute has_element?(view, "#rewrite-command-#{rewrite.id}")

      {:ok, pending} =
        Queries.transition_rewrite(rewrite, :pending,
          bundle_json: ~s({"items":[]}),
          mapping_version: 0
        )

      Review.broadcast_updated(pending)

      assert has_element?(view, "#import-rewrite-#{rewrite.id}[data-status=pending]")
      assert has_element?(view, "#rewrite-command-#{rewrite.id}")
    end

    test "Run page shows the flag when the mapping changes, without a reload", ctx do
      pending = rewrite(ctx, :pending)
      signed_off = rewrite(ctx, :signed_off)
      view = open_page(ctx)
      refute has_element?(view, "#rebuild-needed-#{pending.id}")

      # What a save of the mapping stores and broadcasts.
      ctx.run |> update_run(mapping_version: 1) |> Fetch.broadcast()

      assert has_element?(
               view,
               "#import-rewrite-#{pending.id} #rebuild-needed-#{pending.id}",
               "Rebuild needed"
             )

      refute has_element?(view, "#rebuild-needed-#{signed_off.id}")

      # Still open: it can be drafted and left in Jira as before.
      assert has_element?(view, "#rewrite-command-#{pending.id}")
      assert has_element?(view, "#leave-rewrite-#{pending.id}")
    end

    test "a run with no rewrite shows no list", ctx do
      refute has_element?(open_page(ctx), "#import-run-rewrites")
    end

    test "Leave in Jira asks for a reason, then leaves the epic in Jira", ctx do
      pending = rewrite(ctx, :pending)
      view = open_page(ctx)

      view |> element("#leave-rewrite-#{pending.id}") |> render_click()
      assert has_element?(view, "#leave-rewrite-modal", "in Jira?")

      view |> form("#leave-rewrite-form", leave: %{reason: "   "}) |> render_submit()
      assert has_element?(view, "#leave-rewrite-error", "Say why this work stays in Jira.")
      assert Repo.reload!(pending).status == :pending

      view
      |> form("#leave-rewrite-form", leave: %{reason: "Owned by payments"})
      |> render_submit()

      refute has_element?(view, "#leave-rewrite-modal")
      assert has_element?(view, "#import-rewrite-#{pending.id}[data-status=left_in_jira]")
      refute has_element?(view, "#leave-rewrite-#{pending.id}")

      assert render(view) =~
               "Left in Jira. The issues that were to be rewritten will not be imported."

      left = "#import-report-left-#{pending.group_key}"
      assert has_element?(view, "#{left} .left-reason", "Owned by payments")
      assert has_element?(view, "#{left} .left-by", "Left by #{display_name(ctx.org_admin)}")
      assert has_element?(view, "#{left} .left-at time[datetime]")

      stored = Repo.reload!(pending)
      assert stored.status == :left_in_jira
      assert is_nil(stored.bundle_json)
    end

    test "Who Else Is Watching: a rewrite left in Jira elsewhere is shown as left here", ctx do
      pending = rewrite(ctx, :pending)
      view = open_page(ctx)
      other = open_page(ctx)
      assert has_element?(view, "#rewrite-command-#{pending.id}")

      other |> element("#leave-rewrite-#{pending.id}") |> render_click()
      other |> form("#leave-rewrite-form", leave: %{reason: "Not ours"}) |> render_submit()

      assert has_element?(view, "#import-rewrite-#{pending.id}[data-status=left_in_jira]")
      refute has_element?(view, "#rewrite-command-#{pending.id}")
      # Nothing was open here, so there is nothing to explain.
      refute render(view) =~ "This rewrite can no longer be left in Jira."
      refute render(other) =~ "This rewrite can no longer be left in Jira."
    end

    test "a rewrite signed off elsewhere closes the confirmation and says why", ctx do
      drafted = rewrite(ctx, :drafted)
      view = open_page(ctx)
      view |> element("#leave-rewrite-#{drafted.id}") |> render_click()

      drafted |> Ecto.Changeset.change(status: :signed_off) |> Repo.update!()
      :ok = Review.broadcast_updated(drafted)

      refute has_element?(view, "#leave-rewrite-modal")
      assert render(view) =~ "This rewrite can no longer be left in Jira."
    end

    test "a run undone elsewhere closes the confirmation and says why", ctx do
      pending = rewrite(ctx, :pending)
      view = open_page(ctx)
      view |> element("#leave-rewrite-#{pending.id}") |> render_click()

      ctx.run |> Repo.reload!() |> update_run(status: :undone) |> Fetch.broadcast()

      refute has_element?(view, "#leave-rewrite-modal")
      assert render(view) =~ "This rewrite can no longer be left in Jira."
    end

    test "Keep rewriting closes the confirmation and changes nothing", ctx do
      pending = rewrite(ctx, :pending)
      view = open_page(ctx)

      view |> element("#leave-rewrite-#{pending.id}") |> render_click()
      view |> element("#cancel-leave-rewrite") |> render_click()

      refute has_element?(view, "#leave-rewrite-modal")
      assert Repo.reload!(pending).status == :pending
    end

    test "Change the Rights: a demoted org-admin pressing Leave in Jira is refused", ctx do
      pending = rewrite(ctx, :pending)
      view = open_page(ctx)
      view |> element("#leave-rewrite-#{pending.id}") |> render_click()

      ctx.org_admin
      |> Kanban.Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

      view |> form("#leave-rewrite-form", leave: %{reason: "Not ours"}) |> render_submit()

      flash = assert_redirect(view, "/imports")
      assert flash["error"] =~ "Only an org-admin can leave an epic in Jira."
      assert Repo.reload!(pending).status == :pending
    end

    test "a rewrite that moved on in another tab is shown as it is now", ctx do
      pending = rewrite(ctx, :pending)
      view = open_page(ctx)
      view |> element("#leave-rewrite-#{pending.id}") |> render_click()

      # An agent drafts it, then signs it off, while the dialog is open.
      {:ok, drafted} =
        Kanban.Imports.Queries.transition_rewrite(pending, :drafted,
          draft: %{},
          draft_sha256: "x"
        )

      {:ok, _signed} =
        Kanban.Imports.Queries.transition_rewrite(drafted, :signed_off, by: ctx.org_admin)

      view |> form("#leave-rewrite-form", leave: %{reason: "Not ours"}) |> render_submit()

      assert render(view) =~ "This rewrite can no longer be left in Jira."
      assert Repo.reload!(pending).status == :signed_off
    end

    test "an epic not started at import is listed as pending once its board is written", ctx do
      run = update_run(ctx.run, status: :fetched)

      stage_full_items(
        run,
        jira_board_items() ++
          [jira_epic("STRA-50", jira_status(:todo)), jira_item("STRA-51", jira_under("STRA-50"))]
      )

      view = open_page(ctx)
      run = start_import(%{ctx | run: run})
      assert :ok = perform_board(run, "STRA")

      [rewrite] = from(r in Kanban.Imports.Rewrite, where: r.run_id == ^run.id) |> Repo.all()
      assert rewrite.status == :pending
      assert has_element?(view, "#import-rewrite-#{rewrite.id}[data-status=pending]", "STRA-50")

      assert has_element?(
               view,
               "#rewrite-command-#{rewrite.id}",
               "/stride-import:rewrite-epic #{rewrite.id}"
             )
    end
  end

  describe "undo" do
    setup ctx do
      run =
        update_run(ctx.run,
          status: :fetched,
          scope: %{"projects" => ["STRA", "OPS"], "epics" => []}
        )

      stage_full_items(run, jira_board_items())
      ctx = %{ctx | run: run}
      imported = start_import(ctx)
      for key <- ["STRA", "OPS"], do: :ok = perform_board(imported, key)
      %{run: Repo.reload!(run)}
    end

    defp workspace_boards(ctx),
      do: from(b in Kanban.Boards.Board, where: b.workspace_id == ^ctx.workspace.id) |> Repo.all()

    test "Undo import lists the boards, then deletes them", ctx do
      view = open_page(ctx)
      boards = workspace_boards(ctx)
      refute has_element?(view, "#undo-import-modal")

      view |> element("#undo-import") |> render_click()

      assert has_element?(view, "#undo-import-modal")
      for board <- boards, do: assert(has_element?(view, "#undo-import-boards li", board.name))
      refute has_element?(view, "#undo-import-changes")
      refute has_element?(view, "#undo-import-confirm-name")

      view |> form("#undo-import-form") |> render_submit()

      assert has_element?(view, "#import-run-state[data-status=undone]", "Undone")
      assert has_element?(view, "#import-run-undone")
      refute has_element?(view, "#undo-import")
      refute has_element?(view, "#import-report")
      assert render(view) =~ "Import undone. The boards it created were deleted."
      assert workspace_boards(ctx) == []
    end

    test "Keep the import closes the confirmation and changes nothing", ctx do
      view = open_page(ctx)
      view |> element("#undo-import") |> render_click()
      view |> element("#cancel-undo-import") |> render_click()

      refute has_element?(view, "#undo-import-modal")
      assert has_element?(view, "#import-run-state[data-status=imported]")
      assert length(workspace_boards(ctx)) == 2
    end

    test "changes made in Stride are listed and the board's name is asked for", ctx do
      [board | _rest] = ctx |> workspace_boards() |> Enum.sort_by(&{&1.name, &1.id})
      backlog = board |> Kanban.Columns.list_columns() |> Kanban.Columns.first_named("Backlog")
      Kanban.TasksFixtures.task_fixture(backlog, %{title: "Added in Stride"})

      view = open_page(ctx)
      view |> element("#undo-import") |> render_click()

      assert has_element?(view, "#undo-import-change-tasks_added", "1 task added")
      assert has_element?(view, "#undo-import-confirm-name")

      view |> form("#undo-import-form", undo: %{confirm_name: "wrong"}) |> render_submit()

      assert has_element?(view, "#undo-import-error")
      assert has_element?(view, "#import-run-state[data-status=imported]")
      assert length(workspace_boards(ctx)) == 2

      view |> form("#undo-import-form", undo: %{confirm_name: board.name}) |> render_submit()

      assert has_element?(view, "#import-run-state[data-status=undone]")
      assert workspace_boards(ctx) == []
    end

    test "a legal hold's refusal stays on the page, until the import is undone", ctx do
      view = open_page(ctx)
      refute has_element?(view, "#import-run-undo-refused")
      view |> element("#undo-import") |> render_click()
      [board | _rest] = workspace_boards(ctx)

      organization = Repo.get!(Organization, ctx.workspace.organization_id)

      hold =
        legal_hold_fixture(organization, ctx.org_admin, scope_type: :board, scope_id: board.id)

      view |> form("#undo-import-form") |> render_submit()

      reason = "because a board of this import was under a legal hold"
      assert render(view) =~ "so the import cannot be undone."
      refute has_element?(view, "#undo-import-modal")
      assert has_element?(view, "#import-run-undo-refused", reason)
      assert has_element?(view, "#import-run-state[data-status=imported]")
      assert length(workspace_boards(ctx)) == 2

      # A page opened later says so too, and still offers Undo.
      later = open_page(ctx)
      assert has_element?(later, "#import-run-undo-refused", reason)

      release_legal_hold_fixture(hold, ctx.org_admin)
      later |> element("#undo-import") |> render_click()
      later |> form("#undo-import-form") |> render_submit()

      assert has_element?(later, "#import-run-undone")
      refute has_element?(later, "#import-run-undo-refused")
      assert workspace_boards(ctx) == []
    end

    test "every kind of change is named, a task on another board as one that stays" do
      labels = for kind <- Changes.kinds(), do: UndoDialog.change_label(kind, 2)

      assert labels == Enum.uniq(labels)
      assert "2 tasks moved to another board, where they stay" in labels
    end

    test "Change the Rights: a demoted org-admin pressing Undo is refused", ctx do
      view = open_page(ctx)
      view |> element("#undo-import") |> render_click()

      ctx.org_admin
      |> Kanban.Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

      view |> form("#undo-import-form") |> render_submit()

      flash = assert_redirect(view, "/imports")
      assert flash["error"] =~ "Only an org-admin can undo an import."
      assert Repo.reload!(ctx.run).status == :imported
      assert length(workspace_boards(ctx)) == 2
    end

    test "a run undone in another tab closes the confirmation", ctx do
      view = open_page(ctx)
      view |> element("#undo-import") |> render_click()

      {:ok, _undone} = ctx.org_admin |> Scope.for_user() |> Imports.undo_run(ctx.run)

      assert has_element?(view, "#import-run-state[data-status=undone]")
      refute has_element?(view, "#undo-import-modal")
      refute has_element?(view, "#import-report")
      assert render(view) =~ "This import can no longer be undone."
    end

    test "a broadcast from before the import finished changes neither state nor dialog", ctx do
      view = open_page(ctx)
      view |> element("#undo-import") |> render_click()

      # An invitation job's broadcast that was slower than the board jobs.
      Fetch.broadcast(%{ctx.run | status: :importing})

      assert has_element?(view, "#import-run-state[data-status=imported]")
      assert has_element?(view, "#undo-import-modal")
    end

    test "Change the Rights: a broadcast after a demotion leads away", ctx do
      view = open_page(ctx)

      ctx.org_admin
      |> Kanban.Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      Fetch.broadcast(ctx.run)

      # Mounted again, the page refuses for the role: the import is still there.
      assert_redirect(view, "/imports/#{ctx.run.id}")

      assert {:error, {:redirect, %{to: "/imports", flash: flash}}} =
               live(logged_in(ctx, ctx.org_admin), ~p"/imports/#{ctx.run.id}")

      refute flash["error"] =~ "no longer exists"
    end
  end

  describe "the Jira data archive" do
    test "is offered on a fetched, importing and imported run that has one", ctx do
      run_archive_fixture(ctx.run, %{item_count: 1_234, byte_size: 2_621_440})

      for status <- [:fetched, :importing, :imported] do
        view = open_page(ctx, update_run(ctx.run, status: status))

        link = "#download-jira-data[href='/imports/#{ctx.run.id}/archive']"
        assert has_element?(view, link, "Download all Jira data")
        assert has_element?(view, "#jira-data-archive-note", "1234 issues in one file (2.5 MB)")

        assert has_element?(
                 view,
                 "#download-jira-data[aria-describedby='jira-data-archive-note']"
               )
      end
    end

    test "is not offered while the run fetches or after it ended", ctx do
      run_archive_fixture(ctx.run)

      for status <- [:draft, :fetching, :failed, :cancelled, :undone] do
        view = open_page(ctx, update_run(ctx.run, status: status))
        refute has_element?(view, "#jira-data-archive"), "offered on a #{status} run"
      end
    end

    test "a run fetched before archives existed has no button", ctx do
      view = open_page(ctx, update_run(ctx.run, status: :fetched))
      refute has_element?(view, "#jira-data-archive")
    end

    test "appears when the fetch finishes and goes with Cancel", ctx do
      view = open_page(ctx)
      refute has_element?(view, "#jira-data-archive")

      run_archive_fixture(ctx.run)
      ctx.run |> update_run(status: :fetched) |> Fetch.broadcast()
      assert has_element?(view, "#download-jira-data")

      view |> element("#cancel-import") |> render_click()

      assert has_element?(view, "#import-run-state", "Cancelled")
      refute has_element?(view, "#jira-data-archive")
      assert archive_of(ctx.run) == nil
    end

    test "a Cancel pressed just after a colleague's Import changes nothing", ctx do
      run = update_run(ctx.run, status: :fetched)
      run_archive_fixture(run)
      view = open_page(ctx, run)
      update_run(run, status: :importing)

      view |> element("#cancel-import") |> render_click()

      assert render(view) =~ "This import can no longer be cancelled."
      refute has_element?(view, "#cancel-import")
      assert has_element?(view, "#download-jira-data")
      assert Repo.reload!(run).status == :importing
      assert archive_of(run)
    end

    test "Undo says the file goes too, only when there is one, and deletes it", ctx do
      update_run(ctx.run, status: :imported)
      view = open_page(ctx)
      view |> element("#undo-import") |> render_click()
      assert has_element?(view, "#undo-import-modal")
      refute has_element?(view, "#undo-import-archive")
      # The report goes either way.
      assert has_element?(view, "#undo-import-report", "The import report is deleted too")

      run_archive_fixture(ctx.run)
      view = open_page(ctx)
      view |> element("#undo-import") |> render_click()
      assert has_element?(view, "#undo-import-archive", "choose Download all Jira data first")

      view |> form("#undo-import-form") |> render_submit()

      assert has_element?(view, "#import-run-state[data-status=undone]")
      refute has_element?(view, "#jira-data-archive")
      assert archive_of(ctx.run) == nil
    end

    test "a run that could not store it says so", ctx do
      view = open_page(ctx, update_run(ctx.run, status: :failed, error: "archive_failed"))
      assert has_element?(view, "#import-run-error", "could not store the file of your Jira data")
    end
  end

  describe "who can see it" do
    test "a member is redirected to Imports", ctx do
      assert {:error, {:redirect, %{to: "/imports"}}} =
               live(logged_in(ctx, ctx.member), ~p"/imports/#{ctx.run.id}")
    end

    test "with the flag off the page redirects to the boards", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(logged_in(ctx, ctx.org_admin), ~p"/imports/#{ctx.run.id}")
    end

    test "a bad, unknown or other workspace's run id redirects to Imports", ctx do
      other_workspace = org_workspace_fixture(organization_fixture())
      foreign = run_fixture(other_workspace, %{status: :fetching})

      for id <- ["abc", "0", "999999999", "#{foreign.id}"] do
        assert {:error, {:redirect, %{to: "/imports"}}} =
                 live(logged_in(ctx, ctx.org_admin), "/imports/#{id}")
      end
    end
  end
end
