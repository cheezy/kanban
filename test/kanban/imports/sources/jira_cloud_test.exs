defmodule Kanban.Imports.Sources.JiraCloudTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Sources.JiraCloud
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.JiraFixtures

  @site "https://example-site.atlassian.net"
  @projects_path "/rest/api/3/project/search"
  @search_path "/rest/api/3/search/jql"
  @count_path "/rest/api/3/search/approximate-count"
  @open "statusCategory != Done AND level is EMPTY"

  defp connection do
    %Connection{site_url: @site, email: "importer@example.com", api_token: "jira-tok-W3062"}
  end

  # Routes every request to `answer.(method, path, payload)`, where payload
  # is the query params of a GET and the decoded JSON body of a POST, and
  # tells the test about each request. The answer is a body (sent as a 200),
  # `{status, body}`, or `:rate_limited` for the recorded 429.
  defp stub_jira(answer) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      {payload, conn} = payload(conn)
      send(test_pid, {:jira, conn.method, conn.request_path, payload})
      respond(conn, answer.(conn.method, conn.request_path, payload))
    end)
  end

  defp respond(conn, :rate_limited), do: rate_limited(conn)
  defp respond(conn, {status, body}) when is_integer(status), do: json(conn, status, body)
  defp respond(conn, body), do: Req.Test.json(conn, body)

  defp payload(%Plug.Conn{method: "GET"} = conn) do
    conn = Plug.Conn.fetch_query_params(conn)
    {conn.query_params, conn}
  end

  defp payload(conn) do
    {:ok, raw, conn} = Plug.Conn.read_body(conn)
    {Jason.decode!(raw), conn}
  end

  defp json(conn, status, body) do
    conn
    |> Plug.Conn.put_status(status)
    |> Req.Test.json(body)
  end

  defp rate_limited(conn) do
    "rate_limited_429.headers"
    |> JiraFixtures.load!()
    |> Enum.reject(fn {name, _value} -> String.downcase(name) == "content-type" end)
    |> Enum.reduce(conn, fn {name, value}, conn ->
      Plug.Conn.put_resp_header(conn, String.downcase(name), value)
    end)
    |> json(429, JiraFixtures.load!("rate_limited_429"))
  end

  # Every request the stub saw, in order.
  defp requests(acc \\ []) do
    receive do
      {:jira, method, path, payload} -> requests([{method, path, payload} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp count_answer(counts, jql), do: %{"count" => Map.get(counts, jql, 0)}

  # The recorded project_search page, split into two pages with STRB first,
  # so paging and sorting are both seen.
  defp project_pages do
    recorded = JiraFixtures.load!("project_search")
    [stra, strb] = recorded["values"]
    page = Map.merge(recorded, %{"maxResults" => 1, "total" => 2})

    %{
      "0" => Map.merge(page, %{"startAt" => 0, "isLast" => false, "values" => [strb]}),
      "1" => Map.merge(page, %{"startAt" => 1, "isLast" => true, "values" => [stra]})
    }
  end

  # The three recorded search pages, chained by their nextPageToken.
  defp search_pages do
    page_1 = JiraFixtures.load!("search_jql_page_1")
    page_2 = JiraFixtures.load!("search_jql_page_2")

    %{
      nil => page_1,
      page_1["nextPageToken"] => page_2,
      page_2["nextPageToken"] => JiraFixtures.load!("search_jql_last_page")
    }
  end

  defp epic_issue(key, summary \\ "An epic") do
    %{
      "key" => key,
      "fields" => %{
        "summary" => summary,
        "status" => %{"name" => "To Do", "statusCategory" => %{"key" => "new"}},
        "issuetype" => %{"name" => "Epic", "hierarchyLevel" => 1}
      }
    }
  end

  describe "list_projects/1" do
    test "pages through two fixtures and returns the projects sorted, with open counts" do
      pages = project_pages()

      counts = %{
        ~s|project = "STRA" AND #{@open}| => 7,
        ~s|project = "STRB" AND #{@open}| => 0
      }

      stub_jira(fn
        "GET", @projects_path, %{"startAt" => start_at} -> Map.fetch!(pages, start_at)
        "POST", @count_path, %{"jql" => jql} -> count_answer(counts, jql)
      end)

      assert JiraCloud.list_projects(connection()) ==
               {:ok,
                [
                  %{key: "STRA", name: "Stride Import A (company-managed Scrum)", open_count: 7},
                  %{key: "STRB", name: "Stride Import B (team-managed Kanban)", open_count: 0}
                ]}

      assert [
               {"GET", @projects_path, %{"startAt" => "0", "maxResults" => "50"}},
               {"GET", @projects_path, %{"startAt" => "1"}},
               {"POST", @count_path, %{"jql" => ~s|project = "STRA" AND | <> @open}},
               {"POST", @count_path, %{"jql" => ~s|project = "STRB" AND | <> @open}}
             ] = requests()
    end

    test "the last page has no successor: one page marked isLast is one request" do
      stub_jira(fn
        "GET", @projects_path, _params -> JiraFixtures.load!("project_search")
        "POST", @count_path, _body -> JiraFixtures.load!("approximate_count")
      end)

      assert {:ok, [%{key: "STRA", open_count: 40}, %{key: "STRB", open_count: 40}]} =
               JiraCloud.list_projects(connection())

      assert [{"GET", @projects_path, _params}, {"POST", _, _}, {"POST", _, _}] = requests()
    end

    test "an empty page that says there is more is an error, not a short list" do
      for more <- [%{"isLast" => false}, %{"total" => 5}] do
        stub_jira(fn "GET", @projects_path, _params -> Map.put(more, "values", []) end)

        assert JiraCloud.list_projects(connection()) == {:error, :invalid_response}
        assert [{"GET", @projects_path, _params}] = requests()
      end
    end

    test "an empty last page ends paging" do
      stub_jira(fn "GET", @projects_path, _params -> %{"total" => 0, "values" => []} end)
      assert JiraCloud.list_projects(connection()) == {:ok, []}
    end

    test "without isLast, paging stops at total" do
      [stra, strb] = JiraFixtures.load!("project_search")["values"]

      stub_jira(fn
        "GET", @projects_path, %{"startAt" => "0"} -> %{"total" => 2, "values" => [stra]}
        "GET", @projects_path, %{"startAt" => "1"} -> %{"total" => 2, "values" => [strb]}
        "POST", @count_path, _body -> %{"count" => 1}
      end)

      assert {:ok, [%{key: "STRA"}, %{key: "STRB"}]} = JiraCloud.list_projects(connection())
      assert length(Enum.filter(requests(), &match?({"GET", _, _}, &1))) == 2
    end

    test "a site that never stops paging is :invalid_response" do
      [stra | _] = JiraFixtures.load!("project_search")["values"]

      stub_jira(fn "GET", @projects_path, _params ->
        %{"isLast" => false, "values" => [stra]}
      end)

      assert JiraCloud.list_projects(connection()) == {:error, :invalid_response}
    end

    test "a 429 on the project search surfaces as {:retry_after, n}" do
      stub_jira(fn "GET", @projects_path, _params -> :rate_limited end)
      assert JiraCloud.list_projects(connection()) == {:error, {:retry_after, 1}}
    end

    test "a 429 on a count stops the counting and surfaces as {:retry_after, n}" do
      stub_jira(fn
        "GET", @projects_path, _params -> JiraFixtures.load!("project_search")
        "POST", @count_path, _body -> :rate_limited
      end)

      assert JiraCloud.list_projects(connection()) == {:error, {:retry_after, 1}}
      assert [{"GET", _, _}, {"POST", @count_path, _}] = requests()
    end

    test "a project whose key is not a project key is :invalid_response, and nothing is counted" do
      [stra | _] = JiraFixtures.load!("project_search")["values"]

      for key <- ["STRA) OR (1=1", "stra", "S", nil] do
        stub_jira(fn "GET", @projects_path, _params ->
          %{"isLast" => true, "values" => [Map.put(stra, "key", key)]}
        end)

        assert JiraCloud.list_projects(connection()) == {:error, :invalid_response}
        refute Enum.any?(requests(), &match?({"POST", _, _}, &1))
      end
    end

    test "a page without values is :invalid_response" do
      stub_jira(fn "GET", @projects_path, _params -> %{"isLast" => true} end)
      assert JiraCloud.list_projects(connection()) == {:error, :invalid_response}
    end
  end

  describe "list_epics/2" do
    test "returns epics with counts, following nextPageToken until none is left" do
      pages = search_pages()
      counts = %{~s|parent = "STRA-2" AND #{@open}| => 3, ~s|parent = "STRB-4" AND #{@open}| => 2}

      stub_jira(fn
        "POST", @search_path, body -> Map.fetch!(pages, body["nextPageToken"])
        "POST", @count_path, %{"jql" => jql} -> count_answer(counts, jql)
      end)

      assert {:ok, epics} = JiraCloud.list_epics(connection(), ["STRA", "STRB"])

      assert Enum.map(epics, &{&1.key, &1.open_count}) == [
               {"STRA-1", 0},
               {"STRA-2", 3},
               {"STRA-3", 0},
               {"STRA-4", 0},
               {"STRA-5", 0},
               {"STRA-6", 0},
               {"STRB-1", 0},
               {"STRB-4", 2}
             ]

      assert hd(epics) == %{
               key: "STRA-1",
               name: "Card vault (not started)",
               project_key: "STRA",
               status: "To Do",
               status_category: "new",
               open_count: 0
             }

      searches = for {"POST", @search_path, body} <- requests(), do: body
      assert length(searches) == 3

      assert Enum.map(searches, & &1["jql"]) ==
               List.duplicate(
                 ~s|project in ("STRA", "STRB") AND issuetype = Epic AND level is EMPTY ORDER BY key ASC|,
                 3
               )

      assert Enum.map(searches, & &1["nextPageToken"]) == [
               nil,
               pages[nil]["nextPageToken"],
               search_pages()[pages[nil]["nextPageToken"]]["nextPageToken"]
             ]

      fields = ["summary", "status", "issuetype", "security", "issuerestriction"]
      assert Enum.all?(searches, &(&1["fields"] == fields))
    end

    # The query on `level` does not cover Restrict to in a team-managed project.
    test "a restricted epic Jira gives all the same is not offered" do
      restriction = %{"issuerestrictions" => %{"projectrole" => [%{"id" => "10002"}]}}

      issues = [
        epic_issue("STRA-1"),
        put_in(epic_issue("STRA-2"), ["fields", "issuerestriction"], restriction),
        put_in(epic_issue("STRA-3"), ["fields", "security"], %{"id" => "10000"})
      ]

      stub_jira(fn
        "POST", @search_path, _body -> %{"issues" => issues, "isLast" => true}
        "POST", @count_path, _body -> %{"count" => 1}
      end)

      assert {:ok, [%{key: "STRA-1"}]} = JiraCloud.list_epics(connection(), ["STRA"])
      assert [_one] = for({"POST", @count_path, _body} <- requests(), do: :count)
    end

    test "sorts by the number after the dash, not as text" do
      issues = Enum.map(["STRA-10", "STRB-1", "STRA-2", "STRA-9", "AB-100"], &epic_issue/1)

      stub_jira(fn
        "POST", @search_path, _body -> %{"issues" => issues, "isLast" => true}
        "POST", @count_path, _body -> %{"count" => 1}
      end)

      assert {:ok, epics} = JiraCloud.list_epics(connection(), ["STRA", "STRB", "AB"])

      assert Enum.map(epics, & &1.key) == ["AB-100", "STRA-2", "STRA-9", "STRA-10", "STRB-1"]
      assert Enum.map(epics, & &1.project_key) == ["AB", "STRA", "STRA", "STRA", "STRB"]
    end

    test "a project with no epics gives an empty list and no counts" do
      stub_jira(fn "POST", @search_path, _body -> %{"issues" => [], "isLast" => true} end)

      assert JiraCloud.list_epics(connection(), ["STRB"]) == {:ok, []}
      assert [{"POST", @search_path, %{"jql" => ~s|project in ("STRB")| <> _}}] = requests()
    end

    test "a blank summary falls back to the key, and a missing status to nil" do
      issue = %{
        "key" => "STRA-1",
        "fields" => %{"summary" => "  ", "issuetype" => %{"hierarchyLevel" => 1}}
      }

      stub_jira(fn
        "POST", @search_path, _body -> %{"issues" => [issue]}
        "POST", @count_path, _body -> %{"count" => 0}
      end)

      assert {:ok, [%{key: "STRA-1", name: "STRA-1", status: nil, status_category: nil}]} =
               JiraCloud.list_epics(connection(), ["STRA"])
    end

    test "no keys sends nothing" do
      stub_jira(fn _method, _path, _payload -> flunk("nothing should be sent") end)
      assert JiraCloud.list_epics(connection(), []) == {:ok, []}
      assert requests() == []
    end

    test "a key that is not a project key is :invalid_key and nothing is sent" do
      stub_jira(fn _method, _path, _payload -> flunk("nothing should be sent") end)

      for keys <- [["stra"], ["STRA", ~s|STRA") OR ("1"="1|], ["STRA) OR (1=1"], [""], [nil], [1]] do
        assert JiraCloud.list_epics(connection(), keys) == {:error, :invalid_key}
      end

      assert requests() == []
    end

    test "a repeated key is searched once" do
      stub_jira(fn "POST", @search_path, _body -> %{"issues" => [], "isLast" => true} end)

      assert JiraCloud.list_epics(connection(), ["STRA", "STRA"]) == {:ok, []}
      assert [{"POST", @search_path, %{"jql" => ~s|project in ("STRA") AND| <> _}}] = requests()
    end

    test "A JQL error is a tagged error, not a crash" do
      stub_jira(fn "POST", @search_path, _body ->
        {400, %{"errorMessages" => ["The value 'STRA' does not exist for the field 'project'."]}}
      end)

      assert JiraCloud.list_epics(connection(), ["STRA"]) == {:error, :invalid_jql}
    end

    test "a 429 on the search surfaces as {:retry_after, n}" do
      stub_jira(fn "POST", @search_path, _body -> :rate_limited end)
      assert JiraCloud.list_epics(connection(), ["STRA"]) == {:error, {:retry_after, 1}}
    end

    test "a page token Jira already sent is :invalid_response, not an endless loop" do
      stub_jira(fn "POST", @search_path, _body ->
        %{"issues" => [epic_issue("STRA-1")], "nextPageToken" => "same"}
      end)

      assert JiraCloud.list_epics(connection(), ["STRA"]) == {:error, :invalid_response}
      assert length(requests()) == 2
    end

    test "an issue key that is not an issue key is :invalid_response" do
      for key <- ["STRA-0", "STRA-", "stra-1", ~s|STRA-1" OR "1"="1|, nil] do
        stub_jira(fn "POST", @search_path, _body ->
          %{"issues" => [epic_issue(key)], "isLast" => true}
        end)

        assert JiraCloud.list_epics(connection(), ["STRA"]) == {:error, :invalid_response}
        refute Enum.any?(requests(), &match?({"POST", @count_path, _}, &1))
      end
    end

    test "a count that is not a non-negative integer is :invalid_response" do
      for count <- ["40", -1, nil] do
        stub_jira(fn
          "POST", @search_path, _body -> %{"issues" => [epic_issue("STRA-1")], "isLast" => true}
          "POST", @count_path, _body -> %{"count" => count}
        end)

        assert JiraCloud.list_epics(connection(), ["STRA"]) == {:error, :invalid_response}
      end
    end

    test "a JQL error on a count is a tagged error too" do
      stub_jira(fn
        "POST", @search_path, _body -> %{"issues" => [epic_issue("STRA-1")], "isLast" => true}
        "POST", @count_path, _body -> {400, %{"errorMessages" => ["no"]}}
      end)

      assert JiraCloud.list_epics(connection(), ["STRA"]) == {:error, :invalid_jql}
    end
  end

  describe "restricted_count/2" do
    test "counts the issues with a security level in the given projects" do
      stub_jira(fn "POST", @count_path, _body -> JiraFixtures.load!("approximate_count") end)

      assert JiraCloud.restricted_count(connection(), ["STRA", "STRB"]) == {:ok, 40}

      assert [
               {"POST", @count_path,
                %{"jql" => ~s|project in ("STRA", "STRB") AND level is not EMPTY|}}
             ] = requests()
    end

    test "no keys is zero, with nothing sent, and a bad key is :invalid_key" do
      stub_jira(fn _method, _path, _payload -> flunk("nothing should be sent") end)

      assert JiraCloud.restricted_count(connection(), []) == {:ok, 0}
      assert JiraCloud.restricted_count(connection(), ["STRA OR 1"]) == {:error, :invalid_key}
      assert requests() == []
    end
  end

  describe "project_key?/1" do
    test "accepts Jira project keys and refuses anything else" do
      for key <- ["STRA", "AB", "A1", "MY_PROJ", "X" <> String.duplicate("Y", 254)] do
        assert JiraCloud.project_key?(key), key
      end

      for key <- [
            "",
            "A",
            "a",
            "1AB",
            "_AB",
            "AB-1",
            "A B",
            ~s|A"B|,
            "X" <> String.duplicate("Y", 255),
            nil,
            1
          ] do
        refute JiraCloud.project_key?(key), inspect(key)
      end
    end
  end

  describe "the Source callbacks" do
    test "list_containers/1 is list_projects/1 and list_groupings/2 is list_epics/2" do
      stub_jira(fn
        "GET", @projects_path, _params -> JiraFixtures.load!("project_search")
        "POST", @search_path, _body -> %{"issues" => [epic_issue("STRA-1")], "isLast" => true}
        "POST", @count_path, _body -> %{"count" => 2}
      end)

      assert JiraCloud.list_containers(connection()) == JiraCloud.list_projects(connection())

      assert JiraCloud.list_groupings(connection(), ["STRA"]) ==
               JiraCloud.list_epics(connection(), ["STRA"])
    end
  end
end
