defmodule KanbanWeb.ImportLive.ShowTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Phoenix.LiveViewTest
  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Workers.ImportWorker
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
    test "Run page shows progress from the PubSub broadcast and Cancel purges", ctx do
      stage_rows(ctx.run, 4)
      view = open_page(ctx)

      assert has_element?(view, "#import-run-state", "Fetching from Jira")
      assert has_element?(view, "#import-run-started")
      assert has_element?(view, "#import-run-count", "0 issues fetched")

      Fetch.broadcast(%{
        ctx.run
        | progress: %{"phase" => "issues", "done" => 4, "total" => 12, "pages" => 1}
      })

      assert has_element?(view, "#import-run-count", "4 of about 12 issues fetched")
      assert has_element?(view, "#import-run-progress [role=progressbar][aria-valuenow='33']")

      view |> element("#cancel-import") |> render_click()

      assert has_element?(view, "#import-run-state", "Cancelled")
      assert render(view) =~ "Import cancelled. The data it fetched was deleted."
      refute has_element?(view, "#cancel-import")
      assert Repo.get!(Run, ctx.run.id).status == :cancelled
      assert staged_count(ctx.run) == 0
    end

    test "the run moving to fetched is shown live", ctx do
      view = open_page(ctx)

      Fetch.broadcast(%{
        ctx.run
        | status: :fetched,
          progress: %{"phase" => "issues", "done" => 12, "total" => 12, "pages" => 2}
      })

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
