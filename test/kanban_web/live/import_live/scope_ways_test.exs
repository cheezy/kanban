defmodule KanbanWeb.ImportLive.ScopeWaysTest do
  @moduledoc """
  The Scope page's tabs for boards, filters and JQL, and the count of what is
  chosen. `KanbanWeb.ImportLive.ScopeTest` covers projects and epics.
  """
  # Feature flags and the issue limit are global application state.
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.FeatureFlags
  alias Kanban.Imports.Run
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Repo

  @parse_path "/rest/api/3/jql/parse"
  @count_path "/rest/api/3/search/approximate-count"
  @boards_path "/rest/agile/1.0/board"
  @filters_path "/rest/api/3/filter/search"
  @open "statusCategory != Done AND level is EMPTY"
  @message "Error in the JQL Query: <b>'api'</b> is not a field."

  setup %{conn: conn} do
    organization = organization_fixture()
    org_admin = user_fixture()
    organization_member_fixture(organization, org_admin, :org_admin)
    workspace = org_workspace_fixture(organization, name: "Platform")
    :ok = FeatureFlags.enable_for_user(:jira_import, org_admin)

    connection =
      connection_fixture(workspace, org_admin, site_url: "https://example-site.atlassian.net")

    %{
      conn:
        conn
        |> log_in_user(org_admin)
        |> post(~p"/workspace/switch", %{"workspace_id" => workspace.id})
        |> recycle(),
      workspace: workspace,
      connection: connection,
      run: run_fixture(workspace, %{connection_id: connection.id, created_by_id: org_admin.id})
    }
  end

  defp open_page(ctx, run \\ nil) do
    {:ok, view, _html} = live(ctx.conn, ~p"/imports/#{(run || ctx.run).id}/scope")
    settle(view)
    view
  end

  defp settle(view) do
    # A list, then the count of what was chosen in it.
    render_async(view)
    render_async(view)
  end

  # Waits for `selector` while another load is still held, which settle/1 would
  # wait for too.
  defp shown(view, selector, tries \\ 200) do
    cond do
      has_element?(view, selector) ->
        :ok

      tries == 0 ->
        flunk("#{selector} did not appear")

      true ->
        receive do
        after
          10 -> shown(view, selector, tries - 1)
        end
    end
  end

  # Clicks a tab, which sends the whole form as it is.
  defp open_tab(view, way) do
    view |> form("#scope-form", %{"scope" => %{"by" => way}}) |> render_change()
    settle(view)
  end

  defp change(view, scope) do
    view |> form("#scope-form", %{"scope" => scope}) |> render_change()
    settle(view)
  end

  defp submit(view, intent) do
    view |> form("#scope-form") |> render_submit(%{"intent" => intent})
    settle(view)
  end

  defp stored(ctx), do: Repo.get!(Run, ctx.run.id)

  # Two boards on filters 10002 and 10003, a third that cannot be used, and
  # the same two filters; any query can be read and counts 3 issues. `overrides`
  # maps a path to `fn body -> answer end` or an answer, and a path in `held`
  # waits: the test receives {:held, path, pid} and sends that pid :answer.
  defp stub_jira(overrides \\ %{}, held \\ []) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      path = conn.request_path
      {:ok, raw, conn} = Plug.Conn.read_body(conn)
      body = if raw == "", do: nil, else: Jason.decode!(raw)
      send(test_pid, {:jira, path, body, conn.req_headers})
      if path in held, do: hold(test_pid, path)

      overrides |> Map.get(path, &answer(path, &1)) |> respond(conn, body)
    end)
  end

  defp respond(fun, conn, body) when is_function(fun), do: body |> fun.() |> respond(conn, body)

  defp respond({status, json}, conn, _body),
    do: conn |> Plug.Conn.put_status(status) |> Req.Test.json(json)

  defp respond(json, conn, _body), do: Req.Test.json(conn, json)

  defp hold(test_pid, path) do
    send(test_pid, {:held, path, self()})

    receive do
      :answer -> :ok
    after
      5_000 -> :ok
    end
  end

  defp answer("/rest/api/3/project/search", _body),
    do: %{"isLast" => true, "values" => [%{"key" => "STRA", "name" => "Project A"}]}

  defp answer("/rest/api/3/search/jql", _body), do: %{"isLast" => true, "issues" => []}
  defp answer(@boards_path, _body), do: page([board(7, "Team A"), board(8, "B"), board(9, "Old")])

  defp answer(@boards_path <> "/9/configuration", _body), do: {403, %{}}

  defp answer(@boards_path <> "/" <> rest, _body) do
    [id, "configuration"] = String.split(rest, "/")
    %{"id" => id, "filter" => %{"id" => filter_of(id)}}
  end

  defp answer(@filters_path, _body), do: page([filter("10002"), filter("10003")])
  defp answer("/rest/api/3/filter/" <> id, _body), do: filter(id)

  defp answer(@parse_path, %{"queries" => queries}),
    do: %{"queries" => Enum.map(queries, fn _query -> %{"structure" => %{"where" => %{}}} end)}

  defp answer(@count_path, _body), do: %{"count" => 3}

  defp page(values), do: %{"isLast" => true, "values" => values}
  defp board(id, name), do: %{"id" => id, "name" => name, "type" => "scrum"}
  defp filter(id), do: %{"id" => id, "name" => "Filter #{id}", "jql" => "project = STRA"}
  defp filter_of("7"), do: "10002"
  defp filter_of("8"), do: "10003"

  # The process waiting to answer the count of the query that starts so.
  defp held_count(start) do
    assert_receive {:jira, @count_path, %{"jql" => jql}, _headers}, 1_000
    assert_receive {:held, @count_path, pid}, 1_000

    if String.starts_with?(jql, start) do
      pid
    else
      send(pid, :answer)
      held_count(start)
    end
  end

  # Saves a scope as another window of the same run would.
  defp save_elsewhere(ctx, scope),
    do: ctx.run |> Ecto.Changeset.change(scope: scope) |> Repo.update!()

  # The bodies sent to `path` and not yet collected, in order.
  defp sent_to(path, acc \\ []) do
    receive do
      {:jira, ^path, body, _headers} -> sent_to(path, [body | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp put_limit(limit) do
    before = Application.get_env(:kanban, Kanban.Imports, [])
    on_exit(fn -> Application.put_env(:kanban, Kanban.Imports, before) end)
    Application.put_env(:kanban, Kanban.Imports, Keyword.put(before, :max_issues, limit))
  end

  defp saved_jql_run(ctx, status) do
    run_fixture(ctx.workspace, %{
      connection_id: ctx.connection.id,
      status: status,
      scope: %{"by" => "jql", "jql" => "labels = api", "closed_work" => "all"}
    })
  end

  describe "the tabs" do
    test "one tab is open at a time, and each list loads once, when first opened", ctx do
      stub_jira()
      view = open_page(ctx)

      assert has_element?(view, "#scope-way-projects input[checked]")
      refute has_element?(view, "#scope-projects[hidden]")
      for way <- ~w(boards filters jql), do: assert(has_element?(view, "#scope-#{way}[hidden]"))
      assert sent_to(@boards_path) == []

      open_tab(view, "boards")
      refute has_element?(view, "#scope-boards[hidden]")
      assert has_element?(view, "#scope-projects[hidden]")
      refute has_element?(view, "#scope-total")

      open_tab(view, "filters")
      open_tab(view, "boards")
      assert [_once] = sent_to(@boards_path)
      assert [_once] = sent_to(@filters_path)
    end

    test "what a closed tab holds is kept, and only the open one is saved", ctx do
      stub_jira()
      view = open_page(ctx)
      change(view, %{"projects" => ["", "STRA"]})
      open_tab(view, "boards")
      change(view, %{"boards" => ["7"]})
      submit(view, "save")

      assert stored(ctx).scope == %{
               "by" => "boards",
               "boards" => [%{"id" => "7", "name" => "Team A", "filter_id" => "10002"}],
               "closed_work" => "recent"
             }

      open_tab(view, "projects")
      assert has_element?(view, "#scope-project-STRA input[checked]")
      submit(view, "save")
      assert %{"projects" => ["STRA"]} = stored(ctx).scope
      refute Map.has_key?(stored(ctx).scope, "by")
    end
  end

  describe "boards and filters" do
    test "boards are listed with their counts, and those that cannot be used with the reason",
         ctx do
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "boards")

      assert has_element?(view, "#scope-boards-7", "Team A")
      assert has_element?(view, "#scope-boards-7 .scope-count", "3 open issues")
      refute has_element?(view, "#scope-boards-9")
      assert has_element?(view, "#scope-boards-skipped-9", "Old")
      assert has_element?(view, "#scope-boards-skipped-9", "cannot open the board")
      assert has_element?(view, "#save-scope[disabled]")
    end

    test "a filter is saved with the name Jira gave it, not one the browser sent", ctx do
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "filters")

      render_hook(view, "save", %{
        "scope" => %{
          "by" => "filters",
          "filters" => ["10003", "666", "1) OR (x"],
          "closed_work" => "none"
        }
      })

      assert stored(ctx).scope == %{
               "by" => "filters",
               "filters" => [%{"id" => "10003", "name" => "Filter 10003"}],
               "closed_work" => "none"
             }
    end

    test "a list that fails keeps the page, and is loaded again on request", ctx do
      stub_jira(%{@boards_path => {500, %{}}})
      view = open_page(ctx)
      open_tab(view, "boards")
      assert has_element?(view, "#scope-boards-error [role=alert]")

      stub_jira()
      view |> element("#retry-boards") |> render_click()
      settle(view)

      refute has_element?(view, "#scope-boards-error")
      assert has_element?(view, "#scope-boards-7")
    end

    test "a saved board Jira no longer lists is dropped", ctx do
      run =
        run_fixture(ctx.workspace, %{
          connection_id: ctx.connection.id,
          scope: %{
            "by" => "boards",
            "boards" => [
              %{"id" => "7", "name" => "Team A", "filter_id" => "10002"},
              %{"id" => "70", "name" => "Gone", "filter_id" => "10070"}
            ],
            "closed_work" => "none"
          }
        })

      stub_jira()
      view = open_page(ctx, run)

      assert has_element?(view, "#scope-boards-7 input[checked]")
      assert has_element?(view, "#scope-boards-dropped[role=alert]", "no longer chosen: Gone.")
      refute has_element?(view, "#scope-boards-70")

      assert %{"jql" => "(filter in (10002)) AND #{@open}"} =
               @count_path |> sent_to() |> List.last()

      # Saving is what takes it out of the run.
      submit(view, "save")
      refute has_element?(view, "#scope-boards-dropped")
      assert [%{"id" => "7"}] = Repo.get!(Run, run.id).scope["boards"]
    end

    test "a board given another filter since it was listed is not fetched by the old one", ctx do
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "boards")
      change(view, %{"boards" => ["7"]})

      moved = %{"id" => 7, "filter" => %{"id" => "10003"}}
      stub_jira(%{(@boards_path <> "/7/configuration") => moved})
      submit(view, "fetch")
      # The refused count, the boards again, then the count of the new filter.
      render_async(view)

      assert has_element?(view, "#flash-error", "A chosen board has another filter in Jira now")
      assert stored(ctx).status == :draft
      assert has_element?(view, "#scope-boards-7 input[checked]")
      assert has_element?(view, "#scope-total-count", "about 3 issues")

      view |> form("#scope-form") |> render_submit(%{"intent" => "fetch"})
      assert_redirect(view, ~p"/imports/#{ctx.run.id}", 1_000)

      assert %Run{status: :fetching, scope: %{"boards" => [%{"filter_id" => "10003"}]}} =
               stored(ctx)
    end

    test "a saved project Jira no longer lists is named too", ctx do
      run =
        run_fixture(ctx.workspace, %{
          connection_id: ctx.connection.id,
          scope: %{"projects" => ["GONE", "STRA"], "epics" => [], "closed_work" => "none"}
        })

      stub_jira()
      view = open_page(ctx, run)
      assert has_element?(view, "#scope-projects-dropped", "no longer chosen: GONE.")
    end

    test "a list Jira has nowhere is about the list, not about the site's address", ctx do
      stub_jira(%{@boards_path => {404, %{}}})
      view = open_page(ctx)
      open_tab(view, "boards")

      assert has_element?(view, "#scope-boards-error", "The boards could not be loaded")
      refute render(view) =~ "Check the site URL"
    end

    test "while its list is not on the page, a choice is held in the form", ctx do
      run =
        run_fixture(ctx.workspace, %{
          connection_id: ctx.connection.id,
          scope: %{
            "by" => "boards",
            "boards" => [%{"id" => "7", "name" => "Team A", "filter_id" => "10002"}],
            "closed_work" => "none"
          }
        })

      held = ~s|input[type=hidden][name="scope[boards][]"][value="7"]|
      stub_jira(%{@boards_path => {500, %{}}})
      view = open_page(ctx, run)
      assert has_element?(view, held)

      # As a form sent again after a reconnect, the board unticked before it.
      render_hook(view, "change", %{
        "scope" => %{"by" => "jql", "boards" => [""], "boards_shown" => ["7"]}
      })

      settle(view)
      refute has_element?(view, held)
      assert has_element?(view, ~s|input[name="scope[boards_shown][]"][value="7"]|)

      stub_jira()
      open_tab(view, "boards")
      view |> element("#retry-boards") |> render_click()
      settle(view)
      assert has_element?(view, "#scope-boards-7 input:not([checked])[type=checkbox]")
      refute has_element?(view, held)
    end
  end

  describe "the JQL box" do
    test "Scope page saves a typed query", ctx do
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "jql")
      _project_counts = sent_to(@count_path)

      change(view, %{"jql" => "labels = api ORDER BY Rank", "closed_work" => "none"})
      assert has_element?(view, "#scope-total-count", "about 3 issues")
      submit(view, "save")

      assert render(view) =~ "Scope saved."

      assert stored(ctx).scope == %{
               "by" => "jql",
               "jql" => "labels = api",
               "closed_work" => "none"
             }

      # What Jira ran: the query in parentheses, with the run's rules.
      assert sent_to(@count_path) |> Enum.uniq() == [%{"jql" => "(labels = api) AND #{@open}"}]
    end

    test "Invalid JQL shows Jira's message, as text, and is not saved", ctx do
      stub_jira(%{@parse_path => %{"queries" => [%{"errors" => [@message]}]}})
      view = open_page(ctx)
      open_tab(view, "jql")
      _project_counts = sent_to(@count_path)
      change(view, %{"jql" => "api"})

      assert has_element?(view, "#scope-jql-error[role=alert] .scope-jql-message", @message)
      assert has_element?(view, "#scope-jql-query[aria-invalid=true]")
      refute has_element?(view, "#scope-jql-error b")

      for intent <- ["save", "fetch"] do
        submit(view, intent)
        assert has_element?(view, ".scope-jql-message", @message)
      end

      assert stored(ctx).scope == %{}
      assert stored(ctx).status == :draft
      assert sent_to(@count_path) == []

      # The text stays, and the message goes once it is corrected.
      stub_jira()
      assert view |> element("#scope-jql-query") |> render() =~ "api"
      change(view, %{"jql" => "labels = api"})
      refute has_element?(view, "#scope-jql-error")
      refute has_element?(view, "#scope-jql-query[aria-invalid]")
    end

    test "an empty or unusable box says why when it is saved", ctx do
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "jql")
      refute has_element?(view, "#save-scope[disabled]")

      submit(view, "save")
      assert has_element?(view, "#scope-jql-error", "Type a query first.")

      change(view, %{"jql" => "ORDER BY Rank"})
      assert has_element?(view, "#scope-jql-error", "An ORDER BY alone chooses no issues.")

      change(view, %{"jql" => String.duplicate("a", 10_001)})
      assert has_element?(view, "#scope-jql-error", "Keep it to 10000 characters")

      render_hook(view, "change", %{"scope" => %{"by" => "jql", "jql" => "a\0"}})
      settle(view)
      assert has_element?(view, "#scope-jql-error", "characters that cannot be used")

      assert sent_to(@parse_path) == []
      assert stored(ctx).scope == %{}
    end

    test "Jira being busy while it saves keeps the page and the text", ctx do
      stub_jira(%{@parse_path => {500, %{}}})
      view = open_page(ctx)
      open_tab(view, "jql")
      change(view, %{"jql" => "labels = api"})
      submit(view, "save")

      assert view |> element("#scope-jql-query") |> render() =~ "labels = api"
      assert has_element?(view, "#flash-error")
      refute has_element?(view, "#save-scope[disabled]")
      assert stored(ctx).scope == %{}

      # Neither the notice nor the failed count outlives a save that works.
      stub_jira()
      submit(view, "save")
      assert has_element?(view, "#flash-info", "Scope saved.")
      refute has_element?(view, "#flash-error")
      refute has_element?(view, "#scope-total-error")
      assert has_element?(view, "#scope-total-count", "about 3 issues")
    end

    test "an error notice goes when the choice changes", ctx do
      stub_jira(%{@parse_path => {500, %{}}})
      view = open_page(ctx)
      open_tab(view, "jql")
      change(view, %{"jql" => "labels = api"})
      submit(view, "save")
      assert has_element?(view, "#flash-error")

      change(view, %{"jql" => "labels = web"})
      refute has_element?(view, "#flash-error")
    end

    test "a refusal goes once the same query is saved", ctx do
      stub_jira(%{@parse_path => %{"queries" => [%{"errors" => [@message]}]}})
      view = open_page(ctx)
      open_tab(view, "jql")
      change(view, %{"jql" => "api = 1"})
      assert has_element?(view, "#scope-jql-error")

      stub_jira()
      submit(view, "save")
      assert %{"jql" => "api = 1"} = stored(ctx).scope
      refute has_element?(view, "#scope-jql-error")
      assert has_element?(view, "#scope-total-count", "about 3 issues")
    end

    test "a count that comes after a refused save is not shown beside the refusal", ctx do
      stub_jira(%{}, [@count_path])
      {:ok, view, _html} = live(ctx.conn, ~p"/imports/#{ctx.run.id}/scope")

      view
      |> form("#scope-form", %{"scope" => %{"by" => "jql", "jql" => "api = 1"}})
      |> render_change()

      counting = held_count("(api = 1) AND")

      stub_jira(%{@parse_path => %{"queries" => [%{"errors" => [@message]}]}})
      view |> form("#scope-form") |> render_submit(%{"intent" => "save"})
      settle(view)
      send(counting, :answer)
      settle(view)

      assert has_element?(view, ".scope-jql-message", @message)
      refute has_element?(view, "#scope-total-count")
      refute has_element?(view, "#scope-total-loading")
    end

    test "what Jira warned about a query it runs is shown, as text", ctx do
      warned = %{"structure" => %{"where" => %{}}, "warnings" => [@message]}
      stub_jira(%{@parse_path => %{"queries" => [warned]}})
      view = open_page(ctx)
      open_tab(view, "jql")
      change(view, %{"jql" => "api = 1"})

      assert has_element?(view, "#scope-jql-warnings[role=status] .scope-jql-message", @message)
      refute has_element?(view, "#scope-jql-warnings b")
      refute has_element?(view, "#scope-jql-error")
      assert has_element?(view, "#scope-total-count")

      stub_jira()
      change(view, %{"jql" => "api = 2"})
      refute has_element?(view, "#scope-jql-warnings")
    end

    test "a refusal without a message does not say that Jira gave none", ctx do
      stub_jira(%{@count_path => {400, %{"errorMessages" => ["no"]}}})
      view = open_page(ctx)
      open_tab(view, "jql")
      change(view, %{"jql" => "api = 1"})

      assert has_element?(
               view,
               "#scope-jql-error",
               "Jira cannot run this query. Check it in Jira."
             )
    end

    test "a run that left its draft shows its scope, and no list still loading changes it", ctx do
      stub_jira(%{}, ["/rest/api/3/project/search"])
      {:ok, view, _html} = live(ctx.conn, ~p"/imports/#{ctx.run.id}/scope")
      assert_receive {:held, "/rest/api/3/project/search", listing}
      render_hook(view, "change", %{"scope" => %{"by" => "jql", "jql" => "a = b"}})
      shown(view, "#scope-total-count")

      ctx.run
      |> Ecto.Changeset.change(
        status: :fetching,
        scope: %{"projects" => ["GONE"], "epics" => [], "closed_work" => "all"}
      )
      |> Repo.update!()

      view |> form("#scope-form") |> render_submit(%{"intent" => "save"})
      shown(view, "#scope-not-draft")
      send(listing, :answer)
      settle(view)

      assert has_element?(view, "#flash-error", "past choosing its scope")
      assert has_element?(view, "#scope-saved-projects", "GONE")
      assert has_element?(view, "#scope-saved-closed-work", "All done work")
    end

    test "a query changed while it is being saved starts no fetch", ctx do
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "jql")
      change(view, %{"jql" => "a = 1"})

      stub_jira(%{}, [@parse_path])
      view |> form("#scope-form") |> render_submit(%{"intent" => "fetch"})
      assert_receive {:held, @parse_path, saving}
      assert has_element?(view, "#scope-working", "Checking the query")
      assert has_element?(view, "#save-scope[disabled]")

      view |> form("#scope-form", %{"scope" => %{"jql" => "a = 2"}}) |> render_change()
      assert_receive {:held, @parse_path, counting}
      for pid <- [saving, counting], do: send(pid, :answer)
      settle(view)

      assert render(view) =~ "The choice changed while it was being saved."
      assert %Run{status: :draft, scope: %{"jql" => "a = 1"}} = stored(ctx)
    end

    test "a choice changed while its restricted issues are counted is not asked about", ctx do
      stub_jira()
      view = open_page(ctx)
      change(view, %{"projects" => ["", "STRA"], "restricted" => "true"})

      stub_jira(%{}, [@count_path])
      view |> form("#scope-form") |> render_submit(%{"intent" => "save"})
      assert_receive {:held, @count_path, saving}
      assert has_element?(view, "#scope-working", "Counting the restricted issues")

      view |> form("#scope-form", %{"scope" => %{"closed_work" => "all"}}) |> render_change()
      assert_receive {:held, @count_path, counting}
      for pid <- [saving, counting], do: send(pid, :answer)
      settle(view)

      assert render(view) =~ "The choice changed while it was being saved."
      refute has_element?(view, "#confirm-restricted-modal")
      assert stored(ctx).scope == %{}
    end

    test "a form sent again after a reconnect brings back the tab and the text", ctx do
      stub_jira()
      {:ok, view, _html} = live(ctx.conn, ~p"/imports/#{ctx.run.id}/scope")

      render_hook(view, "change", %{
        "scope" => %{"by" => "jql", "jql" => "labels = api", "boards" => ["7"]}
      })

      settle(view)
      refute has_element?(view, "#scope-jql[hidden]")
      assert view |> element("#scope-jql-query") |> render() =~ "labels = api"

      open_tab(view, "boards")
      assert has_element?(view, "#scope-boards-7 input[checked]")
    end
  end

  describe "the count" do
    test "follows the choice, the done work included", ctx do
      stub_jira()
      view = open_page(ctx)
      refute has_element?(view, "#scope-total-count")
      assert sent_to(@count_path) != []

      change(view, %{"projects" => ["", "STRA"], "closed_work" => "all"})
      assert has_element?(view, "#scope-total-count", "about 3 issues, the chosen done work")
      assert %{"jql" => ~s|(project in ("STRA")) AND level is EMPTY|} in sent_to(@count_path)

      # The same choice is not counted again.
      change(view, %{"projects" => ["", "STRA"], "closed_work" => "all"})
      assert sent_to(@count_path) == []
    end

    test "a choice over the limit is warned about, saved, and not fetched", ctx do
      put_limit(2)
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "filters")
      change(view, %{"filters" => ["10002"]})

      assert has_element?(view, "#scope-limit[role=alert]", "at most 2 issues")
      assert has_element?(view, "#fetch-scope[disabled]")
      refute has_element?(view, "#save-scope[disabled]")

      # Sent all the same, as by a page that had not drawn the warning yet.
      render_hook(view, "save", %{"scope" => %{}, "intent" => "fetch"})
      settle(view)
      assert %Run{status: :draft, scope: %{"by" => "filters"}} = stored(ctx)

      put_limit(3)
      open_tab(view, "jql")
      change(view, %{"jql" => "a = b"})
      refute has_element?(view, "#scope-limit")
    end

    test "typed JQL over the limit is not fetched either", ctx do
      put_limit(2)
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "jql")
      change(view, %{"jql" => "labels = api"})
      submit(view, "fetch")

      assert has_element?(view, "#flash-error", "at most 2 issues")
      assert %Run{status: :draft} = stored(ctx)
    end

    test "Save and fetch waits for the count, then fetches", ctx do
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "filters")

      stub_jira(%{}, [@count_path])
      view |> form("#scope-form", %{"scope" => %{"filters" => ["10002"]}}) |> render_change()
      assert_receive {:held, @count_path, counting}
      assert has_element?(view, "#scope-total-loading")

      view |> form("#scope-form") |> render_submit(%{"intent" => "fetch"})
      assert has_element?(view, "#scope-working", "starts when the issues are counted")
      assert %Run{status: :draft, scope: %{"by" => "filters"}} = stored(ctx)

      send(counting, :answer)
      assert_redirect(view, ~p"/imports/#{ctx.run.id}")
      assert stored(ctx).status == :fetching
    end

    test "changing the choice calls the waiting fetch off", ctx do
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "filters")

      stub_jira(%{}, [@count_path])
      view |> form("#scope-form", %{"scope" => %{"filters" => ["10002"]}}) |> render_change()
      assert_receive {:held, @count_path, _first}
      view |> form("#scope-form") |> render_submit(%{"intent" => "fetch"})

      view |> form("#scope-form", %{"scope" => %{"filters" => ["10003"]}}) |> render_change()
      assert_receive {:held, @count_path, second}
      refute has_element?(view, "#scope-working")
      assert has_element?(view, "#scope-fetch-off[role=status]", "nothing was fetched")
      send(second, :answer)
      settle(view)

      assert has_element?(view, "#scope-total-count")
      assert stored(ctx).status == :draft

      stub_jira()
      submit(view, "save")
      refute has_element?(view, "#scope-fetch-off")
    end

    test "a waiting fetch goes on when the form is sent again unchanged", ctx do
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "jql")
      change(view, %{"jql" => "labels = api"})
      _counted = sent_to(@count_path)

      stub_jira(%{}, [@count_path])
      view |> form("#scope-form") |> render_submit(%{"intent" => "fetch"})
      saving = held_count("(labels = api) AND")
      send(saving, :answer)
      counting = held_count("(labels = api) AND")

      view |> form("#scope-form", %{"scope" => %{"jql" => "labels = api "}}) |> render_change()
      refute has_element?(view, "#scope-fetch-off")
      assert has_element?(view, "#scope-working")

      send(counting, :answer)
      assert_redirect(view, ~p"/imports/#{ctx.run.id}")
    end

    test "Save and fetch counts again, whatever the page counted before", ctx do
      put_limit(5)
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "filters")
      change(view, %{"filters" => ["10002"]})
      assert has_element?(view, "#scope-total-count", "about 3 issues")

      stub_jira(%{@count_path => %{"count" => 9}})
      submit(view, "fetch")
      assert has_element?(view, "#flash-error", "at most 5 issues")
      assert has_element?(view, "#scope-limit")
      assert has_element?(view, "#fetch-scope[disabled]")
      assert stored(ctx).status == :draft

      # Less in Jira since: counted again, it can be fetched.
      stub_jira()
      view |> element("#retry-total") |> render_click()
      settle(view)
      refute has_element?(view, "#fetch-scope[disabled]")

      view |> form("#scope-form") |> render_submit(%{"intent" => "fetch"})
      assert_redirect(view, ~p"/imports/#{ctx.run.id}", 1_000)
    end

    test "typed JQL counted over the limit is fetched once Jira counts less", ctx do
      put_limit(5)
      stub_jira(%{@count_path => %{"count" => 9}})
      view = open_page(ctx)
      open_tab(view, "jql")
      change(view, %{"jql" => "labels = api"})
      assert has_element?(view, "#scope-limit")

      stub_jira()
      view |> form("#scope-form") |> render_submit(%{"intent" => "fetch"})
      assert_redirect(view, ~p"/imports/#{ctx.run.id}", 1_000)
    end

    test "a scope another window saved while the fetch waited is not fetched", ctx do
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "filters")

      stub_jira(%{}, [@count_path])
      view |> form("#scope-form", %{"scope" => %{"filters" => ["10002"]}}) |> render_change()
      assert_receive {:held, @count_path, counting}
      view |> form("#scope-form") |> render_submit(%{"intent" => "fetch"})

      another = %{"projects" => ["STRA"], "epics" => [], "closed_work" => "all"}
      save_elsewhere(ctx, another)
      send(counting, :answer)
      settle(view)

      assert has_element?(view, "#flash-error", "Another choice was saved for this import")
      assert %Run{status: :draft, scope: ^another} = stored(ctx)

      # Pressed again, the choice on this page is saved and fetched.
      stub_jira()
      view |> form("#scope-form") |> render_submit(%{"intent" => "fetch"})
      assert_redirect(view, ~p"/imports/#{ctx.run.id}", 1_000)
      assert %Run{status: :fetching, scope: %{"by" => "filters"}} = stored(ctx)
    end

    test "a count Jira refuses can be asked for again, and Save and fetch asks again too", ctx do
      stub_jira()
      view = open_page(ctx)
      open_tab(view, "filters")

      stub_jira(%{@count_path => {400, %{"errorMessages" => ["no"]}}})
      change(view, %{"filters" => ["10002"]})
      assert has_element?(view, "#scope-total-error [role=alert]", "could not count")

      submit(view, "fetch")
      assert has_element?(view, "#scope-total-error")
      refute has_element?(view, "#scope-working")
      assert stored(ctx).status == :draft

      stub_jira()
      view |> element("#retry-total") |> render_click()
      settle(view)
      assert has_element?(view, "#scope-total-count", "3")
    end
  end

  describe "a run past its draft" do
    test "shows the saved board names, filter names or query, and asks Jira nothing", ctx do
      stub_jira()

      for {scope, id, text} <- [
            {%{
               "by" => "boards",
               "boards" => [
                 %{"id" => "7", "name" => "Team A", "filter_id" => "1"},
                 %{"id" => "8", "name" => "Team B", "filter_id" => "2"}
               ]
             }, "#scope-saved-boards", "Team A, Team B"},
            {%{"by" => "filters", "filters" => [%{"id" => "1", "name" => "Bugs"}]},
             "#scope-saved-filters", "Bugs"},
            {%{"by" => "jql", "jql" => "labels = api"}, "#scope-saved-jql", "labels = api"}
          ] do
        run =
          run_fixture(ctx.workspace, %{
            connection_id: ctx.connection.id,
            status: :fetching,
            scope: Map.put(scope, "closed_work", "all")
          })

        view = open_page(ctx, run)
        assert has_element?(view, id, text)
        assert has_element?(view, "#scope-saved-closed-work", "All done work")
        refute has_element?(view, "#scope-ways")
        refute has_element?(view, "#scope-jql")

        # An event from a page drawn earlier does nothing.
        render_hook(view, "change", %{"scope" => %{"by" => "boards"}})
        render_hook(view, "retry_list", %{})
      end

      refute_received {:jira, _path, _body, _headers}
    end
  end

  describe "translations" do
    test "Every Locale: Jira is asked in the page's language, and every tab is translated", ctx do
      english = ["Choose work by", "Jira query", "Boards that cannot be used", "open tab"]

      for locale <- Gettext.known_locales(KanbanWeb.Gettext) do
        stub_jira(%{@parse_path => %{"queries" => [%{"errors" => [@message]}]}})
        conn = Plug.Test.init_test_session(ctx.conn, %{"locale" => locale})
        view = open_page(%{ctx | conn: conn}, saved_jql_run(ctx, :draft))

        assert has_element?(view, ".scope-jql-message", @message)
        assert_received {:jira, @parse_path, _body, headers}
        assert {"accept-language", asked} = List.keyfind(headers, "accept-language", 0)
        assert String.starts_with?(asked, locale)
        assert {"x-force-accept-language", "true"} in headers

        open_tab(view, "boards")
        html = render(view)
        for text <- english, do: assert(html =~ text == (locale == "en"), "#{locale}: #{text}")
      end
    end
  end
end
