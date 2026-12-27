defmodule KanbanWeb.ImportLive.PreviewTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Phoenix.LiveViewTest
  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures
  import KanbanWeb.PageReads

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo

  @created ~U[2026-10-01 09:00:00Z]
  @todo %{id: "1", name: "To Do", category: :todo}
  @doing %{id: "3", name: "In Progress", category: :in_progress}
  @done %{id: "5", name: "Done", category: :done}

  @left %{"reason" => "Ops plans in Jira", "by_id" => 1, "at" => "2026-12-13T10:00:00Z"}

  # Built at run time so no literal token is in the source.
  defp token, do: "ghp_" <> String.duplicate("c", 24)

  defp item(key, overrides) do
    [project, _number] = String.split(key, "-")

    struct!(
      %Item{
        external_id: "id-" <> key,
        external_key: key,
        container_ref: project,
        kind: :issue,
        source_type: "Story",
        title: "Issue #{key}",
        status: @todo,
        priority: %{id: nil, name: nil, rank: 0},
        created_at: @created
      },
      overrides
    )
  end

  defp under(epic_key),
    do: [parent_external_id: "id-" <> epic_key, parent_external_key: epic_key, parent_kind: :epic]

  # STRA: a not-started epic (rewritten) and a started epic with a started
  # story and a not-started bug (rewritten). OPS: an epic left in Jira and
  # a started story.
  defp items do
    [
      item("STRA-1", kind: :epic, source_type: "Epic"),
      item("STRA-2", under("STRA-1")),
      item("STRA-10", kind: :epic, source_type: "Epic", status: @doing),
      item(
        "STRA-11",
        [
          status: @doing,
          body: "deploy with #{token()}",
          links: [
            %{
              type: :blocks,
              direction: :outward,
              external_id: "id-STRA-12",
              external_key: "STRA-12"
            }
          ]
        ] ++ under("STRA-10")
      ),
      item("STRA-12", [source_type: "Bug"] ++ under("STRA-10")),
      item("OPS-1", kind: :epic, source_type: "Epic"),
      item("OPS-2", under("OPS-1")),
      item("OPS-3", status: @doing)
    ]
  end

  defp switch(conn, workspace) do
    conn
    |> post(~p"/workspace/switch", %{"workspace_id" => workspace.id})
    |> recycle()
  end

  setup %{conn: conn} do
    organization = organization_fixture()
    org_admin = user_fixture(%{name: "Ana Admin"})
    organization_member_fixture(organization, org_admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [org_admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    run =
      run_fixture(workspace, %{
        status: :fetched,
        connection_id: connection_fixture(workspace, org_admin).id,
        created_by_id: org_admin.id,
        scope: %{"projects" => ["STRA", "OPS"], "epics" => []},
        options: %{"left_in_jira" => %{"OPS-1" => @left}}
      })

    %{conn: conn, org_admin: org_admin, member: member, workspace: workspace, run: run}
  end

  defp logged_in(ctx, user), do: ctx.conn |> log_in_user(user) |> switch(ctx.workspace)

  defp open_page(ctx) do
    {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), ~p"/imports/#{ctx.run.id}/preview")
    render_async(view, 2_000)
    view
  end

  defp scope(ctx), do: %Scope{user: ctx.org_admin, workspace: ctx.workspace}

  # A mapping saved on another page, with its broadcast still on the way.
  defp map_doing_to_review(run) do
    mapping = %Mapping{statuses: %{"3" => %{"column" => "Review"}}}

    run
    |> Ecto.Changeset.change(mapping: Mapping.to_stored(mapping), mapping_version: 1)
    |> Repo.update!()
  end

  # Stops the next task that builds a plan once it has read the run, until it
  # is sent `:build`.
  defp hold_next_build(view) do
    handler = "hold-build-#{System.unique_integer([:positive])}"
    config = %{handler: handler, test: self(), view: view.pid}
    :ok = :telemetry.attach(handler, [:kanban, :repo, :query], &__MODULE__.hold_build/4, config)
    on_exit(fn -> :telemetry.detach(handler) end)
  end

  @doc false
  def hold_build(_event, _measurements, %{source: "import_runs"}, config) do
    if self() not in [config.test, config.view] do
      :telemetry.detach(config.handler)
      send(config.test, {:build_held, self()})

      receive do
        :build -> :ok
      end
    end
  end

  def hold_build(_event, _measurements, _metadata, _config), do: :ok

  describe "the plan" do
    test "Preview page renders the plan and the Import button state", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)

      assert has_element?(view, "#import-preview-title", "Preview")
      refute has_element?(view, "#preview-loading")
      refute has_element?(view, "#preview-blocking")

      # STRA: the started story and the started epic as a goal; the
      # not-started bug is rewritten, so its link is dropped.
      assert has_element?(view, "#preview-board-STRA .board-tasks", "1 task")
      assert has_element?(view, "#preview-board-STRA .board-tasks [data-column=Doing]", "Doing 1")
      assert has_element?(view, "#preview-board-STRA .board-types", "1 work task")
      assert has_element?(view, "#preview-board-STRA .board-goals", "1 goal")

      assert has_element?(
               view,
               "#preview-board-STRA .board-rewrite [data-group=STRA-1]",
               "STRA-1"
             )

      assert has_element?(view, "#preview-board-STRA .board-rewrite [data-group=STRA-10]")
      assert has_element?(view, "#preview-board-STRA .board-dropped li", "STRA-11 blocks STRA-12")
      assert has_element?(view, "#preview-board-STRA .board-dropped li", "not imported")

      # OPS: its epic is left in Jira and named with how many issues stay there.
      assert has_element?(view, "#preview-board-OPS .board-tasks", "1 task")
      assert has_element?(view, "#preview-board-OPS .board-left [data-group=OPS-1]", "(1 issue)")

      # The credential warning names the issue and field, never the value.
      assert has_element?(
               view,
               "#preview-board-STRA .board-credentials li",
               "STRA-11: the description looks like it holds a credential."
             )

      refute render(view) =~ token()

      assert has_element?(view, "#import-button[data-importable=true]")
      refute has_element?(view, "#import-button[disabled]")
    end

    test "an issue to rewrite that looks like it holds a credential is listed apart", ctx do
      file = %{
        external_id: "1",
        url: "https://jira.example/1",
        size: 3,
        mime_type: "text/plain",
        restricted?: false,
        filename: token()
      }

      stage_full_items(
        ctx.run,
        items() ++
          [
            item("STRA-3", [title: "Use #{token()}"] ++ under("STRA-1")),
            item("STRA-4", [attachments: [file]] ++ under("STRA-1"))
          ]
      )

      view = open_page(ctx)
      list = "#preview-board-STRA .board-held-out li"

      assert has_element?(view, "#preview-board-STRA h3", "that the agent will not see")
      assert has_element?(view, list, "STRA-3: the title looks like it holds a credential.")
      assert has_element?(view, list, "STRA-4: a file name or another field looks like")
      refute has_element?(view, "#preview-board-STRA .board-credentials li", "STRA-3")
      refute has_element?(view, "#preview-board-OPS .board-held-out")
      refute render(view) =~ token()
      assert has_element?(view, "#import-button[data-importable=true]")
    end

    test "A blocking error disables Import", ctx do
      broken = item("STRA-40", status: @done, created_at: nil)
      stage_full_items(ctx.run, items() ++ [broken])
      view = open_page(ctx)

      assert has_element?(
               view,
               "#preview-blocking .preview-error",
               "STRA-40 cannot be written as a task: completed_at is refused."
             )

      assert has_element?(view, "#import-button[disabled]")
      assert has_element?(view, "#import-button[data-importable=false]")
    end

    test "a run where every epic is left in Jira cannot be imported", ctx do
      ctx.run
      |> Ecto.Changeset.change(options: %{"left_in_jira" => %{"OPS-1" => @left}})
      |> Repo.update!()

      stage_full_items(ctx.run, [
        item("OPS-1", kind: :epic, source_type: "Epic"),
        item("OPS-2", under("OPS-1"))
      ])

      view = open_page(ctx)

      assert has_element?(view, "#preview-board-OPS .board-empty")
      assert has_element?(view, "#preview-board-OPS .board-left [data-group=OPS-1]")
      assert has_element?(view, "#preview-blocking .preview-error", "Nothing would be imported")
      assert has_element?(view, "#import-button[disabled]")
    end

    test "a run that moves on is shown again and can no longer be imported", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      assert has_element?(view, "#import-button[data-importable=true]")

      run = ctx.run |> Ecto.Changeset.change(status: :importing) |> Repo.update!()
      Fetch.broadcast(run)
      render_async(view, 2_000)

      assert has_element?(view, "#preview-not-fetched")
      assert has_element?(view, "#import-button[disabled]")
    end

    test "a fetching run shows no plan until the fetch has finished", ctx do
      run = ctx.run |> Ecto.Changeset.change(status: :fetching) |> Repo.update!()
      stage_full_items(run, items())
      view = open_page(ctx)

      assert has_element?(view, "#preview-not-fetched")
      assert has_element?(view, "#import-button[disabled]")
      refute has_element?(view, "#preview-loading")

      # A progress broadcast leaves the status alone and builds nothing.
      Fetch.broadcast(run)
      render_async(view, 2_000)
      refute has_element?(view, "#preview-board-STRA")

      fetched = run |> Ecto.Changeset.change(status: :fetched) |> Repo.update!()
      Fetch.broadcast(fetched)
      render_async(view, 2_000)

      refute has_element?(view, "#preview-not-fetched")
      assert has_element?(view, "#preview-board-STRA .board-tasks", "1 task")
      assert has_element?(view, "#import-button[data-importable=true]")
    end

    test "a broadcast that does not change the status does not rebuild the plan", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      assert has_element?(view, "#preview-board-OPS .board-tasks", "1 task")

      stage_full_items(ctx.run, [item("OPS-9", status: @doing)])
      Fetch.broadcast(ctx.run)
      render_async(view, 2_000)

      assert has_element?(view, "#preview-board-OPS .board-tasks", "1 task")
    end

    test "work left in Jira, or put back, on another page is shown", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      scope = Scope.for_user(ctx.org_admin)
      assert has_element?(view, "#preview-board-STRA .board-rewrite [data-group=STRA-1]")

      {:ok, _run} = Imports.leave_in_jira(scope, ctx.run, "STRA-1", "Later")
      render_async(view, 2_000)
      assert has_element?(view, "#preview-board-STRA .board-left [data-group=STRA-1]")

      {:ok, _run} = Imports.undo_leave(scope, ctx.run, "STRA-1")
      render_async(view, 2_000)
      assert has_element?(view, "#preview-board-STRA .board-rewrite [data-group=STRA-1]")
    end

    test "restricted issues kept from the agent are counted, until it may have them", ctx do
      scope = Map.put(ctx.run.scope, "restricted", true)
      ctx = %{ctx | run: ctx.run |> Ecto.Changeset.change(scope: scope) |> Repo.update!()}
      stage_full_items(ctx.run, items() ++ [item("STRA-20", restricted?: true)])
      view = open_page(ctx)

      assert has_element?(view, "#preview-board-STRA .board-restricted", "1 issue")
      refute has_element?(view, "#preview-board-OPS .board-restricted")

      # Chosen on the Rewrite or import page, open in another tab.
      admin = Scope.for_user(ctx.org_admin)
      {:ok, _run} = Imports.allow_restricted_rewrite(admin, ctx.run, ["STRA-20"])
      render_async(view, 2_000)
      refute has_element?(view, "#preview-board-STRA .board-restricted")
      assert has_element?(view, "#preview-board-STRA .board-rewrite [data-group='no_epic:STRA']")

      {:ok, _run} = Imports.keep_restricted_out(admin, ctx.run)
      render_async(view, 2_000)
      assert has_element?(view, "#preview-board-STRA .board-restricted", "1 issue")
    end

    @tag :capture_log
    test "a plan that cannot be built keeps Import disabled", ctx do
      stage_full_items(ctx.run, items())

      Repo.query!(
        "UPDATE import_staged_items SET data = '[1]'::jsonb WHERE run_id = $1 AND key = 'OPS-3'",
        [ctx.run.id]
      )

      view = open_page(ctx)

      assert has_element?(view, "#preview-failed", "could not be built")
      assert has_element?(view, "#import-button[disabled]")
      refute has_element?(view, "#preview-board-STRA")
    end

    test "a sub-task imported with its started story is not counted as rewritten", ctx do
      subtask = item("STRA-13", jira_subtask_of("STRA-11"))
      stage_full_items(ctx.run, [subtask | items()])
      view = open_page(ctx)

      group = "[data-group=STRA-10]"
      assert has_element?(view, "#preview-board-STRA .board-tasks [data-column=Backlog]", "1")
      assert has_element?(view, "#preview-board-STRA .board-rewrite #{group}", "(1 issue)")

      {:ok, _run} = ctx |> scope() |> Imports.leave_in_jira(ctx.run, "STRA-10", "Later", [])
      render_async(view, 2_000)
      assert has_element?(view, "#preview-board-STRA .board-left #{group}", "(1 issue)")
    end

    # The choice about the files is not in the plan, which is built later and so
    # would show any other choice anyway.
    test "a choice made while the page loads is not missed", ctx do
      stage_full_items(ctx.run, items())

      after_page_reads("import_runs", fn ->
        {:ok, _run} = ctx |> scope() |> Imports.choose_files(ctx.run, :link_only, [])
      end)

      view = open_page(ctx)
      assert_received {:page_read, "import_runs"}
      assert has_element?(view, "#preview-link-only[checked]")
    end

    # Between the page's reads the choice is made and put back, so to the page
    # nothing changed, but the build has read it in between.
    test "a choice made and put back during a build is not left in the plan", ctx do
      stage_full_items(ctx.run, items())
      %{pid: page} = view = open_page(ctx)
      paused = make_ref()
      test = self()

      after_page_reads("import_runs", fn ->
        # As :sys.suspend/1 asks it, which the page itself cannot call.
        send(page, {:system, {test, paused}, :suspend})
        {:ok, _run} = ctx |> scope() |> Imports.leave_in_jira(ctx.run, "STRA-1", "Later", [])
      end)

      hold_next_build(view)
      ctx.run |> map_doing_to_review() |> Fetch.broadcast()
      assert_receive {^paused, :ok}, 2_000
      assert_receive {:build_held, builder}, 2_000

      left = Repo.reload!(ctx.run)
      assert %{"STRA-1" => _choice} = left.options["left_in_jira"]
      {:ok, _run} = ctx |> scope() |> Imports.undo_leave(left, "STRA-1", [])

      built = Process.monitor(builder)
      send(builder, :build)
      assert_receive {:DOWN, ^built, :process, _pid, _reason}, 2_000
      :sys.resume(page)
      render_async(view, 2_000)

      assert has_element?(view, "#preview-board-STRA [data-column=Review]", "Review 1")
      assert has_element?(view, "#preview-board-STRA .board-rewrite [data-group=STRA-1]")
      refute has_element?(view, "#preview-board-STRA .board-left [data-group=STRA-1]")
    end

    test "while a plan is built again the page says so, and a press leaves the build alone",
         ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      refute has_element?(view, "#preview-rebuilding")

      hold_next_build(view)
      ctx.run |> map_doing_to_review() |> Fetch.broadcast()
      assert_receive {:build_held, builder}, 2_000

      # The outdated plan, marked, with Import disabled.
      assert has_element?(view, "#preview-board-STRA [data-column=Review]", "Review 0")
      assert has_element?(view, "#preview-rebuilding[role=status]", "This preview is outdated")

      assert has_element?(
               view,
               "#import-button[disabled][data-importable=false][aria-describedby=preview-rebuilding]"
             )

      # A press already on its way when the page heard of the change.
      assert render_hook(view, "import", %{}) =~ "the new preview is still being built"
      assert Process.alive?(builder)
      assert %{status: :fetched} = Repo.reload!(ctx.run)

      send(builder, :build)
      render_async(view, 2_000)
      assert has_element?(view, "#preview-board-STRA [data-column=Review]", "Review 1")
      refute has_element?(view, "#preview-rebuilding")

      view |> element("#import-button[data-importable=true]") |> render_click()
      assert_redirect(view, ~p"/imports/#{ctx.run.id}")
    end

    test "several changes that wait are read at once", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      reads = &count_page_reads(view.pid, "import_runs", &1)

      once = reads.(fn -> Fetch.broadcast(ctx.run) end)
      assert once > 0

      burst =
        reads.(fn ->
          :sys.suspend(view.pid)
          for _change <- 1..5, do: Fetch.broadcast(ctx.run)
          :sys.resume(view.pid)
        end)

      assert burst == once
    end

    @tag :capture_log
    test "a failed plan is built again when the choice goes back to the one before", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      set_data = "UPDATE import_staged_items SET data = $2 WHERE run_id = $1 AND key = 'OPS-3'"

      %{rows: [[data]]} =
        Repo.query!(
          "SELECT data FROM import_staged_items WHERE run_id = $1 AND key = 'OPS-3'",
          [ctx.run.id]
        )

      Repo.query!(set_data, [ctx.run.id, [1]])
      {:ok, left} = ctx |> scope() |> Imports.leave_in_jira(ctx.run, "STRA-1", "Later", [])
      render_async(view, 2_000)
      assert has_element?(view, "#preview-failed")

      Repo.query!(set_data, [ctx.run.id, data])
      {:ok, _run} = ctx |> scope() |> Imports.undo_leave(left, "STRA-1", [])
      render_async(view, 2_000)
      refute has_element?(view, "#preview-failed")
      assert has_element?(view, "#preview-board-STRA .board-rewrite [data-group=STRA-1]")
    end

    @tag :capture_log
    test "a plan that cannot be built again is not shown any more", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      assert has_element?(view, "#preview-board-STRA")

      Repo.query!(
        "UPDATE import_staged_items SET data = '[1]'::jsonb WHERE run_id = $1 AND key = 'OPS-3'",
        [ctx.run.id]
      )

      ctx.run |> map_doing_to_review() |> Fetch.broadcast()
      render_async(view, 2_000)

      assert has_element?(view, "#preview-failed", "could not be built")
      assert has_element?(view, "#import-button[disabled]")
      refute has_element?(view, "#preview-board-STRA")
    end

    test "a run that is gone when its status changes goes back to Imports", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)

      Repo.delete!(ctx.run)
      Fetch.broadcast(%{ctx.run | status: :cancelled})

      flash = assert_redirect(view, "/imports")
      assert flash["error"] == "That import no longer exists."
    end

    test "links back to the Rewrite or import page, and the run page links here", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)

      assert has_element?(view, "#back-to-paths[href='/imports/#{ctx.run.id}/paths']")

      {:ok, run_view, _html} = live(logged_in(ctx, ctx.org_admin), ~p"/imports/#{ctx.run.id}")

      assert has_element?(
               run_view,
               "#import-run-preview-link[href='/imports/#{ctx.run.id}/preview']"
             )
    end
  end

  describe "Import" do
    test "Import starts the import and opens the run page", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      run_path = ~p"/imports/#{ctx.run.id}"

      view |> element("#import-button") |> render_click()

      assert_redirect(view, run_path)
      assert %{status: :importing} = Repo.reload!(ctx.run)
      assert length(all_enqueued(worker: ImportWorker)) == 2
    end

    test "Two Import clicks in two tabs start one import", ctx do
      stage_full_items(ctx.run, items())
      first = open_page(ctx)
      second = open_page(ctx)
      run_path = ~p"/imports/#{ctx.run.id}"

      first |> element("#import-button") |> render_click()
      assert_redirect(first, run_path)

      # The second tab's button was pressed before its page heard the run
      # move, so the click still arrives.
      render_hook(second, "import", %{})
      flash = assert_redirect(second, run_path)
      assert flash["info"] == "This import has already started."

      assert length(all_enqueued(worker: ImportWorker)) == 2
    end

    test "a plan that became blocked keeps the run fetched", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      # Staging changed after the page built its plan.
      stage_full_items(ctx.run, [item("STRA-40", status: @done, created_at: nil)])

      view |> element("#import-button") |> render_click()
      render_async(view, 2_000)

      assert has_element?(view, "#import-button[disabled]")
      assert render(view) =~ "This import cannot start yet."
      assert %{status: :fetched} = Repo.reload!(ctx.run)
      assert all_enqueued(worker: ImportWorker) == []
    end

    test "Import never writes a mapping the page has not shown", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      map_doing_to_review(ctx.run)

      view |> element("#import-button") |> render_click()
      assert render(view) =~ "Nothing was imported"
      assert %{status: :fetched} = Repo.reload!(ctx.run)
      assert all_enqueued(worker: ImportWorker) == []

      # The new plan is shown, and that one is imported.
      render_async(view, 2_000)
      assert has_element?(view, "#preview-board-STRA [data-column=Review]", "Review 1")
      view |> element("#import-button") |> render_click()
      assert_redirect(view, ~p"/imports/#{ctx.run.id}")
      assert %{status: :importing} = Repo.reload!(ctx.run)
    end

    test "a member's click is refused", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      # Still a member of the workspace, so the role check is what refuses.
      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

      from(m in OrganizationMember, where: m.user_id == ^ctx.org_admin.id)
      |> Repo.update_all(set: [role: :member])

      view |> element("#import-button") |> render_click()

      assert_redirect(view, ~p"/imports")
      assert %{status: :fetched} = Repo.reload!(ctx.run)
    end
  end

  describe "Link to Jira only" do
    defp tick(view, on?),
      do: view |> element("#preview-files-form") |> render_change(%{"link_only" => "#{on?}"})

    defp link_only?(run), do: run |> Repo.reload!() |> Imports.link_only?()

    test "Preview toggles Link to Jira only", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)

      assert has_element?(view, "#preview-files", "Link to Jira only")
      assert has_element?(view, "#preview-link-only:not([checked])")
      refute link_only?(ctx.run)

      tick(view, true)
      assert has_element?(view, "#preview-link-only[checked]")
      assert link_only?(ctx.run)
      # The choice made on the page before is still there.
      assert %{"left_in_jira" => %{"OPS-1" => _}} = Repo.reload!(ctx.run).options

      # Still ticked when the page is opened again.
      again = open_page(ctx)
      assert has_element?(again, "#preview-link-only[checked]")

      tick(again, false)
      assert has_element?(again, "#preview-link-only:not([checked])")
      refute link_only?(ctx.run)
    end

    test "a page open in another tab shows the choice too", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      other = open_page(ctx)

      tick(view, true)
      assert has_element?(other, "#preview-link-only[checked]")
      tick(other, false)
      assert has_element?(view, "#preview-link-only:not([checked])")
      assert has_element?(view, "#import-button[data-importable=true]")

      Repo.delete!(ctx.run)
      Fetch.broadcast(ctx.run)
      assert_redirect(view, ~p"/imports")
    end

    test "a choice that finds a newer mapping shows its plan", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      map_doing_to_review(ctx.run)

      tick(view, true)
      render_async(view, 2_000)
      assert has_element?(view, "#preview-link-only[checked]")
      assert has_element?(view, "#preview-board-STRA [data-column=Review]", "Review 1")
    end

    test "Import keeps the choice, and no plan is built again for it", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)

      tick(view, true)
      assert has_element?(view, "#import-button[data-importable=true]")
      view |> element("#import-button") |> render_click()

      assert_redirect(view, ~p"/imports/#{ctx.run.id}")
      assert %{status: :importing} = run = Repo.reload!(ctx.run)
      assert Imports.link_only?(run)
    end

    test "cannot be chosen once the fetch is over with", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      ctx.run |> Ecto.Changeset.change(status: :importing) |> Repo.update!()

      tick(view, true)
      flash = assert_redirect(view, ~p"/imports/#{ctx.run.id}")
      assert flash["info"] == "This import has already started."
      refute link_only?(ctx.run)

      # A page that is not fetched does not offer it.
      refute ctx |> open_page() |> has_element?("#preview-files")
    end

    test "in an archived workspace opens the page again with the stored choice", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)

      ctx.workspace
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()

      tick(view, true)
      flash = assert_redirect(view, ~p"/imports/#{ctx.run.id}/preview")
      assert flash["error"] == "This workspace is archived."
      refute link_only?(ctx.run)
    end

    test "is refused for someone who is no org-admin any more", ctx do
      stage_full_items(ctx.run, items())
      view = open_page(ctx)
      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

      from(m in OrganizationMember, where: m.user_id == ^ctx.org_admin.id)
      |> Repo.update_all(set: [role: :member])

      tick(view, true)
      flash = assert_redirect(view, ~p"/imports")
      assert flash["error"] == "Only an org-admin can import."
      refute link_only?(ctx.run)
    end
  end

  describe "access" do
    test "a member is redirected to Imports", ctx do
      conn = logged_in(ctx, ctx.member)

      assert {:ok, redirected} =
               conn
               |> live(~p"/imports/#{ctx.run.id}/preview")
               |> follow_redirect(conn, "/imports")

      assert Phoenix.Flash.get(redirected.assigns.flash, :error) ==
               "Imports are run by an org-admin of this Organization."
    end

    test "with the flag off the page redirects to the boards", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(logged_in(ctx, ctx.org_admin), ~p"/imports/#{ctx.run.id}/preview")
    end

    test "a bad, unknown or other workspace's run id redirects to Imports", ctx do
      foreign = run_fixture(org_workspace_fixture(organization_fixture()), %{status: :fetched})

      for id <- ["abc", "0", "999999999", "#{foreign.id}"] do
        assert {:error, {:redirect, %{to: "/imports"}}} =
                 live(logged_in(ctx, ctx.org_admin), "/imports/#{id}/preview")
      end
    end
  end
end
