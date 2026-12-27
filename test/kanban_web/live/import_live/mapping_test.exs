defmodule KanbanWeb.ImportLive.MappingTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures
  import KanbanWeb.PageReads
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Mapping.Overview
  alias Kanban.Imports.Run
  alias Kanban.Organizations
  alias Kanban.Repo

  @qa %{id: "7", name: "QA Testing", category: :in_progress}
  @major %{id: "2", name: "Major", rank: 2}

  # A started epic with a story, a story with a sub-task and no epic, and a done
  # bug.
  defp items do
    doing = jira_status(:in_progress)

    [
      jira_epic("STRA-10", doing),
      jira_item("STRA-11", [status: doing, labels: ["Backend"]] ++ jira_under("STRA-10")),
      jira_item("STRA-12",
        source_type: "Task",
        status: @qa,
        priority: @major,
        labels: ["api-team"]
      ),
      jira_item("STRA-13", [status: doing] ++ jira_subtask_of("STRA-12")),
      jira_item("STRA-14", source_type: "Bug", status: jira_status(:done), labels: ["Urgent"])
    ]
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
        scope: %{"projects" => ["STRA"], "epics" => []}
      })

    stage_full_items(run, items())

    %{conn: conn, org_admin: org_admin, member: member, workspace: workspace, run: run}
  end

  defp logged_in(ctx, user \\ nil) do
    ctx.conn
    |> log_in_user(user || ctx.org_admin)
    |> post(~p"/workspace/switch", %{"workspace_id" => ctx.workspace.id})
    |> recycle()
  end

  defp open_page(ctx, tab \\ "status") do
    {:ok, view, _html} = live(logged_in(ctx), ~p"/imports/#{ctx.run.id}/mapping?tab=#{tab}")
    loaded(view)
  end

  # Waits for the task that reads the staged issues.
  defp loaded(view) do
    render_async(view, 2_000)
    view
  end

  defp scope(ctx), do: %Scope{user: ctx.org_admin, workspace: ctx.workspace}

  # Saves on another page, which saw version 0.
  defp save_elsewhere(ctx, columns),
    do: {:ok, _run} = ctx |> scope() |> Imports.save_mapping(ctx.run, 0, {:statuses, columns})

  defp stored(ctx), do: Repo.get!(Run, ctx.run.id)

  defp id(key), do: Overview.row_id(key)

  defp pick(view, key, value) do
    view |> form("#mapping-form", mapping: %{rows: %{id(key) => value}}) |> render_change()
    view
  end

  defp submit(view, mapping) do
    view |> form("#mapping-form", mapping: mapping) |> render_submit()
    loaded(view)
  end

  defp edit(view, key) do
    view |> element("#mapping-label-edit-#{id(key)}") |> render_click()
    view
  end

  defp rename(view, key, name, color \\ "gray") do
    edit(view, key)
    view |> form("#mapping-label-form", label: %{name: name, color: color}) |> render_submit()
    loaded(view)
  end

  defp demote(ctx) do
    ctx.org_admin
    |> Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()

    workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)
  end

  defp refusals,
    do: length(AuditLog.list_events([action: "import_action_refused"], order: :asc))

  # Stops the next task that reads the staged issues once it has read the run,
  # until the page stops the task itself.
  defp hold_next_load(view) do
    handler = "hold-load-#{System.unique_integer([:positive])}"
    config = %{handler: handler, test: self(), view: view.pid}
    :ok = :telemetry.attach(handler, [:kanban, :repo, :query], &__MODULE__.hold_load/4, config)
    on_exit(fn -> :telemetry.detach(handler) end)
  end

  @doc false
  def hold_load(_event, _measurements, %{source: "import_runs"}, config) do
    if self() not in [config.test, config.view] do
      :telemetry.detach(config.handler)
      send(config.test, :load_held)
      Process.sleep(:infinity)
    end
  end

  def hold_load(_event, _measurements, _metadata, _config), do: :ok

  describe "saving a change" do
    test "Mapping page saves a change and the preview updates", ctx do
      {:ok, preview, _html} = live(logged_in(ctx), ~p"/imports/#{ctx.run.id}/preview")
      loaded(preview)
      assert has_element?(preview, "#preview-board-STRA [data-column=Review]", "Review 0")

      view = open_page(ctx)
      submit(view, %{rows: %{id("7") => "Review"}})

      assert has_element?(view, "#mapping-row-#{id("7")}[data-value=Review]")
      assert render(view) =~ "Mapping saved."

      # The preview that was already open.
      loaded(preview)
      assert has_element?(preview, "#preview-board-STRA [data-column=Review]", "Review 1")
    end

    test "a status goes to another column and stays there when the page is opened again", ctx do
      ctx |> open_page() |> submit(%{rows: %{id("7") => "Done"}})

      assert %{mapping: %{"statuses" => %{"7" => %{"column" => "Done"}}}, mapping_version: 1} =
               stored(ctx)

      view = open_page(ctx)
      assert has_element?(view, "#mapping-value-#{id("7")} option[selected]", "Done")
    end

    test "an issue type becomes another Stride type", ctx do
      ctx |> open_page("types") |> submit(%{rows: %{id("Bug") => "work"}})
      assert stored(ctx).mapping["types"] == %{"Bug" => "work"}
    end

    test "a priority becomes another Stride priority", ctx do
      ctx |> open_page("priority") |> submit(%{rows: %{id("Major") => "critical"}})
      assert stored(ctx).mapping["priorities"] == %{"Major" => "critical"}
    end

    test "stories with sub-tasks become goals, and the preview counts one more goal", ctx do
      view = open_page(ctx, "types")
      assert has_element?(view, "#mapping-stories-note", "This import has 1 such issue.")

      submit(view, %{stories: "true"})

      assert stored(ctx).mapping["stories_as_goals"]
      assert has_element?(view, "#mapping-stories[checked]")

      {:ok, %{plan: %{boards: [board]}}} = ctx |> scope() |> Imports.preview(ctx.run.id)
      assert board.goals == 2
    end

    test "a label is renamed and gets a color", ctx do
      view = ctx |> open_page("labels") |> rename("api-team", "Platform", "teal")

      assert stored(ctx).mapping["labels"] == %{
               "api-team" => %{"name" => "Platform", "color" => "teal"}
             }

      row = "#mapping-label-#{id("api-team")}"
      assert has_element?(view, "#{row} [data-label-chip=teal]", "Platform")
      assert has_element?(view, row, "api-team in Jira")
      refute has_element?(view, "#mapping-label-form")
    end

    test "cancelling a label edit closes the form and stores nothing", ctx do
      view = ctx |> open_page("labels") |> edit("api-team")
      view |> form("#mapping-label-form", label: %{name: "Platform"}) |> render_change()
      view |> element("#mapping-label-cancel") |> render_click()

      refute has_element?(view, "#mapping-label-form")
      assert %{mapping: nil, mapping_version: 0} = stored(ctx)

      # Opened again it has the label's own name.
      edit(view, "api-team")
      assert has_element?(view, "#mapping-label-form input[value='api-team']")
    end

    test "a label given another label's name is merged into it, then separated", ctx do
      view = ctx |> open_page("labels") |> rename("api-team", " backend ")

      assert has_element?(view, "#mapping-errors", "the label Backend already is")
      assert stored(ctx).mapping == nil

      view |> element("#mapping-label-merge", "Merge into Backend") |> render_click()
      loaded(view)

      assert stored(ctx).mapping["labels"] == %{"api-team" => %{"into" => "backend"}}
      assert has_element?(view, "#mapping-label-#{id("api-team")}[data-into='#{id("backend")}']")
      assert has_element?(view, "#mapping-label-#{id("backend")}", "Also holds api-team")

      view |> element("#mapping-label-separate-#{id("api-team")}") |> render_click()
      loaded(view)

      assert %{mapping: %{"labels" => labels}, mapping_version: 2} = stored(ctx)
      assert labels == %{}
      refute has_element?(view, "#mapping-label-#{id("api-team")}[data-into]")
    end

    test "a label that looks like a credential is hidden everywhere on the page", ctx do
      # Built at run time, so no literal token is in the source. Import cuts the
      # name inside the token, so the label alone no longer looks like one.
      name = "deploy key for staging ghp_" <> String.duplicate("a", 20)
      token = String.slice(name, 0, 40)
      doing = jira_status(:in_progress)
      stage_full_items(ctx.run, [jira_item("STRA-20", status: doing, labels: [name])])

      view = open_page(ctx, "labels")
      row = "#mapping-label-#{id(token)}"
      hidden = fn -> refute render(view) =~ "ghp_" end

      assert has_element?(view, "#{row} [data-label-chip]", "Label hidden")

      assert has_element?(
               view,
               "#{row} .mapping-label-secret",
               "looks like it holds a credential"
             )

      assert has_element?(view, "#{row} button[aria-label='Edit the label (hidden)']")
      hidden.()

      # Its editor asks for a new name, and leaving it untouched loses nothing.
      edit(view, token)
      assert has_element?(view, "#mapping-label-form")
      hidden.()
      edit(view, "backend")
      refute render(view) =~ "Your label change was not saved."
      view |> element("#mapping-label-cancel") |> render_click()

      # Another label cannot take its name; the message and the offer hide it.
      rename(view, "backend", token)
      assert has_element?(view, "#mapping-errors", "the label (hidden) already is")
      assert has_element?(view, "#mapping-label-merge", "Merge into (hidden)")
      view |> element("#mapping-label-merge") |> render_click()
      loaded(view)
      assert has_element?(view, "#{row} [data-label-chip]", "Label hidden")
      hidden.()

      view |> element("#mapping-label-separate-#{id("backend")}") |> render_click()
      loaded(view)

      # Given another name it is written clean, and only Jira's name is hidden.
      rename(view, token, "Deploy")
      assert has_element?(view, "#{row} [data-label-chip]", "Deploy")
      assert has_element?(view, row, "(hidden) in Jira")
      refute has_element?(view, "#{row} .mapping-label-secret")
      hidden.()
    end

    test "a refused Separate offers no merge for the label being edited", ctx do
      view = ctx |> open_page("labels") |> rename("api-team", "Backend")
      view |> element("#mapping-label-merge") |> render_click()
      loaded(view)
      # The name is free while api-team is merged.
      rename(view, "urgent", "api-team")

      edit(view, "backend")
      view |> element("#mapping-label-separate-#{id("api-team")}") |> render_click()

      assert has_element?(view, "#mapping-errors", "api-team")
      refute has_element?(view, "#mapping-label-merge")
      refute has_element?(view, "#mapping-label-form")
      assert stored(ctx).mapping_version == 2
    end

    test "changing the name again takes the offer to merge away", ctx do
      view = ctx |> open_page("labels") |> rename("api-team", "Backend")
      assert has_element?(view, "#mapping-label-merge")

      view |> form("#mapping-label-form", label: %{name: "Backend 2"}) |> render_change()
      refute has_element?(view, "#mapping-label-merge")
      refute has_element?(view, "#mapping-errors")
    end
  end

  describe "a refused change" do
    test "Ready target refused, with the reason", ctx do
      view = open_page(ctx)

      render_submit(view, "save", %{
        "mapping" => %{"version" => "0", "rows" => %{id("7") => "Ready"}}
      })

      assert has_element?(view, "#mapping-errors", "QA Testing cannot go to Ready")
      assert %{mapping: nil, mapping_version: 0} = stored(ctx)
    end

    test "types that would break the two levels are refused, each with its reason", ctx do
      view = open_page(ctx, "types")

      render_submit(view, "save", %{
        "mapping" => %{
          "version" => "0",
          "rows" => %{
            id("Epic") => "work",
            id("Story") => "goal",
            id("Sub-task") => "goal",
            id("Bug") => "work"
          }
        }
      })

      assert has_element?(view, "#mapping-errors li", "Epic must stay a goal")
      assert has_element?(view, "#mapping-errors li", "Story cannot become a goal: some")
      assert has_element?(view, "#mapping-errors li", "Sub-task cannot become a goal: its issues")
      assert stored(ctx).mapping_version == 0
      # What was picked and allowed is still there.
      assert has_element?(view, "#mapping-value-#{id("Bug")} option[selected]", "Work")
    end

    test "goal is offered only for a type with no issue under another", ctx do
      view = open_page(ctx, "types")

      assert has_element?(view, "#mapping-value-#{id("Task")} option", "Goal")
      refute has_element?(view, "#mapping-value-#{id("Story")} option", "Goal")
      refute has_element?(view, "#mapping-value-#{id("Sub-task")} option", "Goal")
      refute has_element?(view, "#mapping-value-#{id("Epic")}")
      assert has_element?(view, "#mapping-row-#{id("Epic")}", "Epics always become goals.")
    end

    test "Ready is not offered, and the page says why", ctx do
      view = open_page(ctx)
      refute has_element?(view, "#mapping-form option", "Ready")
      assert has_element?(view, "#mapping-no-ready", "Ready is not offered")
    end

    test "a label name that is blank or too long is refused and kept in the form", ctx do
      view = ctx |> open_page("labels") |> rename("api-team", String.duplicate("x", 41))
      assert has_element?(view, "#mapping-errors", "Keep it to 40 characters or fewer.")
      assert has_element?(view, "#mapping-label-form input[value='#{String.duplicate("x", 41)}']")

      view |> form("#mapping-label-form", label: %{name: "  "}) |> render_submit()
      assert has_element?(view, "#mapping-errors", "Give the label api-team a name.")
      assert stored(ctx).mapping == nil
    end

    test "hand-made events are refused, not crashed", ctx do
      view = open_page(ctx)

      for params <- [
            %{},
            %{"mapping" => "x"},
            %{"mapping" => %{"version" => "0", "rows" => %{"nope" => "Done"}}},
            %{"mapping" => %{"version" => "0", "rows" => %{id("7") => %{"a" => "b"}}}},
            %{"mapping" => %{"version" => "zero", "rows" => %{id("7") => "Done"}}},
            %{"mapping" => %{"rows" => %{id("7") => "Done"}}}
          ] do
        render_submit(view, "save", params)
        render_change(view, "change", params)
        loaded(view)
      end

      render_change(view, "search", %{"search" => %{"query" => %{"a" => "b"}}})
      render_click(view, "merge_label", %{})

      view = open_page(ctx, "labels")
      render_click(view, "edit_label", %{"id" => "nope"})
      render_click(view, "merge_label", %{})
      render_submit(view, "save_label", %{"label" => "x"})
      render_click(view, "separate_label", %{"id" => "nope"})
      edit(view, "api-team")
      render_submit(view, "save_label", %{"label" => %{"name" => ["x"], "color" => 1}})

      assert has_element?(view, "#mapping-errors")
      assert %{mapping: nil, mapping_version: 0} = stored(ctx)
    end
  end

  describe "rights and other pages" do
    test "a fetch that finishes while the page loads is not missed", ctx do
      run = ctx.run |> Ecto.Changeset.change(status: :fetching) |> Repo.update!()

      after_page_reads("import_runs", fn ->
        run |> Ecto.Changeset.change(status: :fetched) |> Repo.update!() |> Fetch.broadcast()
      end)

      view = open_page(ctx)
      assert_received {:page_read, "import_runs"}
      assert has_element?(view, "#mapping-row-#{id("7")}")
    end

    test "an org-admin demoted while editing is refused and nothing is stored", ctx do
      view = ctx |> open_page() |> pick("7", "Review")
      demote(ctx)

      view |> form("#mapping-form", mapping: %{rows: %{id("7") => "Review"}}) |> render_submit()

      flash = assert_redirect(view, "/imports")
      assert flash["error"] =~ "Only an org-admin can change the mapping."
      assert %{mapping: nil, mapping_version: 0} = stored(ctx)
      assert refusals() == 1
    end

    test "a member, a stranger's run and a bad address are turned away", ctx do
      assert {:error, {:redirect, %{to: "/imports"}}} =
               live(logged_in(ctx, ctx.member), ~p"/imports/#{ctx.run.id}/mapping")

      other = run_fixture(org_workspace_fixture(organization_fixture()), %{status: :fetched})

      for id <- [other.id, 0, "abc"] do
        assert {:error, {:redirect, %{to: "/imports"}}} =
                 live(logged_in(ctx), "/imports/#{id}/mapping")
      end
    end

    test "with the flag off the page is hidden", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(logged_in(ctx), ~p"/imports/#{ctx.run.id}/mapping")
    end

    test "a change saved elsewhere is loaded when nothing here is unsaved", ctx do
      view = open_page(ctx)
      save_elsewhere(ctx, %{"7" => "Done"})

      loaded(view)
      assert has_element?(view, "#mapping-row-#{id("7")}[data-value=Done]")
      refute has_element?(view, "#mapping-changed")
    end

    test "a change saved elsewhere leaves unsaved picks alone until it is loaded", ctx do
      view = ctx |> open_page() |> pick("7", "Review")
      save_elsewhere(ctx, %{"5" => "Review"})

      assert has_element?(view, "#mapping-changed")
      assert has_element?(view, "#mapping-value-#{id("7")} option[selected]", "Review")

      # Saving over it is refused, and the page then shows what is stored.
      submit(view, %{rows: %{id("7") => "Review"}})
      assert render(view) =~ "The mapping was changed on another page."
      assert %{mapping_version: 1} = stored(ctx)
      assert has_element?(view, "#mapping-row-#{id("5")}[data-value=Review]")
      assert has_element?(view, "#mapping-value-#{id("7")} option[selected]", "Doing")
      refute has_element?(view, "#mapping-changed")
    end

    test "a change saved elsewhere while the lists are read is not overwritten", ctx do
      view = ctx |> open_page() |> pick("7", "Review")
      view |> element("#mapping-tab-types") |> render_click()

      hold_next_load(view)
      view |> form("#mapping-form", mapping: %{rows: %{id("Bug") => "work"}}) |> render_submit()
      assert_receive :load_held, 2_000

      {:ok, _run} =
        ctx |> scope() |> Imports.save_mapping(ctx.run, 1, {:statuses, %{"7" => "Done"}})

      loaded(view)
      assert has_element?(view, "#mapping-changed")

      view |> element("#mapping-tab-status") |> render_click()
      submit(view, %{rows: %{id("7") => "Review"}})

      assert %{mapping: %{"statuses" => %{"7" => %{"column" => "Done"}}}, mapping_version: 2} =
               stored(ctx)

      assert has_element?(view, "#mapping-value-#{id("7")} option[selected]", "Done")
    end

    test "the new mapping can be loaded from the notice", ctx do
      view = ctx |> open_page() |> pick("7", "Review")
      save_elsewhere(ctx, %{"7" => "Done"})

      view |> element("#mapping-reload") |> render_click()
      loaded(view)
      assert has_element?(view, "#mapping-value-#{id("7")} option[selected]", "Done")
    end

    test "progress of the run changes nothing on the page", ctx do
      view = ctx |> open_page() |> pick("7", "Review")
      Fetch.broadcast(ctx.run)
      refute has_element?(view, "#mapping-changed")
      assert has_element?(view, "#mapping-value-#{id("7")} option[selected]", "Review")
    end

    test "a run that moves on becomes read-only", ctx do
      view = open_page(ctx)
      moved = ctx.run |> Ecto.Changeset.change(status: :importing) |> Repo.update!()
      Fetch.broadcast(moved)

      loaded(view)
      assert has_element?(view, "#mapping-read-only", "Import has been pressed")
      refute has_element?(view, "#mapping-form")
      refute has_element?(view, "#mapping-failed")
      # Nothing was unsaved, so nothing was dropped.
      refute render(view) =~ "was dropped"
    end

    test "picks that can no longer be saved are not dropped in silence", ctx do
      view = ctx |> open_page() |> pick("7", "Review")
      cancelled = ctx.run |> Ecto.Changeset.change(status: :cancelled) |> Repo.update!()
      Fetch.broadcast(cancelled)

      loaded(view)
      assert render(view) =~ "What you had not saved here was dropped."
      assert has_element?(view, "#mapping-read-only", "This import was cancelled")
      assert stored(ctx).mapping == nil
    end

    test "a change sent while the lists are read again is not dropped in silence", ctx do
      view = open_page(ctx)
      hold_next_load(view)
      save_elsewhere(ctx, %{"5" => "Review"})
      assert_receive :load_held, 2_000

      save = &%{"mapping" => %{"version" => &1, "rows" => %{id("7") => "Review"}}}

      # Sent twice: its first save is what is being read.
      render_submit(view, "save", save.("7"))
      refute render(view) =~ "may not be saved"

      render_submit(view, "save", save.("0"))
      assert render(view) =~ "your last change may not be saved"
      assert stored(ctx).mapping_version == 1

      # The pick is still there once the lists are back.
      {:ok, _run} =
        ctx |> scope() |> Imports.save_mapping(ctx.run, 1, {:types, %{"Bug" => "work"}, false})

      loaded(view)
      assert has_element?(view, "#mapping-value-#{id("7")} option[selected]", "Review")
    end

    test "a pick made while the lists are read again is kept, and the change shown", ctx do
      view = open_page(ctx)
      hold_next_load(view)
      save_elsewhere(ctx, %{"5" => "Review"})
      assert_receive :load_held, 2_000

      change = &%{"mapping" => %{"version" => &1, "rows" => %{id("7") => &2}}}
      render_change(view, "change", change.("0", "Review"))
      # From a form of another version, whose picks are about another mapping.
      render_change(view, "change", change.("7", "Done"))

      # The next save stops the held load and starts one that ends.
      {:ok, _run} =
        ctx |> scope() |> Imports.save_mapping(ctx.run, 1, {:types, %{"Bug" => "work"}, false})

      loaded(view)
      assert has_element?(view, "#mapping-value-#{id("7")} option[selected]", "Review")
      assert has_element?(view, "#mapping-changed")
      # Nobody asked for a save, so nobody is told that one was not made.
      refute render(view) =~ "may not be saved"
      assert stored(ctx).mapping_version == 2
    end

    for tab <- ~w(labels people) do
      test "events made up on the #{tab} tab while the lists are read do nothing", ctx do
        view = open_page(ctx, unquote(tab))
        hold_next_load(view)
        save_elsewhere(ctx, %{"5" => "Review"})
        assert_receive :load_held, 2_000

        params = %{"mapping" => %{"version" => "0", "rows" => %{"a" => "b"}}}
        for event <- ~w(save change), do: render_click(view, event, params)
        assert has_element?(view, "#mapping-tab-#{unquote(tab)}[aria-current=page]")
      end
    end

    test "a label search typed while the lists are read again finds, then and after", ctx do
      view = open_page(ctx, "labels")
      hold_next_load(view)
      save_elsewhere(ctx, %{"5" => "Review"})
      assert_receive :load_held, 2_000

      view |> form("#mapping-label-search", search: %{query: "api"}) |> render_change()
      found = fn -> has_element?(view, "#mapping-label-#{id("api-team")}") end
      other = fn -> has_element?(view, "#mapping-label-#{id("backend")}") end
      assert {found.(), other.()} == {true, false}

      {:ok, _run} =
        ctx |> scope() |> Imports.save_mapping(ctx.run, 1, {:types, %{"Bug" => "work"}, false})

      loaded(view)
      assert {found.(), other.()} == {true, false}
    end

    test "a Separate sent while the lists are read again is not dropped in silence", ctx do
      view = open_page(ctx, "labels")
      hold_next_load(view)
      save_elsewhere(ctx, %{"5" => "Review"})
      assert_receive :load_held, 2_000

      render_click(view, "edit_label", %{"id" => id("api-team")})
      refute render(view) =~ "may not be saved"
      render_click(view, "separate_label", %{"id" => id("api-team")})
      assert render(view) =~ "your last change may not be saved"
    end

    test "no more names are sent once the rights are gone", ctx do
      [search, edit, tab] = for _n <- 1..3, do: open_page(ctx, "labels")
      demote(ctx)

      search |> form("#mapping-label-search", search: %{query: "api"}) |> render_change()
      edit |> element("#mapping-label-edit-#{id("api-team")}") |> render_click()
      tab |> element("#mapping-tab-types") |> render_click()

      for view <- [search, edit, tab], do: assert_redirect(view, "/imports")
    end

    test "saving on a run that moved on without a broadcast saves nothing", ctx do
      view = open_page(ctx)
      ctx.run |> Ecto.Changeset.change(status: :importing) |> Repo.update!()

      submit(view, %{rows: %{id("7") => "Done"}})
      assert render(view) =~ "The mapping can no longer be changed."
      assert render(view) =~ "What you had not saved here was dropped."
      assert has_element?(view, "#mapping-read-only")
      assert stored(ctx).mapping == nil
    end

    test "a click on such a run says nothing was dropped when nothing was", ctx do
      view = open_page(ctx, "labels")
      ctx.run |> Ecto.Changeset.change(status: :importing) |> Repo.update!()

      render_click(view, "separate_label", %{"id" => id("api-team")})
      assert render(view) =~ "The mapping can no longer be changed."
      refute render(view) =~ "was dropped"
    end

    test "leaving a label edit for something else says that it was not saved", ctx do
      typed = fn view ->
        edit(view, "api-team")

        view
        |> form("#mapping-label-form", label: %{name: "Platform", color: "gray"})
        |> render_change()

        view
      end

      leave = [
        &(&1 |> element("#mapping-tab-types") |> render_click()),
        &(&1 |> form("#mapping-label-search", search: %{query: "a"}) |> render_change()),
        &edit(&1, "backend"),
        &render_click(&1, "separate_label", %{"id" => id("backend")})
      ]

      for left <- leave do
        view = ctx |> open_page("labels") |> typed.()
        left.(view)
        refute has_element?(view, "#mapping-label-form input[value=Platform]")
        assert has_element?(view, "#flash-error", "Your label change was not saved.")

        # An editor nothing was typed in has nothing to lose.
        untouched = ctx |> open_page("labels") |> edit("api-team")
        left.(untouched)
        refute render(untouched) =~ "Your label change was not saved."
      end

      cancelled = ctx |> open_page("labels") |> typed.()
      render_click(cancelled, "cancel_label", %{})
      refute render(cancelled) =~ "Your label change was not saved."
    end

    test "a run deleted while the page is open sends it to the imports", ctx do
      view = open_page(ctx)
      Repo.delete!(ctx.run)

      view |> form("#mapping-form", mapping: %{rows: %{id("7") => "Done"}}) |> render_submit()
      assert_redirect(view, "/imports")
    end
  end

  describe "what is listed" do
    test "each tab lists its values with their number of issues", ctx do
      view = open_page(ctx)
      assert has_element?(view, "#mapping-row-#{id("3")}", "3 issues")
      assert has_element?(view, "#mapping-row-#{id("7")}", "1 issue")

      view |> element("#mapping-tab-types") |> render_click()
      assert_patch(view, ~p"/imports/#{ctx.run.id}/mapping?tab=types")
      assert has_element?(view, "#mapping-tab-types[aria-current=page]")
      assert has_element?(view, "#mapping-row-#{id("Bug")}")

      view |> element("#mapping-tab-labels") |> render_click()
      # The label a status brings, since its name is no column's.
      assert has_element?(view, "#mapping-label-#{id("jira-status: qa testing")}")
    end

    test "picks on one tab are kept, and marked, while another is open", ctx do
      view = ctx |> open_page() |> pick("7", "Review")
      view |> element("#mapping-tab-types") |> render_click()
      assert has_element?(view, "#mapping-tab-status", "(not saved)")

      view |> element("#mapping-tab-status") |> render_click()
      assert has_element?(view, "#mapping-value-#{id("7")} option[selected]", "Review")
    end

    test "saving one tab keeps the picks on another, which can be saved next", ctx do
      view = ctx |> open_page() |> pick("7", "Review")
      view |> element("#mapping-tab-types") |> render_click()
      submit(view, %{rows: %{id("Bug") => "work"}})

      refute has_element?(view, "#mapping-changed")
      assert has_element?(view, "#mapping-tab-status", "(not saved)")

      view |> element("#mapping-tab-status") |> render_click()
      submit(view, %{rows: %{id("7") => "Review"}})

      assert %{mapping: mapping, mapping_version: 2} = stored(ctx)
      assert %{"types" => %{"Bug" => "work"}} = mapping
      assert %{"statuses" => %{"7" => %{"column" => "Review"}}} = mapping
    end

    test "two statuses of one name are told apart by their projects", ctx do
      twin = %{id: "70", name: "QA Testing", category: :in_progress}
      stage_full_items(ctx.run, [jira_item("OPS-1", status: twin)])

      view = open_page(ctx)
      assert has_element?(view, "#mapping-name-#{id("7")}", "QA Testing (STRA)")
      assert has_element?(view, "#mapping-name-#{id("70")}", "QA Testing (OPS)")
      assert has_element?(view, "#mapping-name-#{id("3")}", ~r/^\s*In Progress\s*$/)
    end

    test "the labels are searched, and only the first are shown", ctx do
      many = for n <- 1..60, do: "team-#{n}"

      stage_full_items(ctx.run, [
        jira_item("STRA-50", status: jira_status(:in_progress), labels: many)
      ])

      view = open_page(ctx, "labels")
      assert has_element?(view, "#mapping-label-count", "Showing the first 50 of")

      view |> form("#mapping-label-search", search: %{query: "TEAM-6"}) |> render_change()
      assert has_element?(view, "#mapping-label-count", "2 labels")
      assert has_element?(view, "#mapping-label-#{id("team-60")}")
      refute has_element?(view, "#mapping-label-#{id("team-7")}")

      # A search of another shape is an empty one, and the page goes on.
      render_change(view, "search", %{"search" => ["x"]})
      assert has_element?(view, "#mapping-label-count", "Showing the first 50 of")
    end

    test "Jira's text is escaped", ctx do
      stage_full_items(ctx.run, [
        jira_item("STRA-51", status: %{id: "9", name: "<b>x</b>", category: :done})
      ])

      html = ctx |> open_page() |> render()
      assert html =~ "&lt;b&gt;x&lt;/b&gt;"
      refute html =~ "<b>x</b>"
    end

    test "a run with nothing imported directly says so", ctx do
      run = run_fixture(ctx.workspace, %{status: :fetched, scope: %{"projects" => ["STRA"]}})
      stage_full_items(run, [jira_item("STRA-60")])

      for tab <- ~w(status types priority labels) do
        assert has_element?(open_page(%{ctx | run: run}, tab), "#mapping-empty")
      end
    end

    test "the run and preview pages link here", ctx do
      path = ~p"/imports/#{ctx.run.id}/mapping"
      {:ok, show, _html} = live(logged_in(ctx), ~p"/imports/#{ctx.run.id}")
      assert has_element?(show, "#import-run-mapping-link[href='#{path}']")

      {:ok, preview, _html} = live(logged_in(ctx), ~p"/imports/#{ctx.run.id}/preview")
      assert has_element?(preview, "#preview-mapping-link[href='#{path}']")
    end
  end
end
