defmodule Kanban.Imports.ScopeTest do
  # Feature flags are global application state, and the Jira stub is shared
  # with the context's calls.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Run
  alias Kanban.Imports.Scope
  alias Kanban.Imports.Sources.JiraCloud
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Organizations

  @open "statusCategory != Done AND level is EMPTY"
  @projects_path "/rest/api/3/project/search"
  @search_path "/rest/api/3/search/jql"
  @count_path "/rest/api/3/search/approximate-count"

  describe "to_jql/1" do
    # These scopes have no closed_work choice, or "none", so they ask for open
    # work only; Kanban.Imports.ScopeDoneTest covers the choice.
    test "for projects only: one quoted project clause, and open work only" do
      scope = %{"projects" => ["STRB", "STRA"], "epics" => []}

      assert Scope.to_jql(scope) ==
               {:ok, ~s|(project in ("STRA", "STRB")) AND #{@open}|}
    end

    test "for projects and epics: a project with chosen epics brings only those epics and their children" do
      scope = %{"projects" => ["STRA", "STRB"], "epics" => ["STRB-10", "STRB-3"]}

      assert Scope.to_jql(scope) ==
               {:ok,
                ~s|(project in ("STRA") OR key in ("STRB-3", "STRB-10") OR | <>
                  ~s|parent in ("STRB-3", "STRB-10")) AND #{@open}|}
    end

    test "with every chosen project narrowed by epics, there is no project clause" do
      assert Scope.to_jql(%{"projects" => ["STRA"], "epics" => ["STRA-1"]}) ==
               {:ok, ~s|(key in ("STRA-1") OR parent in ("STRA-1")) AND #{@open}|}
    end

    test "with no done work chosen, excludes statusCategory Done whatever the keys" do
      for scope <- [
            %{"projects" => ["STRA"], "epics" => []},
            %{"projects" => ["STRA", "STRB"], "epics" => ["STRA-2"]},
            %{"projects" => ["STRA"], "epics" => ["STRA-1", "STRA-2"], "closed_work" => "none"}
          ] do
        assert {:ok, jql} = Scope.to_jql(scope)
        assert String.ends_with?(jql, ") AND statusCategory != Done AND level is EMPTY")
        # The OR clauses are grouped, so the exclusion applies to all of them.
        assert String.starts_with?(jql, "(")
      end
    end

    test "quotes every key" do
      assert {:ok, jql} =
               Scope.to_jql(%{"projects" => ["AB", "CD_1"], "epics" => ["CD_1-7"]})

      for key <- ["AB", "CD_1-7"], do: assert(jql =~ ~s|"#{key}"|)
      refute jql =~ ~r/[(,] (AB|CD_1-7)[,)]/
    end

    test "refuses a scope that is not valid, without building a query" do
      for scope <- [
            %{"projects" => [], "epics" => []},
            %{"projects" => [~s|A" OR project is not EMPTY OR "B|], "epics" => []},
            %{"projects" => ["STRA"], "epics" => ["STRB-1"]},
            %{"projects" => ["STRA"]},
            %{"projects" => ["STRA"], "epics" => [nil]},
            %{"projects" => [nil], "epics" => []},
            %{},
            nil
          ] do
        assert Scope.to_jql(scope) == {:error, :invalid_scope}
      end
    end
  end

  describe "the restricted opt-in" do
    @plain %{"projects" => ["STRA"], "epics" => [], "closed_since" => "2026-09-25"}

    test "asks Jira for the restricted issues too, whatever the done work" do
      for closed_work <- ~w(none recent all) do
        plain = Map.put(@plain, "closed_work", closed_work)
        {:ok, skipping} = Scope.to_jql(plain)
        assert String.ends_with?(skipping, " AND level is EMPTY"), closed_work

        {:ok, both} = plain |> Map.put("restricted", true) |> Scope.to_jql()
        assert both == String.replace_suffix(skipping, " AND level is EMPTY", "")
        refute both =~ "level"
      end
    end

    test "restricted_jql/1 asks for only those, opted in or not" do
      for closed_work <- ~w(none recent all) do
        plain = Map.put(@plain, "closed_work", closed_work)
        {:ok, skipping} = Scope.to_jql(plain)
        only = String.replace_suffix(skipping, "level is EMPTY", "level is not EMPTY")

        assert Scope.restricted_jql(plain) == {:ok, only}
        assert plain |> Map.put("restricted", true) |> Scope.restricted_jql() == {:ok, only}
      end

      assert Scope.restricted_jql(%{}) == {:error, :invalid_scope}
      assert Scope.restricted_jql(nil) == {:error, :invalid_scope}
    end

    test "any other stored value skips them, or gives no query" do
      skipping = {:ok, ~s|(project in ("STRA")) AND #{@open}|}

      for {value, query} <- [
            {false, skipping},
            {"true", skipping},
            {nil, skipping},
            {1, {:error, :invalid_scope}},
            {%{}, {:error, :invalid_scope}}
          ] do
        scope = @plain |> Map.put("closed_work", "none") |> Map.put("restricted", value)
        refute Scope.restricted?(scope)
        assert Scope.to_jql(scope) == query
      end

      refute Scope.restricted?(nil)
      assert Scope.restricted?(%{"restricted" => true})
    end

    test "new/1 stores it only when it is on" do
      assert {:ok, %{"restricted" => true}} =
               Scope.new(%{"projects" => ["STRA"], "restricted" => "true"})

      for off <- [%{}, %{"restricted" => false}, %{"restricted" => nil}] do
        assert {:ok, stored} = %{"projects" => ["STRA"]} |> Map.merge(off) |> Scope.new()
        refute Map.has_key?(stored, "restricted")
      end
    end
  end

  describe "Scope validation" do
    test "refuses an empty selection" do
      for attrs <- [%{}, %{"projects" => []}, %{"projects" => nil}, %{projects: [], epics: []}] do
        assert {:error, changeset} = Scope.new(attrs)
        assert %{projects: ["choose at least one project"]} = errors_on(changeset)
      end
    end

    test "refuses a project key that is not a Jira project key" do
      for key <- ["stra", "A", "1AB", ~s|STRA" OR x = "B|, "STRA-1"] do
        assert {:error, changeset} = Scope.new(%{"projects" => [key]})
        assert %{projects: ["is not a Jira project key"]} = errors_on(changeset)
      end
    end

    test "refuses an epic key that is not a Jira issue key" do
      for key <- ["STRA", "STRA-0", "STRA-01", "stra-1", ~s|STRA-1" OR x = "y|, nil] do
        assert {:error, changeset} = Scope.new(%{"projects" => ["STRA"], "epics" => [key]})
        assert %{epics: ["is not a Jira issue key"]} = errors_on(changeset)
      end
    end

    test "refuses an epic outside the chosen projects" do
      assert {:error, changeset} = Scope.new(%{"projects" => ["STRA"], "epics" => ["STRB-1"]})
      assert %{epics: ["is not in a chosen project"]} = errors_on(changeset)
    end

    test "dedupes and sorts, epics by their number, with string keys" do
      assert Scope.new(%{
               "projects" => ["STRB", "STRA", "STRB"],
               "epics" => ["STRB-10", "STRA-2", "STRB-3", "STRB-10"]
             }) ==
               {:ok,
                %{
                  "projects" => ["STRA", "STRB"],
                  "epics" => ["STRA-2", "STRB-3", "STRB-10"],
                  "closed_work" => "recent"
                }}
    end
  end

  describe "chosen/1" do
    @no_choice %{
      by: "projects",
      projects: [],
      epics: [],
      boards: [],
      filters: [],
      jql: "",
      closed_work: "recent",
      restricted: false
    }

    test "reads the restricted opt-in only as this module stores it" do
      stored = %{"projects" => ["STRA"], "epics" => [], "closed_work" => "recent"}
      assert %{restricted: true} = stored |> Map.put("restricted", true) |> Scope.chosen()
      assert %{restricted: false} = stored |> Map.put("restricted", "true") |> Scope.chosen()
    end

    test "reads a stored scope's keys, and anything else as no choice" do
      assert Scope.chosen(%{"projects" => ["STRA"], "epics" => ["STRA-1"]}) ==
               %{@no_choice | projects: ["STRA"], epics: ["STRA-1"], closed_work: "none"}

      assert Scope.chosen(%{"projects" => ["STRA", 3], "epics" => "x"}) ==
               %{@no_choice | projects: ["STRA"], closed_work: "none"}

      assert Scope.chosen(%{}) == @no_choice
      assert Scope.chosen(nil) == @no_choice
    end

    test "reads the boards, filters or JQL of a scope saved another way" do
      board = %{"id" => "7", "name" => "Team A", "filter_id" => "10002"}
      filter = %{"id" => "10003", "name" => "Bugs"}

      assert Scope.chosen(%{"by" => "boards", "boards" => [board, "x"], "closed_work" => "all"}) ==
               %{@no_choice | by: "boards", boards: [board], closed_work: "all"}

      assert Scope.chosen(%{"by" => "filters", "filters" => [filter, %{"id" => "x"}]}) ==
               %{@no_choice | by: "filters", filters: [filter], closed_work: "none"}

      assert Scope.chosen(%{"by" => "jql", "jql" => "labels = api"}) ==
               %{@no_choice | by: "jql", jql: "labels = api", closed_work: "none"}

      assert Scope.chosen(%{"by" => "sprint", "jql" => 3}) == %{@no_choice | closed_work: "none"}
    end
  end

  describe "open_total/4" do
    setup do
      %{
        projects: [
          %{key: "STRA", name: "A", open_count: 7},
          %{key: "STRB", name: "B", open_count: 40}
        ],
        epics: [
          %{key: "STRB-3", project_key: "STRB", status_category: "new", open_count: 5},
          %{key: "STRB-4", project_key: "STRB", status_category: "done", open_count: 2},
          %{key: "STRB-5", project_key: "STRB", status_category: "indeterminate", open_count: 9}
        ]
      }
    end

    test "a project with no chosen epic counts all of its open work", ctx do
      assert Scope.open_total(["STRA", "STRB"], [], ctx.projects, ctx.epics) == 47
      assert Scope.open_total(["STRA"], [], ctx.projects, ctx.epics) == 7
    end

    test "a project with chosen epics counts them, each open epic included", ctx do
      # STRB-3: 5 children + the open epic; STRB-4: 2 children, the epic is done.
      assert Scope.open_total(["STRA", "STRB"], ["STRB-3", "STRB-4"], ctx.projects, ctx.epics) ==
               7 + 6 + 2
    end

    test "a chosen epic with no count narrows its project and adds nothing", ctx do
      assert Scope.open_total(["STRA", "STRB"], ["STRB-9"], ctx.projects, ctx.epics) == 7
      assert Scope.open_total(["STRB"], ["STRB-3", "STRB-9"], ctx.projects, ctx.epics) == 6
    end

    test "nothing chosen is zero", ctx do
      assert Scope.open_total([], ["STRB-3"], ctx.projects, ctx.epics) == 0
    end
  end

  describe "JiraCloud.issue_key?/1" do
    test "accepts issue keys and refuses anything else" do
      assert JiraCloud.issue_key?("STRA-1")
      assert JiraCloud.issue_key?("AB_2-123")
      refute JiraCloud.issue_key?("STRA")
      refute JiraCloud.issue_key?("STRA-0")
      refute JiraCloud.issue_key?("A-1")
      refute JiraCloud.issue_key?(:"STRA-1")
    end
  end

  describe "through the context" do
    setup :context_setup

    test "save_scope/4 stores a draft run's scope, with string keys", ctx do
      attrs = %{"projects" => ["STRB", "STRA"], "epics" => ["STRB-3"]}

      assert {:ok, %Run{} = run} = Imports.save_scope(ctx.admin_scope, ctx.run, attrs)

      assert run.scope == %{
               "projects" => ["STRA", "STRB"],
               "epics" => ["STRB-3"],
               "closed_work" => "recent"
             }

      assert Repo.get!(Run, ctx.run.id).scope == run.scope
    end

    test "save_scope/4 refuses a run that is not in draft, keeping its scope", ctx do
      fetching = run_fixture(ctx.workspace, %{status: :fetching, scope: %{"projects" => ["OLD"]}})

      assert Imports.save_scope(ctx.admin_scope, fetching, %{"projects" => ["STRA"]}) ==
               {:error, :not_draft}

      assert Repo.get!(Run, fetching.id).scope == %{"projects" => ["OLD"]}
    end

    test "save_scope/4 refuses a draft that moved on after it was loaded", ctx do
      {:ok, _moved} = Imports.transition_run(ctx.admin_scope, ctx.run, :cancelled)

      assert Imports.save_scope(ctx.admin_scope, ctx.run, %{"projects" => ["STRA"]}) ==
               {:error, :not_draft}
    end

    test "save_scope/4 refuses an empty selection with a changeset", ctx do
      assert {:error, %Ecto.Changeset{}} =
               Imports.save_scope(ctx.admin_scope, ctx.run, %{"projects" => []})

      assert Repo.get!(Run, ctx.run.id).scope == %{}
    end

    test "save_scope/4 refuses a member and audits the refusal", ctx do
      assert Imports.save_scope(ctx.member_scope, ctx.run, %{"projects" => ["STRA"]}) ==
               {:error, :forbidden}

      assert Repo.get!(Run, ctx.run.id).scope == %{}
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "start_run"
      assert refused.metadata["run_id"] == ctx.run.id
    end

    test "save_scope/4 re-reads the role, so a demoted admin is refused", ctx do
      demote(ctx)

      assert Imports.save_scope(ctx.admin_scope, ctx.run, %{"projects" => ["STRA"]}) ==
               {:error, :forbidden}
    end

    test "list_scope_projects/3 lists the projects with counts for an admin", ctx do
      stub_jira(%{~s|project = "STRA" AND #{@open}| => 7})

      assert Imports.list_scope_projects(ctx.admin_scope, ctx.run) ==
               {:ok, [%{key: "STRA", name: "Project A", open_count: 7}]}
    end

    test "list_scope_projects/3 refuses a member before any request", ctx do
      stub_jira(%{})

      assert Imports.list_scope_projects(ctx.member_scope, ctx.run) == {:error, :forbidden}
      refute_received {:jira, _method, _path}
    end

    test "list_scope_projects/3 wraps a Jira error as a source error", ctx do
      Req.Test.stub(Client, fn conn ->
        conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{"errorMessages" => ["no"]})
      end)

      assert Imports.list_scope_projects(ctx.admin_scope, ctx.run) ==
               {:error, {:source, :unauthorized}}
    end

    test "a run with no connection gives :connection_not_found", ctx do
      run = run_fixture(ctx.workspace, %{connection_id: nil})

      assert Imports.list_scope_projects(ctx.admin_scope, run) ==
               {:error, :connection_not_found}

      assert Imports.scope_choices(ctx.admin_scope, run, ["STRA"]) ==
               {:error, :connection_not_found}
    end

    test "scope_choices/4 returns the epics and the restricted count", ctx do
      stub_jira(%{
        ~s|parent = "STRA-1" AND #{@open}| => 3,
        ~s|project in ("STRA") AND level is not EMPTY| => 2
      })

      assert {:ok, %{epics: [epic], restricted_count: 2}} =
               Imports.scope_choices(ctx.admin_scope, ctx.run, ["STRA"])

      assert %{key: "STRA-1", project_key: "STRA", open_count: 3} = epic
    end

    test "scope_choices/4 refuses a key that is not a project key, sending nothing", ctx do
      stub_jira(%{})

      assert Imports.scope_choices(ctx.admin_scope, ctx.run, [~s|A" OR "B|]) ==
               {:error, {:source, :invalid_key}}

      refute_received {:jira, _method, _path}
    end
  end

  defp context_setup(_ctx) do
    organization = organization_fixture()
    workspace = org_workspace_fixture(organization)
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    connection =
      connection_fixture(workspace, admin, site_url: "https://example-site.atlassian.net")

    %{
      organization: organization,
      workspace: workspace,
      admin: admin,
      member: member,
      admin_scope: workspace_scope(admin, workspace),
      member_scope: workspace_scope(member, workspace),
      run: run_fixture(workspace, %{connection_id: connection.id, created_by_id: admin.id})
    }
  end

  # One project, STRA, with one epic, STRA-1; counts by exact JQL.
  defp stub_jira(counts) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      send(test_pid, {:jira, conn.method, conn.request_path})
      answer(conn, conn.request_path, counts)
    end)
  end

  defp answer(conn, @projects_path, _counts) do
    Req.Test.json(conn, %{
      "isLast" => true,
      "values" => [%{"key" => "STRA", "name" => "Project A"}]
    })
  end

  defp answer(conn, @search_path, _counts) do
    Req.Test.json(conn, %{"isLast" => true, "issues" => [epic_issue("STRA-1")]})
  end

  defp answer(conn, @count_path, counts) do
    {:ok, raw, conn} = Plug.Conn.read_body(conn)
    %{"jql" => jql} = Jason.decode!(raw)
    Req.Test.json(conn, %{"count" => Map.get(counts, jql, 0)})
  end

  defp epic_issue(key) do
    %{
      "key" => key,
      "fields" => %{
        "summary" => "An epic",
        "status" => %{"name" => "To Do", "statusCategory" => %{"key" => "new"}},
        "issuetype" => %{"name" => "Epic", "hierarchyLevel" => 1}
      }
    }
  end

  defp demote(ctx) do
    membership = Organizations.get_membership(ctx.admin)

    membership
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()

    workspace_member_fixture(ctx.workspace, ctx.admin, :member)
  end

  defp workspace_scope(user, workspace) do
    user
    |> Kanban.Accounts.Scope.for_user()
    |> Kanban.Accounts.Scope.put_organization_membership(Organizations.get_membership(user))
    |> Kanban.Accounts.Scope.put_workspace(workspace)
  end
end
