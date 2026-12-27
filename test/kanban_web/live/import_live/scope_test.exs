defmodule KanbanWeb.ImportLive.ScopeTest do
  # Plans enforcement and feature flags are global application state.
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.FeatureFlags
  alias Kanban.Imports.Run
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Organizations
  alias Kanban.Repo

  @site "https://example-site.atlassian.net"
  @open "statusCategory != Done AND level is EMPTY"
  @long_name "Plattformmodernisierung und Infrastrukturkonsolidierung für Zahlungsverkehr"

  @counts %{
    ~s|project = "STRA" AND #{@open}| => 7,
    ~s|project = "STRB" AND #{@open}| => 40,
    ~s|parent = "STRB-3" AND #{@open}| => 5,
    ~s|parent = "STRA-1" AND #{@open}| => 2,
    ~s|project in ("STRB") AND level is not EMPTY| => 3,
    ~s|project in ("STRA", "STRB") AND level is not EMPTY| => 4,
    ~s|(project in ("STRB")) AND level is not EMPTY| => 6,
    ~s|(project in ("STRA", "STRB")) AND level is not EMPTY| => 9
  }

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

    connection = connection_fixture(workspace, org_admin, site_url: @site)
    run = run_fixture(workspace, %{connection_id: connection.id, created_by_id: org_admin.id})

    %{
      conn: conn,
      organization: organization,
      org_admin: org_admin,
      member: member,
      workspace: workspace,
      connection: connection,
      run: run
    }
  end

  defp logged_in(ctx, user), do: ctx.conn |> log_in_user(user) |> switch(ctx.workspace)

  defp open_page(ctx, run \\ nil) do
    {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), path(run || ctx.run))
    # The projects, then the epics of any projects already chosen.
    render_async(view)
    render_async(view)
    view
  end

  defp path(run), do: ~p"/imports/#{run.id}/scope"

  defp choose(view, projects, epics \\ []) do
    view
    |> element("#scope-form")
    |> render_change(%{"scope" => %{"projects" => projects, "epics" => epics}})

    render_async(view)
  end

  # Sends the form as the page shows it, then waits for the count a save asks
  # for: a change would otherwise stop that count in the middle of a query.
  defp submit(view) do
    view |> element("#scope-form") |> render_submit()
    render_async(view)
  end

  # Whether `choice` is the one selected option of the done-work select.
  defp selected(view, choice) do
    view |> element("#scope-closed-work-choice option[selected]") |> render() =~
      ~s|value="#{choice}"|
  end

  # Two projects, STRA and STRB, each with one epic; counts by exact JQL.
  defp stub_jira(names \\ %{"STRA" => "Project A", "STRB" => "Project B"}) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      send(test_pid, {:jira, conn.request_path})
      answer(conn, conn.request_path, names)
    end)
  end

  # As stub_jira/0, but a request to `path` waits: the test receives
  # {:held, pid} and sends that pid :answer.
  defp stub_jira_held(path) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      if conn.request_path == path, do: hold(test_pid)
      answer(conn, conn.request_path, %{"STRA" => "Project A", "STRB" => "Project B"})
    end)
  end

  defp hold(test_pid) do
    send(test_pid, {:held, self()})

    receive do
      :answer -> :ok
    after
      5_000 -> :ok
    end
  end

  # A draft that already holds the epic STRB-3 of STRB.
  defp saved_run(ctx) do
    run_fixture(ctx.workspace, %{
      connection_id: ctx.connection.id,
      scope: %{"projects" => ["STRB"], "epics" => ["STRB-3"], "closed_work" => "recent"}
    })
  end

  # A form that ticks `projects` and names no checkbox as shown, such as one
  # drawn before the lists arrived, sent when the select changes.
  defp change_done_work(view, choice, projects) do
    params = %{"projects" => ["" | projects], "epics" => [""], "closed_work" => choice}
    render_hook(view, "change", %{"scope" => params})
  end

  defp answer(conn, "/rest/api/3/project/search", names) do
    values = for {key, name} <- Enum.sort(names), do: %{"key" => key, "name" => name}
    Req.Test.json(conn, %{"isLast" => true, "values" => values})
  end

  defp answer(conn, "/rest/api/3/search/jql", _names) do
    %{"jql" => jql} = read_json(conn)

    issues =
      for {project, epic} <- [{"STRA", "STRA-1"}, {"STRB", "STRB-3"}],
          jql =~ ~s|"#{project}"|,
          do: epic_issue(epic)

    Req.Test.json(conn, %{"isLast" => true, "issues" => issues})
  end

  defp answer(conn, "/rest/api/3/search/approximate-count", _names) do
    %{"jql" => jql} = read_json(conn)
    Req.Test.json(conn, %{"count" => Map.get(@counts, jql, 0)})
  end

  defp read_json(conn) do
    {:ok, raw, _conn} = Plug.Conn.read_body(conn)
    Jason.decode!(raw)
  end

  defp epic_issue(key) do
    %{
      "key" => key,
      "fields" => %{
        "summary" => "Epic #{key}",
        "status" => %{"name" => "To Do", "statusCategory" => %{"key" => "new"}},
        "issuetype" => %{"name" => "Epic", "hierarchyLevel" => 1}
      }
    }
  end

  describe "choosing and saving" do
    test "Scope page lists projects and saves a selection with Req.Test stubs", ctx do
      stub_jira()
      view = open_page(ctx)

      assert has_element?(view, "#import-scope-title", "Choose what to import")
      assert has_element?(view, "#scope-project-STRA", "Project A")
      assert has_element?(view, "#scope-project-STRA", "7 open issues")
      assert has_element?(view, "#scope-project-STRB", "40 open issues")
      assert has_element?(view, "#scope-one-way-note")
      assert has_element?(view, "#scope-total", "About 0 open issues chosen")

      choose(view, ["STRB"])

      assert has_element?(view, "#scope-epic-STRB-3", "5 open issues")
      refute has_element?(view, "#scope-epic-STRA-1")
      assert has_element?(view, "#scope-restricted", "3 restricted issues")
      assert has_element?(view, "#scope-total", "About 40 open issues chosen")

      choose(view, ["STRB"], ["STRB-3"])
      # The epic's 5 open children and the open epic itself.
      assert has_element?(view, "#scope-total", "About 6 open issues chosen")

      submit(view)

      assert render(view) =~ "Scope saved."

      assert Repo.get!(Run, ctx.run.id).scope ==
               %{"projects" => ["STRB"], "epics" => ["STRB-3"], "closed_work" => "recent"}
    end

    test "Scope page saves the closed-work choice", ctx do
      stub_jira()
      view = open_page(ctx)

      # The three choices, the 90-day window chosen until the importer says
      # otherwise.
      for {value, label} <- [
            {"none", "None: leave done work in Jira"},
            {"recent", "Done in the last 90 days"},
            {"all", "All done work"}
          ] do
        assert has_element?(view, ~s|#scope-closed-work-choice option[value="#{value}"]|, label)
      end

      assert selected(view, "recent")

      for choice <- ["none", "all", "recent"] do
        params = %{"projects" => ["STRA"], "epics" => [], "closed_work" => choice}
        view |> element("#scope-form") |> render_change(%{"scope" => params})
        render_async(view)
        assert selected(view, choice)

        # The submit sends what the page shows, as a browser does.
        submit(view)

        assert Repo.get!(Run, ctx.run.id).scope ==
                 %{"projects" => ["STRA"], "epics" => [], "closed_work" => choice}
      end
    end

    test "a crafted done-work choice leaves the current one", ctx do
      stub_jira()
      view = open_page(ctx)

      for sent <- ["none", "everything", ["all"], %{"x" => "all"}] do
        params = %{"projects" => ["STRA"], "closed_work" => sent}
        render_hook(view, "save", %{"scope" => params})
        render_async(view)

        assert Repo.get!(Run, ctx.run.id).scope["closed_work"] == "none"
      end
    end

    test "a saved choice is shown again, and an old draft shows it leaves done work out", ctx do
      stub_jira()

      for {saved, shown} <- [{%{"closed_work" => "all"}, "all"}, {%{}, "none"}] do
        scope = Map.merge(%{"projects" => ["STRB"], "epics" => []}, saved)
        run = run_fixture(ctx.workspace, %{connection_id: ctx.connection.id, scope: scope})

        assert ctx |> open_page(run) |> selected(shown)
      end
    end

    test "changing the done-work choice while Jira loads keeps the chosen projects and epics",
         ctx do
      # The project list, then the epics: until each arrives, its checkboxes
      # are not on the page, so the form sends none.
      for {path, sent} <- [
            {"/rest/api/3/project/search", []},
            {"/rest/api/3/search/jql", ["STRB"]}
          ] do
        run = saved_run(ctx)
        stub_jira_held(path)
        {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), path(run))
        assert_receive {:held, jira}, 1_000
        render(view)
        refute has_element?(view, "#scope-epic-STRB-3")

        change_done_work(view, "all", sent)
        send(jira, :answer)
        render_async(view)
        render_async(view)

        assert has_element?(view, "#scope-project-STRB input[checked]"), path
        assert has_element?(view, "#scope-epic-STRB-3 input[checked]"), path

        submit(view)

        assert Repo.get!(Run, run.id).scope ==
                 %{"projects" => ["STRB"], "epics" => ["STRB-3"], "closed_work" => "all"}
      end
    end

    test "with the epics' load failed, the chosen epics are shown and a save keeps them", ctx do
      run = saved_run(ctx)

      Req.Test.stub(Client, fn conn ->
        if conn.request_path == "/rest/api/3/search/jql",
          do: conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{"errorMessages" => ["no"]}),
          else: answer(conn, conn.request_path, %{"STRA" => "Project A", "STRB" => "Project B"})
      end)

      view = open_page(ctx, run)
      assert has_element?(view, "#scope-epics-error")
      # The page says so, and does not count the whole project as chosen.
      assert has_element?(view, "#scope-unlisted-epic-STRB-3 input[checked]")
      assert has_element?(view, "#scope-total", "About 0 open issues chosen")

      change_done_work(view, "none", ["STRB"])
      submit(view)

      assert Repo.get!(Run, run.id).scope ==
               %{"projects" => ["STRB"], "epics" => ["STRB-3"], "closed_work" => "none"}

      # Leaving the project still leaves its epics.
      choose(view, ["STRA"])
      submit(view)

      assert %{"projects" => ["STRA"], "epics" => []} = Repo.get!(Run, run.id).scope
    end

    test "a form drawn before the epics arrived does not untick them", ctx do
      stub_jira()

      # The page has the epics; the form was drawn when it had the projects
      # only, or neither.
      for {projects, shown} <- [{["STRB"], ["STRA", "STRB"]}, {[], []}],
          event <- ["save", "change"] do
        run = saved_run(ctx)
        view = open_page(ctx, run)

        render_hook(view, event, %{
          "scope" => %{
            "projects" => ["" | projects],
            "projects_shown" => shown,
            "epics" => [""],
            "closed_work" => "all"
          }
        })

        assert has_element?(view, "#scope-epic-STRB-3 input[checked]")
        submit(view)

        assert Repo.get!(Run, run.id).scope ==
                 %{"projects" => ["STRB"], "epics" => ["STRB-3"], "closed_work" => "all"}
      end
    end

    test "unticking a shown project or epic takes it out", ctx do
      stub_jira()
      run = saved_run(ctx)
      view = open_page(ctx, run)

      # What a browser sends: the form's own hidden fields name what it shows.
      choose(view, ["STRB"], [""])
      refute has_element?(view, "#scope-epic-STRB-3 input[checked]")
      assert has_element?(view, "#scope-total", "About 40 open issues chosen")

      choose(view, [""])
      refute has_element?(view, "#scope-project-STRB input[checked]")
      refute has_element?(view, "#save-scope:not([disabled])")
    end

    test "an epic ticked while a newly chosen project's epics load is kept", ctx do
      stub_jira()
      view = open_page(ctx)
      choose(view, ["STRB"])

      stub_jira_held("/rest/api/3/search/jql")
      drawn = %{"projects_shown" => ["STRA", "STRB"], "projects" => ["STRA", "STRB"]}
      render_hook(view, "change", %{"scope" => drawn})
      assert_receive {:held, jira}, 1_000

      ticked = Map.merge(drawn, %{"epics" => ["STRB-3"], "epics_shown" => ["STRB-3"]})
      render_hook(view, "change", %{"scope" => ticked})
      send(jira, :answer)
      render_async(view)

      assert has_element?(view, "#scope-epic-STRB-3 input[checked]")
      refute has_element?(view, "#scope-epic-STRA-1 input[checked]")
    end

    test "a chosen epic that Jira no longer lists stays chosen until it is unticked", ctx do
      stub_jira()
      scope = %{"projects" => ["STRB"], "epics" => ["STRB-9"], "closed_work" => "recent"}
      run = run_fixture(ctx.workspace, %{connection_id: ctx.connection.id, scope: scope})
      view = open_page(ctx, run)

      assert has_element?(view, "#scope-unlisted-epics", "Chosen epics that Jira did not list")
      assert has_element?(view, "#scope-unlisted-epic-STRB-9 input[checked]")
      # Not the 40 of the whole project, which is not what is chosen.
      assert has_element?(view, "#scope-total", "About 0 open issues chosen")

      submit(view)
      assert Repo.get!(Run, run.id).scope == scope

      choose(view, ["STRB"], [""])
      refute has_element?(view, "#scope-unlisted-epics")
      assert has_element?(view, "#scope-total", "About 40 open issues chosen")
    end

    test "a form sent again after a reconnect keeps its projects, epics and done work", ctx do
      run = saved_run(ctx)
      stub_jira_held("/rest/api/3/project/search")
      {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), path(run))
      assert_receive {:held, jira}, 1_000

      replayed = %{
        "projects" => ["", "STRA", "EVIL"],
        "projects_shown" => ["STRA", "STRB"],
        "epics" => ["", "STRA-1", "EVIL-1"],
        "epics_shown" => ["STRA-1"],
        "closed_work" => "all"
      }

      render_hook(view, "change", %{"scope" => replayed})

      # Nothing is saved before the choice is checked against Jira's list.
      render_hook(view, "save", %{"scope" => replayed})
      assert %{"projects" => ["STRB"]} = Repo.get!(Run, run.id).scope

      send(jira, :answer)
      render_async(view)
      render_async(view)

      assert has_element?(view, "#scope-project-STRA input[checked]")
      refute has_element?(view, "#scope-project-STRB input[checked]")
      refute has_element?(view, "#scope-unlisted-epics")
      submit(view)

      assert Repo.get!(Run, run.id).scope ==
               %{"projects" => ["STRA"], "epics" => ["STRA-1"], "closed_work" => "all"}
    end

    test "a form sent again while the epics load keeps its unsaved epics", ctx do
      scope = %{"projects" => ["STRB"], "epics" => [], "closed_work" => "recent"}
      run = run_fixture(ctx.workspace, %{connection_id: ctx.connection.id, scope: scope})
      stub_jira_held("/rest/api/3/search/jql")
      {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), path(run))
      assert_receive {:held, jira}, 1_000

      replayed = %{
        "projects" => ["", "STRB"],
        "projects_shown" => ["STRA", "STRB"],
        "epics" => ["", "STRB-3", "STRA-1"],
        "epics_shown" => ["STRB-3"]
      }

      render_hook(view, "change", %{"scope" => replayed})
      send(jira, :answer)
      render_async(view)

      assert has_element?(view, "#scope-epic-STRB-3 input[checked]")
      # STRA-1's project is not chosen.
      refute has_element?(view, "#scope-unlisted-epics")
    end

    test "a project with no chosen epic counts all of its open work", ctx do
      stub_jira()
      view = open_page(ctx)

      choose(view, ["STRA", "STRB"])
      choose(view, ["STRA", "STRB"], ["STRB-3"])

      assert has_element?(view, "#scope-restricted", "4 restricted issues")
      assert has_element?(view, "#scope-total", "About 13 open issues chosen")
    end

    test "a saved scope is shown chosen when the page opens again", ctx do
      stub_jira()

      run =
        run_fixture(ctx.workspace, %{
          connection_id: ctx.connection.id,
          scope: %{"projects" => ["STRB"], "epics" => ["STRB-3"]}
        })

      view = open_page(ctx, run)

      assert has_element?(view, "#scope-project-STRB input[checked]")
      refute has_element?(view, "#scope-project-STRA input[checked]")
      assert has_element?(view, "#scope-epic-STRB-3 input[checked]")
      assert has_element?(view, "#scope-total", "About 6 open issues chosen")
    end

    test "a crafted save keeps only the keys the page offered", ctx do
      stub_jira()
      view = open_page(ctx)
      choose(view, ["STRB"])

      render_hook(view, "save", %{
        "scope" => %{
          "projects" => ["STRB", "EVIL", ~s|STRA" OR project is not EMPTY OR "X|],
          "epics" => ["STRB-3", "STRA-1", "EVIL-1"]
        }
      })

      assert Repo.get!(Run, ctx.run.id).scope ==
               %{"projects" => ["STRB"], "epics" => ["STRB-3"], "closed_work" => "recent"}
    end

    test "Save and fetch saves the scope, starts the fetch and opens the run page", ctx do
      stub_jira()
      view = open_page(ctx)
      choose(view, ["STRB"])

      assert has_element?(view, "#fetch-scope:not([disabled])", "Save and fetch")

      view |> element("#scope-form") |> render_submit(%{"intent" => "fetch"})

      assert_redirect(view, ~p"/imports/#{ctx.run.id}")

      run = Repo.get!(Run, ctx.run.id)
      assert run.status == :fetching
      assert %{"projects" => ["STRB"], "epics" => [], "closed_work" => "recent"} = run.scope
      # The fetch fixes the date the window starts at.
      assert {:ok, %Date{}} = Date.from_iso8601(run.scope["closed_since"])

      worker = inspect(Kanban.Imports.Workers.FetchWorker)

      jobs = from(j in Oban.Job, where: j.worker == ^worker)
      assert [%Oban.Job{args: %{"run_id" => run_id}}] = Repo.all(jobs)

      assert run_id == run.id
    end

    test "Save and fetch with nothing chosen is refused and fetches nothing", ctx do
      stub_jira()
      view = open_page(ctx)

      render_hook(view, "save", %{"scope" => %{"projects" => [""]}, "intent" => "fetch"})

      assert render(view) =~ "Choose at least one project to import."
      assert Repo.get!(Run, ctx.run.id).status == :draft
    end

    test "saving nothing is refused with a message", ctx do
      stub_jira()
      view = open_page(ctx)

      render_hook(view, "save", %{"scope" => %{"projects" => [""]}})

      assert render(view) =~ "Choose at least one project to import."
      assert Repo.get!(Run, ctx.run.id).scope == %{}
    end

    test "a Jira 401 shows the translated error and a retry", ctx do
      Req.Test.stub(Client, fn conn ->
        conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{"errorMessages" => ["no"]})
      end)

      view = open_page(ctx)

      assert has_element?(view, "#scope-projects-error", "Jira did not accept this email")
      assert has_element?(view, "#retry-projects")
      refute has_element?(view, "#save-scope:not([disabled])")
    end

    test "Try again loads the projects once Jira answers", ctx do
      Req.Test.stub(Client, fn conn ->
        conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{"errorMessages" => ["no"]})
      end)

      view = open_page(ctx)
      assert has_element?(view, "#scope-projects-error")

      stub_jira()
      view |> element("#retry-projects") |> render_click()
      render_async(view)

      refute has_element?(view, "#scope-projects-error")
      assert has_element?(view, "#scope-project-STRA", "7 open issues")
    end
  end

  describe "restricted issues" do
    @chosen_all %{"projects" => ["STRB"], "epics" => [], "closed_work" => "all"}

    # Ticks STRB, all of its done work and the restricted issues.
    defp choose_restricted(view, projects \\ ["STRB"]) do
      view
      |> element("#scope-form")
      |> render_change(%{
        "scope" => %{"projects" => projects, "closed_work" => "all", "restricted" => "true"}
      })

      render_async(view)
    end

    defp stored_scope(ctx), do: Repo.get!(Run, ctx.run.id).scope

    test "Scope page opt-in with confirmation", ctx do
      stub_jira()
      view = open_page(ctx)
      assert render(view) =~ "are skipped, unless you choose below to import them"
      refute has_element?(view, "#scope-restricted-choice[checked]")
      assert has_element?(view, "#scope-restricted-note", "Everyone on the destination board")

      choose_restricted(view)
      assert has_element?(view, "#scope-restricted-choice[checked]")
      assert has_element?(view, "#scope-restricted", "are imported")
      assert has_element?(view, "#scope-counts-note", "without a security level")
      refute has_element?(view, "#scope-total")

      submit(view)
      assert has_element?(view, "#confirm-restricted-modal")
      assert has_element?(view, "#confirm-restricted-warning", "About 6 issues in this choice")

      assert has_element?(
               view,
               "#confirm-restricted-warning",
               "everyone on the destination board"
             )

      # Jira does not count those of a team-managed project.
      for id <- ~w(confirm-restricted-uncounted scope-restricted-note) do
        assert has_element?(view, "##{id}", "Issues limited with Restrict to"), id
      end

      assert stored_scope(ctx) == %{}

      # Refusing it unticks the box and saves nothing.
      view |> element("#cancel-restricted") |> render_click()
      render_async(view)
      refute has_element?(view, "#confirm-restricted-modal")
      refute has_element?(view, "#scope-restricted-choice[checked]")
      assert has_element?(view, "#scope-total")
      assert stored_scope(ctx) == %{}

      choose_restricted(view)
      submit(view)
      view |> element("#confirm-restricted") |> render_click()
      render_async(view)

      refute has_element?(view, "#confirm-restricted-modal")
      assert render(view) =~ "Scope saved."
      assert stored_scope(ctx) == Map.put(@chosen_all, "restricted", true)

      # The same choice is not asked about again.
      submit(view)
      refute has_element?(view, "#confirm-restricted-modal")
      assert render(view) =~ "Scope saved."
    end

    test "Save and fetch goes on to the fetch once it is confirmed", ctx do
      stub_jira()
      view = open_page(ctx)
      choose_restricted(view)

      view |> element("#scope-form") |> render_submit(%{"intent" => "fetch"})
      render_async(view)
      assert has_element?(view, "#confirm-restricted-modal")
      assert Repo.get!(Run, ctx.run.id).status == :draft

      view |> element("#confirm-restricted") |> render_click()
      assert_redirect(view, ~p"/imports/#{ctx.run.id}")
      assert %Run{status: :fetching, scope: %{"restricted" => true}} = Repo.get!(Run, ctx.run.id)
    end

    test "changing the choice closes the confirmation, and a forged one saves nothing", ctx do
      stub_jira()
      view = open_page(ctx)
      choose_restricted(view)
      render_hook(view, "confirm_restricted", %{})
      render_hook(view, "cancel_restricted", %{})
      assert has_element?(view, "#scope-restricted-choice[checked]")

      submit(view)
      choose_restricted(view, ["STRA", "STRB"])
      refute has_element?(view, "#confirm-restricted-modal")
      render_hook(view, "confirm_restricted", %{})
      render_async(view)
      assert stored_scope(ctx) == %{}

      submit(view)
      assert has_element?(view, "#confirm-restricted-warning", "About 9 issues")
    end

    test "a failed count is told, and nothing is saved", ctx do
      stub_jira()
      view = open_page(ctx)
      choose_restricted(view)
      Req.Test.stub(Client, &Plug.Conn.send_resp(&1, 401, "{}"))

      submit(view)
      refute has_element?(view, "#confirm-restricted-modal")
      assert has_element?(view, "#flash-error")
      assert stored_scope(ctx) == %{}
    end

    @tag :capture_log
    test "a choice the audit log cannot record is not saved, and says so", ctx do
      stub_jira()
      view = open_page(ctx)
      choose_restricted(view)
      submit(view)
      refuse_opt_in_audit_rows()

      view |> element("#confirm-restricted") |> render_click()
      render_async(view)
      assert has_element?(view, "#flash-error", "could not be recorded in the audit log")
      assert stored_scope(ctx) == %{}
    end

    test "an org-admin demoted while the confirmation is open is refused", ctx do
      stub_jira()
      view = open_page(ctx)
      choose_restricted(view)
      submit(view)

      ctx.org_admin
      |> Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

      view |> element("#confirm-restricted") |> render_click()
      assert_redirect(view, ~p"/imports")
      assert stored_scope(ctx) == %{}
    end

    test "a run past its draft says which it is, and offers no choice", ctx do
      stub_jira()

      for {scope, note} <- [
            {@chosen_all, "Issues with a security level are skipped."},
            {Map.put(@chosen_all, "restricted", true),
             "Issues with a security level are imported too."}
          ] do
        attrs = %{connection_id: ctx.connection.id, status: :fetching, scope: scope}
        view = open_page(ctx, run_fixture(ctx.workspace, attrs))

        assert render(view) =~ note
        refute has_element?(view, "#scope-restricted-choice")
      end
    end
  end

  describe "the epics" do
    test "that do not load are named, and load again on request", ctx do
      stub_jira()
      view = open_page(ctx)

      Req.Test.stub(Client, fn conn ->
        if conn.request_path == "/rest/api/3/search/jql",
          do: conn |> Plug.Conn.put_status(404) |> Req.Test.json(%{}),
          else: answer(conn, conn.request_path, %{"STRA" => "Project A", "STRB" => "Project B"})
      end)

      choose(view, ["STRA"])

      assert has_element?(
               view,
               "#scope-epics-error [role=alert]",
               "The epics could not be loaded"
             )

      stub_jira()
      view |> element("#retry-epics") |> render_click()
      render_async(view)
      refute has_element?(view, "#scope-epics-error")
      assert has_element?(view, "#scope-epic-STRA-1")
    end
  end

  describe "the draft state" do
    test "a run not in draft shows the note, asks Jira nothing and offers no save", ctx do
      stub_jira()

      run =
        run_fixture(ctx.workspace, %{
          connection_id: ctx.connection.id,
          status: :fetching,
          scope: %{"projects" => ["STRA"], "epics" => [], "closed_work" => "all"}
        })

      view = open_page(ctx, run)

      assert has_element?(view, "#scope-not-draft")
      assert has_element?(view, "#scope-saved-projects", "STRA")
      assert has_element?(view, "#scope-saved-closed-work", "All done work")
      refute has_element?(view, "#scope-closed-work-choice")
      refute has_element?(view, "#scope-counts-note")
      refute has_element?(view, "#save-scope")
      refute_received {:jira, _path}
    end

    test "a run not in draft refuses a scope change", ctx do
      stub_jira()
      view = open_page(ctx)
      choose(view, ["STRA"])

      {:ok, _fetching} = Kanban.Imports.Queries.transition_run(ctx.run, :fetching)

      view |> element("#scope-form") |> render_submit()

      assert render(view) =~ "can no longer change"
      assert has_element?(view, "#scope-not-draft")
      # The page shows the scope the run holds, not the refused choice.
      assert has_element?(view, "#scope-saved-projects", "No projects were chosen.")
      refute has_element?(view, "#scope-saved-projects", "STRA")
      # Nothing was saved, so no done-work choice is shown as if it had been.
      refute has_element?(view, "#scope-closed-work")
      assert Repo.get!(Run, ctx.run.id).scope == %{}
    end
  end

  describe "who can see it" do
    test "an admin demoted after the page opened is refused and sent to Imports", ctx do
      stub_jira()
      view = open_page(ctx)
      choose(view, ["STRA"])

      ctx.org_admin
      |> Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

      view |> element("#scope-form") |> render_submit()

      assert_redirect(view, ~p"/imports")
      assert Repo.get!(Run, ctx.run.id).scope == %{}
    end

    test "a member is redirected to Imports", ctx do
      assert {:error, {:redirect, %{to: "/imports"}}} =
               live(logged_in(ctx, ctx.member), path(ctx.run))
    end

    test "with the flag off the page redirects to the boards", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(logged_in(ctx, ctx.org_admin), path(ctx.run))
    end

    test "a bad, unknown or other workspace's run id redirects to Imports", ctx do
      other = org_workspace_fixture(ctx.organization, name: "Other")
      other_run = run_fixture(other, %{})
      conn = logged_in(ctx, ctx.org_admin)

      for id <- [
            "abc",
            "0",
            "-1",
            "99999999999999999999999",
            "#{ctx.run.id + 1_000}",
            other_run.id
          ] do
        assert {:error, {:redirect, %{to: "/imports", flash: flash}}} =
                 live(conn, "/imports/#{id}/scope")

        assert flash["error"] == "That import no longer exists."
      end
    end
  end

  describe "translations" do
    for {locale, title, recent} <- [
          {"de", "Auswahl für den Import", "In den letzten 90 Tagen erledigt"},
          {"ja", "インポートする内容を選択", "過去 90 日間に完了した作業"}
        ] do
      test "renders in #{locale} with a long project name and counts", ctx do
        stub_jira(%{"STRA" => @long_name, "STRB" => "Project B"})

        conn =
          ctx.conn
          |> log_in_user(ctx.org_admin)
          |> switch(ctx.workspace)
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})

        {:ok, view, _html} = live(conn, path(ctx.run))
        render_async(view)

        assert has_element?(view, "#import-scope-title", unquote(title))
        assert has_element?(view, "#scope-project-STRA", @long_name)
        refute has_element?(view, "#scope-project-STRA", "open issues")
        refute has_element?(view, "#scope-one-way-note", "open tab")
        assert has_element?(view, "#scope-closed-work-choice option[selected]", unquote(recent))
      end
    end
  end
end
