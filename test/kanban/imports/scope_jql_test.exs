defmodule Kanban.Imports.ScopeJqlTest do
  # Feature flags and the issue limit are global application state.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.JiraStub, only: [requests: 0, stub: 1]
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Run
  alias Kanban.Imports.Scope
  alias Kanban.Imports.Scoping
  alias Kanban.JiraFixtures
  alias Kanban.Organizations

  @parse_path "/rest/api/3/jql/parse"
  @count_path "/rest/api/3/search/approximate-count"
  @configuration_path "/rest/agile/1.0/board/7/configuration"
  @parsed %{"structure" => %{"where" => %{"clauses" => []}}, "errors" => []}

  @rules %{
    "none" => "statusCategory != Done AND level is EMPTY",
    "recent" =>
      ~s|(statusCategory != Done OR resolved >= "2026-09-25" OR | <>
        ~s|(resolved is EMPTY AND statusCategoryChangedDate >= "2026-09-25")) AND level is EMPTY|,
    "all" => "level is EMPTY"
  }

  # What a run would send, its window fixed at 2026-12-24.
  defp query(attrs) do
    {:ok, stored} = Scope.new(attrs)
    {:ok, jql} = stored |> Scope.freeze(~U[2026-12-24 15:00:00Z]) |> Scope.to_jql()
    jql
  end

  describe "the query" do
    test "Typed JQL wrapped" do
      for {choice, rules} <- @rules do
        attrs = %{by: "jql", jql: "project = STRA OR labels = api", closed_work: choice}
        assert query(attrs) == "(project = STRA OR labels = api) AND #{rules}"
      end
    end

    test "typed JQL loses its ORDER BY, and is stored without the other ways' choices" do
      assert Scope.new(%{
               "by" => "jql",
               "jql" => " labels = api ORDER BY Rank ",
               "projects" => ["STRA"],
               "closed_work" => "all"
             }) == {:ok, %{"by" => "jql", "jql" => "labels = api", "closed_work" => "all"}}
    end

    test "typed JQL that would leave its parentheses is refused, saved or not" do
      for escaping <- [
            "project = A) OR (project = B",
            "project = A) OR project = B OR (project = C",
            ~s|summary ~ "x|,
            "summary ~ 'x",
            "a = b\\",
            "(a = b",
            ""
          ] do
        assert {:error, changeset} = Scope.new(%{"by" => "jql", "jql" => escaping})
        assert Keyword.has_key?(changeset.errors, :jql), escaping

        stored = %{"by" => "jql", "jql" => escaping, "closed_work" => "all"}
        assert Scope.to_jql(stored) == {:error, :invalid_scope}, escaping
      end
    end

    test "Board scope uses its filter" do
      boards = [
        %{id: "8", name: "Team B", filter_id: "10003", open_count: 4},
        %{id: "7", name: "Team A", filter_id: "10002", open_count: 3},
        %{id: "9", name: "Team A again", filter_id: "10002", open_count: 3}
      ]

      attrs = %{by: "boards", boards: boards, closed_work: "none"}

      assert Scope.new(attrs) ==
               {:ok,
                %{
                  "by" => "boards",
                  "boards" => [
                    %{"id" => "7", "name" => "Team A", "filter_id" => "10002"},
                    %{"id" => "8", "name" => "Team B", "filter_id" => "10003"},
                    %{"id" => "9", "name" => "Team A again", "filter_id" => "10002"}
                  ],
                  "closed_work" => "none"
                }}

      # The filters' ids, not quoted and each once, and never the boards'.
      assert query(attrs) == "(filter in (10002, 10003)) AND #{@rules["none"]}"
    end

    test "chosen filters are named by their ids" do
      filters = [%{id: "10010", name: "Bugs"}, %{id: "10002", name: "Mine"}]

      for {choice, rules} <- @rules do
        assert query(%{by: "filters", filters: filters, closed_work: choice}) ==
                 "(filter in (10002, 10010)) AND #{rules}"
      end
    end

    test "a board or filter without a numeric id, or none at all, is refused" do
      board = %{"id" => "7", "name" => "Team A", "filter_id" => "10002"}

      for {by, chosen} <- [
            {"boards", []},
            {"boards", nil},
            {"boards", [%{board | "filter_id" => "1) OR (project = X"}]},
            {"boards", [%{board | "filter_id" => 10_002}]},
            {"boards", [board, Map.delete(board, "filter_id")]},
            {"filters", []},
            {"filters", [%{"id" => "0", "name" => "x"}]},
            {"filters", [%{"id" => "1\n", "name" => "x"}]},
            {"filters", [%{"id" => "1"}]}
          ] do
        attrs = %{"by" => by, by => chosen, "closed_work" => "all"}

        assert {:error, changeset} = Scope.new(attrs)
        assert Keyword.has_key?(changeset.errors, String.to_existing_atom(by)), inspect(attrs)
        assert Scope.to_jql(attrs) == {:error, :invalid_scope}, inspect(attrs)
      end
    end

    test "a way to choose that is not one is refused" do
      for by <- ["sprint", "", nil] do
        assert {:error, changeset} = Scope.new(%{"by" => by, "projects" => ["STRA"]})
        assert Keyword.has_key?(changeset.errors, :by), inspect(by)

        assert Scope.to_jql(%{"by" => by, "projects" => ["STRA"], "epics" => []}) ==
                 {:error, :invalid_scope}
      end

      assert Scope.ways() == ~w(projects boards filters jql)
    end

    test "a name is kept short and on one line" do
      name = "a\nb" <> String.duplicate("x", 300)

      assert {:ok, %{"filters" => [%{"name" => "a bx" <> _rest = kept}]}} =
               Scope.new(%{by: "filters", filters: [%{id: "1", name: name}]})

      assert String.length(kept) == 255
    end
  end

  describe "save_scope/4" do
    setup :context_setup

    test "saves typed JQL once Jira can read it and count it", ctx do
      stub_jira(%{})

      attrs = %{by: "jql", jql: "labels = api ORDER BY key", closed_work: "none"}
      assert {:ok, run} = Imports.save_scope(ctx.scope, ctx.run, attrs)

      stored = %{"by" => "jql", "jql" => "labels = api", "closed_work" => "none"}
      assert run.scope == stored
      assert Repo.get!(Run, ctx.run.id).scope == stored

      assert [
               {"POST", @parse_path, %{"queries" => ["labels = api", _as_typed]}},
               {"POST", @count_path,
                %{
                  "jql" => "(labels = api) AND statusCategory != Done AND level is EMPTY"
                }}
             ] = requests()
    end

    test "Invalid JQL refused", ctx do
      message = "Error in the JQL Query: Expecting operator but got 'api'."
      stub_jira(%{@parse_path => %{"queries" => [%{"errors" => [message]}]}})

      assert Imports.save_scope(ctx.scope, ctx.run, %{by: "jql", jql: "labels api"}) ==
               {:error, {:jql, {:refused, [message]}}}

      assert Repo.get!(Run, ctx.run.id).scope == %{}
      # The query is never run.
      assert [{"POST", @parse_path, _queries}] = requests()
    end

    test "refuses a query Jira can read but will not run, with its warnings", ctx do
      warning = "The value 'NOPE' does not exist for the field 'project'."

      stub_jira(%{
        @parse_path => %{"queries" => [Map.put(@parsed, "warnings", [warning])]},
        @count_path => {400, %{"errorMessages" => ["no"]}}
      })

      assert Imports.save_scope(ctx.scope, ctx.run, %{by: "jql", jql: "project = NOPE"}) ==
               {:error, {:jql, {:refused, [warning]}}}

      assert Repo.get!(Run, ctx.run.id).scope == %{}
    end

    # As if Jira's parser took what Kanban.Imports.Jql.closed?/1 does not.
    test "refuses text that would leave its parentheses even if Jira accepts it", ctx do
      stub_jira(%{})

      assert Imports.save_scope(ctx.scope, ctx.run, %{by: "jql", jql: "a = 1) OR (b = 2"}) ==
               {:error, {:jql, {:refused, []}}}

      assert Repo.get!(Run, ctx.run.id).scope == %{}
      assert [{"POST", @parse_path, _queries}] = requests()
    end

    test "text that is no condition is refused before any request", ctx do
      stub_jira(%{})

      assert Imports.save_scope(ctx.scope, ctx.run, %{"by" => "jql", "jql" => " "}) ==
               {:error, {:jql, :blank}}

      assert requests() == []
    end

    test "a Jira error saves nothing", ctx do
      stub_jira(%{@parse_path => {401, %{}}})

      assert Imports.save_scope(ctx.scope, ctx.run, %{by: "jql", jql: "a = b"}) ==
               {:error, {:source, :unauthorized}}

      assert Repo.get!(Run, ctx.run.id).scope == %{}
    end

    test "saves boards and filters without asking Jira", ctx do
      stub_jira(%{})
      board = %{id: "7", name: "Team A", filter_id: "10002"}

      assert {:ok, %Run{scope: %{"by" => "boards", "boards" => [%{"filter_id" => "10002"}]}}} =
               Imports.save_scope(ctx.scope, ctx.run, %{by: "boards", boards: [board]})

      assert {:ok, %Run{scope: %{"by" => "filters", "filters" => [%{"id" => "10002"}]}}} =
               Imports.save_scope(ctx.scope, ctx.run, %{
                 by: "filters",
                 filters: [%{id: "10002", name: "Mine"}]
               })

      assert requests() == []
    end

    test "refuses a member before Jira is asked, and one demoted while it answers", ctx do
      stub_jira(%{})
      attrs = %{by: "jql", jql: "a = b"}

      assert Imports.save_scope(ctx.member_scope, ctx.run, attrs) == {:error, :forbidden}
      assert requests() == []

      stub(fn _method, path, _payload ->
        if path == @count_path, do: demote(ctx)
        answer(path)
      end)

      assert Imports.save_scope(ctx.scope, ctx.run, attrs) == {:error, :forbidden}
      assert Repo.get!(Run, ctx.run.id).scope == %{}
    end

    test "typed JQL needs the run's connection and a draft", ctx do
      stub_jira(%{})
      attrs = %{by: "jql", jql: "a = b"}

      assert Imports.save_scope(ctx.scope, run_fixture(ctx.workspace, %{}), attrs) ==
               {:error, :connection_not_found}

      fetching =
        run_fixture(ctx.workspace, %{connection_id: ctx.run.connection_id, status: :fetching})

      assert Imports.save_scope(ctx.scope, fetching, attrs) == {:error, :not_draft}
    end
  end

  describe "scope_total/4" do
    setup :context_setup

    test "counts each way's own query, and gives the limit", ctx do
      stub_jira(%{
        @configuration_path => %{"filter" => %{"id" => "10002"}},
        @count_path => %{"count" => 41}
      })

      for {attrs, choice} <- [
            {%{projects: ["STRA"]}, ~s|project in ("STRA")|},
            {%{by: "boards", boards: [%{id: "7", name: "A", filter_id: "10002"}]},
             "filter in (10002)"},
            {%{by: "filters", filters: [%{id: "10003", name: "B"}]}, "filter in (10003)"},
            {%{by: "jql", jql: "labels = api"}, "labels = api"}
          ] do
        assert Imports.scope_total(ctx.scope, ctx.run, Map.put(attrs, :closed_work, "all")) ==
                 {:ok, %{count: 41, limit: 20_000, warnings: []}}

        assert {"POST", @count_path, %{"jql" => jql}} = List.last(requests())
        assert jql == "(#{choice}) AND level is EMPTY"
      end

      assert Repo.get!(Run, ctx.run.id).scope == %{}
    end

    test "a board that shows another filter than the chosen one is not counted", ctx do
      attrs = %{by: "boards", boards: [%{id: "7", name: "A", filter_id: "10002"}]}

      for {answer, error} <- [
            {%{"filter" => %{"id" => "10003"}}, :boards_changed},
            {{401, %{}}, {:source, :unauthorized}}
          ] do
        stub_jira(%{@configuration_path => answer})
        assert Imports.scope_total(ctx.scope, ctx.run, attrs) == {:error, error}
        assert [{"GET", @configuration_path, _params}] = requests()
      end
    end

    test "gives what Jira warned about a query it counts", ctx do
      warned = Map.put(@parsed, "warnings", ["The value 'x' does not exist."])
      stub_jira(%{@parse_path => %{"queries" => [warned]}, @count_path => %{"count" => 0}})
      attrs = %{by: "jql", jql: "labels = x", closed_work: "all"}

      assert {:ok, %{count: 0, warnings: ["The value 'x' does not exist."]}} =
               Imports.scope_total(ctx.scope, ctx.run, attrs)
    end

    test "gives the reason a choice cannot be counted", ctx do
      stub_jira(%{@count_path => {400, %{"errorMessages" => ["no"]}}})
      filters = %{by: "filters", filters: [%{id: "10003", name: "Deleted"}]}

      assert Imports.scope_total(ctx.scope, ctx.run, filters) == {:error, {:source, :invalid_jql}}

      assert Imports.scope_total(ctx.scope, ctx.run, %{by: "jql", jql: "a = b"}) ==
               {:error, {:jql, {:refused, []}}}

      assert {:error, %Ecto.Changeset{}} = Imports.scope_total(ctx.scope, ctx.run, %{})
      assert Imports.scope_total(ctx.member_scope, ctx.run, filters) == {:error, :forbidden}
    end
  end

  describe "the lists" do
    setup :context_setup

    test "list_scope_boards/3 and list_scope_filters/3 read them with the run's connection",
         ctx do
      stub_jira(%{
        "/rest/agile/1.0/board" => JiraFixtures.load!("board_list"),
        "/rest/agile/1.0/board/3/configuration" => JiraFixtures.load!("board_configuration"),
        "/rest/api/3/filter/10002" => JiraFixtures.load!("filter"),
        "/rest/api/3/filter/search" => %{
          "isLast" => true,
          "values" => [JiraFixtures.load!("filter")]
        },
        @count_path => %{"count" => 5}
      })

      assert {:ok, %{boards: [%{id: "3", filter_id: "10002", open_count: 5}], skipped: []}} =
               Imports.list_scope_boards(ctx.scope, ctx.run)

      assert {:ok, %{filters: [%{id: "10002", open_count: 5}], skipped: []}} =
               Imports.list_scope_filters(ctx.scope, ctx.run)
    end

    test "a member is refused before any request, and a run needs a connection", ctx do
      stub_jira(%{})
      no_connection = run_fixture(ctx.workspace, %{})

      for list <- [&Imports.list_scope_boards/2, &Imports.list_scope_filters/2] do
        assert list.(ctx.member_scope, ctx.run) == {:error, :forbidden}
        assert list.(ctx.scope, no_connection) == {:error, :connection_not_found}
      end

      assert requests() == []
    end
  end

  describe "max_issues/0" do
    test "is 20,000 unless the config says otherwise" do
      assert Scoping.max_issues() == 20_000

      before = Application.get_env(:kanban, Imports, [])
      on_exit(fn -> Application.put_env(:kanban, Imports, before) end)
      Application.put_env(:kanban, Imports, Keyword.put(before, :max_issues, 7))

      assert Scoping.max_issues() == 7
    end
  end

  # Jira reads and runs any query, unless `overrides` maps its path to another
  # answer.
  defp stub_jira(overrides) do
    stub(fn _method, path, payload ->
      Map.get_lazy(overrides, path, fn -> answer(path, payload) end)
    end)
  end

  defp answer(path, payload \\ %{"queries" => [""]})

  defp answer(@parse_path, %{"queries" => queries}),
    do: %{"queries" => Enum.map(queries, fn _query -> @parsed end)}

  defp answer(@count_path, _payload), do: %{"count" => 3}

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
      workspace: workspace,
      admin: admin,
      scope: workspace_scope(admin, workspace),
      member_scope: workspace_scope(member, workspace),
      run: run_fixture(workspace, %{connection_id: connection.id, created_by_id: admin.id})
    }
  end

  defp demote(ctx) do
    ctx.admin
    |> Organizations.get_membership()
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
