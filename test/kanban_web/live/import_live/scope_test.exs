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
    ~s|project in ("STRA", "STRB") AND level is not EMPTY| => 4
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

  # Two projects, STRA and STRB, each with one epic; counts by exact JQL.
  defp stub_jira(names \\ %{"STRA" => "Project A", "STRB" => "Project B"}) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      send(test_pid, {:jira, conn.request_path})
      answer(conn, conn.request_path, names)
    end)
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
      assert has_element?(view, "#scope-later-note")
      assert has_element?(view, "#scope-total", "About 0 open issues chosen")

      choose(view, ["STRB"])

      assert has_element?(view, "#scope-epic-STRB-3", "5 open issues")
      refute has_element?(view, "#scope-epic-STRA-1")
      assert has_element?(view, "#scope-restricted", "3 restricted issues")
      assert has_element?(view, "#scope-total", "About 40 open issues chosen")

      choose(view, ["STRB"], ["STRB-3"])
      # The epic's 5 open children and the open epic itself.
      assert has_element?(view, "#scope-total", "About 6 open issues chosen")

      view |> element("#scope-form") |> render_submit()

      assert render(view) =~ "Scope saved."

      assert Repo.get!(Run, ctx.run.id).scope ==
               %{"projects" => ["STRB"], "epics" => ["STRB-3"]}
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
               %{"projects" => ["STRB"], "epics" => ["STRB-3"]}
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
      assert run.scope == %{"projects" => ["STRB"], "epics" => []}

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

  describe "the draft state" do
    test "a run not in draft shows the note, asks Jira nothing and offers no save", ctx do
      stub_jira()

      run =
        run_fixture(ctx.workspace, %{
          connection_id: ctx.connection.id,
          status: :fetching,
          scope: %{"projects" => ["STRA"], "epics" => []}
        })

      view = open_page(ctx, run)

      assert has_element?(view, "#scope-not-draft")
      assert has_element?(view, "#scope-saved-projects", "STRA")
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
    for {locale, title} <- [{"de", "Auswahl für den Import"}, {"ja", "インポートする内容を選択"}] do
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
        refute has_element?(view, "#scope-later-note", "This release imports open work only")
      end
    end
  end
end
