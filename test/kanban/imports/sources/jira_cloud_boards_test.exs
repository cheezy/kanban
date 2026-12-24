defmodule Kanban.Imports.Sources.JiraCloudBoardsTest do
  use ExUnit.Case, async: true

  import Kanban.JiraStub, only: [requests: 0, stub: 1]

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Sources.JiraCloud
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.JiraFixtures

  @boards_path "/rest/agile/1.0/board"
  @filters_path "/rest/api/3/filter/search"
  @count_path "/rest/api/3/search/approximate-count"
  @open "statusCategory != Done AND level is EMPTY"
  # The recorded filter's JQL.
  @jql ~s|project = "STRA" ORDER BY Rank ASC|

  defp connection do
    %Connection{
      site_url: "https://example-site.atlassian.net",
      email: "importer@example.com",
      api_token: "jira-tok-W3203"
    }
  end

  # The recorded board, configuration and filter, with other values.
  defp board(attrs \\ %{}) do
    [recorded] = JiraFixtures.load!("board_list")["values"]
    Map.merge(recorded, attrs)
  end

  defp configuration(filter) do
    "board_configuration"
    |> JiraFixtures.load!()
    |> Map.put("filter", filter)
  end

  defp filter(attrs \\ %{}) do
    "filter"
    |> JiraFixtures.load!()
    |> Map.merge(attrs)
  end

  defp page(values, last? \\ true), do: %{"isLast" => last?, "values" => values}

  defp configuration_path(board_id), do: "#{@boards_path}/#{board_id}/configuration"
  defp filter_path(filter_id), do: "/rest/api/3/filter/#{filter_id}"
  defp count_jql(filter_id), do: "filter = #{filter_id} AND #{@open}"

  # One listed board, 3, whose filter is 10002; `overrides` maps a path to
  # another answer.
  defp stub_board(overrides) do
    answers =
      Map.merge(
        %{
          @boards_path => JiraFixtures.load!("board_list"),
          configuration_path(3) => JiraFixtures.load!("board_configuration"),
          filter_path(10_002) => JiraFixtures.load!("filter"),
          @count_path => JiraFixtures.load!("approximate_count")
        },
        overrides
      )

    stub(fn _method, path, _payload -> Map.fetch!(answers, path) end)
  end

  defp function_doc(module, name) do
    {:docs_v1, _, _, _, _, _, docs} = Code.fetch_docs(module)
    Enum.find_value(docs, fn {{_kind, n, _arity}, _, _, doc, _} -> n == name && doc["en"] end)
  end

  defp skipped_board(reason),
    do: {:ok, %{boards: [], skipped: [%{id: "3", name: "STRA board", reason: reason}]}}

  describe "list_boards/1" do
    test "list_boards/1 pages, and gives each board its filter's JQL and count" do
      first = board(%{"id" => 7, "name" => "web board", "type" => "kanban"})

      stub(fn
        "GET", @boards_path, %{"startAt" => "0"} ->
          page([first], false)

        "GET", @boards_path, %{"startAt" => "1"} ->
          page([board()])

        "GET", "/rest/agile/1.0/board/7/configuration", _params ->
          configuration(%{"id" => "10010"})

        "GET", "/rest/agile/1.0/board/3/configuration", _params ->
          configuration(%{"id" => "10002"})

        "GET", "/rest/api/3/filter/10010", _params ->
          filter(%{"jql" => "labels = web"})

        "GET", "/rest/api/3/filter/10002", _params ->
          filter()

        "POST", @count_path, %{"jql" => "filter = 10002 AND " <> _rest} ->
          %{"count" => 40}

        "POST", @count_path, %{"jql" => "filter = 10010 AND " <> _rest} ->
          %{"count" => 0}
      end)

      assert JiraCloud.list_boards(connection()) ==
               {:ok,
                %{
                  boards: [
                    %{
                      id: "3",
                      name: "STRA board",
                      type: "scrum",
                      filter_id: "10002",
                      jql: @jql,
                      open_count: 40
                    },
                    %{
                      id: "7",
                      name: "web board",
                      type: "kanban",
                      filter_id: "10010",
                      jql: "labels = web",
                      open_count: 0
                    }
                  ],
                  skipped: []
                }}

      requests = requests()

      assert [%{"startAt" => "0", "maxResults" => "50"}, %{"startAt" => "1"}] =
               for({"GET", @boards_path, params} <- requests, do: params)

      # The count names the filter by id: the filter's own text is not sent.
      assert for({"POST", @count_path, body} <- requests, do: body["jql"]) ==
               [count_jql(10_010), count_jql(10_002)]
    end

    test "list_boards/1 pages: without isLast it stops at total" do
      stub(fn
        "GET", @boards_path, %{"startAt" => "0"} ->
          %{"total" => 2, "values" => [board()]}

        "GET", @boards_path, %{"startAt" => "1"} ->
          %{"total" => 2, "values" => [board(%{"id" => 4})]}

        "GET", @boards_path <> _configuration, _params ->
          configuration(%{"id" => "10002"})

        "GET", _filter, _params ->
          filter()

        "POST", @count_path, _body ->
          %{"count" => 1}
      end)

      # The two boards have the same name, so the id orders them.
      assert {:ok, %{boards: [%{id: "3"}, %{id: "4"}]}} = JiraCloud.list_boards(connection())
      assert length(for {"GET", @boards_path, _params} <- requests(), do: :page) == 2
    end

    test "a board that two pages both hold is listed and counted once" do
      stub(fn
        "GET", @boards_path, %{"startAt" => "0"} -> page([board()], false)
        "GET", @boards_path, %{"startAt" => "1"} -> page([board()])
        "GET", @boards_path <> _configuration, _params -> configuration(%{"id" => "10002"})
        "GET", _filter, _params -> filter()
        "POST", @count_path, _body -> %{"count" => 1}
      end)

      assert {:ok, %{boards: [%{id: "3"}]}} = JiraCloud.list_boards(connection())
      assert length(for {"POST", @count_path, _body} <- requests(), do: :count) == 1
    end

    test "no boards is an empty listing" do
      stub_board(%{@boards_path => page([])})
      assert JiraCloud.list_boards(connection()) == {:ok, %{boards: [], skipped: []}}
      assert [{"GET", @boards_path, _params}] = requests()
    end

    test "A board without a filter is skipped with a reason, and the others are listed" do
      no_filter = nil |> configuration() |> Map.delete("filter")

      stub_board(%{
        @boards_path => page([board(%{"id" => 4, "name" => "Bare board"}), board()]),
        configuration_path(4) => no_filter
      })

      assert {:ok, %{boards: [%{id: "3", open_count: 40}], skipped: skipped}} =
               JiraCloud.list_boards(connection())

      assert skipped == [%{id: "4", name: "Bare board", reason: :no_filter}]
    end

    test "a board whose filter, or its id, is null is skipped the same way" do
      for filter <- [nil, %{}, %{"id" => nil}] do
        stub_board(%{configuration_path(3) => configuration(filter)})
        assert JiraCloud.list_boards(connection()) == skipped_board(:no_filter)
      end
    end

    test "a filter shared with a group the token cannot see skips its board, and is not counted" do
      for status <- [400, 403, 404] do
        stub_board(%{filter_path(10_002) => {status, %{"errorMessages" => ["not available"]}}})

        assert JiraCloud.list_boards(connection()) == skipped_board(:filter_unreadable)
        refute Enum.any?(requests(), &match?({"POST", _, _}, &1))
      end
    end

    test "a board whose configuration cannot be read is skipped" do
      for status <- [400, 403, 404] do
        stub_board(%{configuration_path(3) => {status, %{}}})
        assert JiraCloud.list_boards(connection()) == skipped_board(:board_unreadable)
      end
    end

    test "a filter with no JQL, or JQL Jira refuses, skips its board" do
      for jql <- [nil, "", "  "] do
        stub_board(%{filter_path(10_002) => filter(%{"jql" => jql})})
        assert JiraCloud.list_boards(connection()) == skipped_board(:no_jql)
      end

      stub_board(%{@count_path => {400, %{"errorMessages" => ["no such project"]}}})
      assert JiraCloud.list_boards(connection()) == skipped_board(:invalid_jql)
    end

    test "a board whose count Jira forbids, or cannot find, is skipped" do
      for status <- [403, 404] do
        stub_board(%{@count_path => {status, %{}}})
        assert JiraCloud.list_boards(connection()) == skipped_board(:filter_unreadable)
      end
    end

    test "any other error on any request stops the listing" do
      for path <- [@boards_path, configuration_path(3), filter_path(10_002), @count_path],
          {answer, error} <- [
            {{401, %{}}, :unauthorized},
            {{500, %{}}, {:http_status, 500}},
            {:rate_limited, {:retry_after, 1}}
          ] do
        stub_board(%{path => answer})
        assert JiraCloud.list_boards(connection()) == {:error, error}
        assert {_method, ^path, _payload} = List.last(requests())
      end
    end

    test "a board list the account may not read is an error, not a skip" do
      stub_board(%{@boards_path => {403, %{}}})
      assert JiraCloud.list_boards(connection()) == {:error, :forbidden}
    end

    test "a redirect is an error and is not followed" do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, {:asked, conn.host})

        conn
        |> Plug.Conn.put_resp_header("location", "https://foreign-site.example/")
        |> Plug.Conn.send_resp(302, "")
      end)

      assert JiraCloud.list_boards(connection()) == {:error, {:redirect, 302}}
      # The host is the address the URL check approved: the pinned connection.
      assert_received {:asked, "93.184.216.34"}
      refute_received {:asked, _host}
    end

    test "a site that resolves to a private address is refused, and nothing is sent" do
      stub_board(%{})
      internal = %{connection() | site_url: "https://internal-site.atlassian.net"}

      assert JiraCloud.list_boards(internal) == {:error, :unsafe_url}
      assert JiraCloud.list_filters(internal) == {:error, :unsafe_url}
      assert requests() == []
    end

    test "a board or filter id that is not a number goes in no path and no JQL" do
      for id <- ["3/../../api/3/myself", "10002\" OR project = X", 0, -3, nil] do
        stub_board(%{@boards_path => page([board(%{"id" => id})])})
        assert JiraCloud.list_boards(connection()) == {:error, :invalid_response}
        assert [{"GET", @boards_path, _params}] = requests()
      end

      stub_board(%{configuration_path(3) => configuration(%{"id" => "10002 OR 1=1"})})
      assert JiraCloud.list_boards(connection()) == {:error, :invalid_response}
      assert [{"GET", @boards_path, _params}, {"GET", _configuration, _none}] = requests()
    end

    test "a board without a name, and a list that is not a page, are :invalid_response" do
      for answer <- [page([board(%{"name" => " "})]), page(["board"]), %{"isLast" => true}] do
        stub_board(%{@boards_path => answer})
        assert JiraCloud.list_boards(connection()) == {:error, :invalid_response}
      end

      for path <- [configuration_path(3), filter_path(10_002)] do
        stub_board(%{path => []})
        assert JiraCloud.list_boards(connection()) == {:error, :invalid_response}
      end
    end
  end

  describe "check_boards/2" do
    @stored [%{"id" => "3", "name" => "STRA board", "filter_id" => "10002"}]

    test "is :ok while each board shows its stored filter, one request a board" do
      stub_board(%{configuration_path(4) => configuration(%{"id" => "10004"})})
      boards = @stored ++ [%{"id" => "4", "name" => "Four", "filter_id" => "10004"}]

      assert JiraCloud.check_boards(connection(), boards) == :ok

      assert Enum.map(requests(), fn {"GET", path, _params} -> path end) ==
               [configuration_path(3), configuration_path(4)]

      assert JiraCloud.check_boards(connection(), []) == :ok
      assert requests() == []
    end

    test "a board with another filter, with none, or that cannot be opened has changed" do
      for answer <- [
            configuration(%{"id" => "10003"}),
            configuration(nil),
            {403, %{}},
            {404, %{}}
          ] do
        stub_board(%{configuration_path(3) => answer})
        assert JiraCloud.check_boards(connection(), @stored) == {:error, :boards_changed}
      end
    end

    test "any other error is given as it is" do
      for {answer, error} <- [{{401, %{}}, :unauthorized}, {:rate_limited, {:retry_after, 1}}] do
        stub_board(%{configuration_path(3) => answer})
        assert JiraCloud.check_boards(connection(), @stored) == {:error, error}
      end
    end
  end

  describe "list_filters/1" do
    test "list_filters/1 returns JQL and count, following every page" do
      shared = filter(%{"id" => "10020", "name" => "all bugs", "jql" => ~s|type = "Bug"|})
      favourite = filter(%{"favourite" => true})

      stub(fn
        "GET", @filters_path, %{"startAt" => "0"} -> page([favourite], false)
        "GET", @filters_path, %{"startAt" => "1"} -> page([shared])
        "POST", @count_path, %{"jql" => "filter = 10002 AND " <> _rest} -> %{"count" => 40}
        "POST", @count_path, %{"jql" => "filter = 10020 AND " <> _rest} -> %{"count" => 5}
      end)

      assert JiraCloud.list_filters(connection()) ==
               {:ok,
                %{
                  filters: [
                    %{
                      id: "10020",
                      name: "all bugs",
                      favourite: false,
                      jql: ~s|type = "Bug"|,
                      open_count: 5
                    },
                    %{
                      id: "10002",
                      name: "Filter for STRA board",
                      favourite: true,
                      jql: @jql,
                      open_count: 40
                    }
                  ],
                  skipped: []
                }}

      requests = requests()

      # Jira leaves the JQL out unless it is asked for.
      assert [%{"expand" => "jql,favourite"}, %{"expand" => "jql,favourite", "startAt" => "1"}] =
               for({"GET", @filters_path, params} <- requests, do: params)

      assert for({"POST", @count_path, body} <- requests, do: body["jql"]) ==
               [count_jql(10_002), count_jql(10_020)]
    end

    test "a filter with no JQL, or JQL Jira refuses, is skipped with a reason" do
      bare = Map.delete(filter(), "jql")
      broken = filter(%{"id" => "10030", "name" => "Broken"})

      stub(fn
        "GET", @filters_path, _params -> page([bare, broken, filter(%{"id" => "10040"})])
        "GET", "/rest/api/3/filter/10030", _params -> broken
        "POST", @count_path, %{"jql" => "filter = 10030 AND " <> _rest} -> {400, %{}}
        "POST", @count_path, _body -> %{"count" => 2}
      end)

      assert {:ok, %{filters: [%{id: "10040", open_count: 2}], skipped: skipped}} =
               JiraCloud.list_filters(connection())

      assert skipped == [
               %{id: "10030", name: "Broken", reason: :invalid_jql},
               %{id: "10002", name: "Filter for STRA board", reason: :no_jql}
             ]
    end

    test "one filter whose count is forbidden or not found is skipped, and the others are listed" do
      for status <- [403, 404] do
        stub(fn
          "GET", @filters_path, _params -> page([filter(), filter(%{"id" => "10040"})])
          "POST", @count_path, %{"jql" => "filter = 10002 AND " <> _rest} -> {status, %{}}
          "POST", @count_path, _body -> %{"count" => 2}
        end)

        assert {:ok, %{filters: [%{id: "10040"}], skipped: skipped}} =
                 JiraCloud.list_filters(connection())

        assert [%{id: "10002", reason: :filter_unreadable}] = skipped
      end
    end

    test "a filter taken away between its listing and its count is :filter_unreadable" do
      for status <- [400, 403, 404] do
        stub(fn
          "GET", @filters_path, _params -> page([filter()])
          "GET", "/rest/api/3/filter/10002", _params -> {status, %{}}
          "POST", @count_path, _body -> {400, %{}}
        end)

        assert {:ok, %{filters: [], skipped: [%{reason: :filter_unreadable}]}} =
                 JiraCloud.list_filters(connection())
      end
    end

    test "an empty page that says there is more is an error, not a short list" do
      stub(fn
        "GET", @filters_path, %{"startAt" => "0"} -> page([filter()], false)
        "GET", @filters_path, _params -> page([], false)
      end)

      assert JiraCloud.list_filters(connection()) == {:error, :invalid_response}
      assert length(requests()) == 2
    end

    test "more pages than the documented limit are :invalid_response, and nothing is counted" do
      stub(fn "GET", @filters_path, %{"startAt" => start_at} ->
        page([filter(%{"id" => "1#{start_at}"})], false)
      end)

      assert JiraCloud.list_filters(connection()) == {:error, :invalid_response}
      assert length(requests()) == 200
      assert function_doc(JiraCloud, :list_boards) =~ "a list of more than\n200 pages"
      assert function_doc(JiraCloud, :list_filters) =~ "the page limit"
    end

    test "any other error on either request stops the listing" do
      for path <- [@filters_path, @count_path],
          {answer, error} <- [{{401, %{}}, :unauthorized}, {:rate_limited, {:retry_after, 1}}] do
        answers =
          Map.put(
            %{@filters_path => page([filter()]), @count_path => %{"count" => 1}},
            path,
            answer
          )

        stub(fn _method, path, _payload -> Map.fetch!(answers, path) end)
        assert JiraCloud.list_filters(connection()) == {:error, error}
        assert {_method, ^path, _payload} = List.last(requests())
      end
    end

    test "a filter that is not what Jira sends is :invalid_response, and nothing is counted" do
      for attrs <- [%{"id" => "1 OR 1=1"}, %{"id" => nil}, %{"name" => nil}] do
        stub(fn "GET", @filters_path, _params -> page([filter(attrs)]) end)
        assert JiraCloud.list_filters(connection()) == {:error, :invalid_response}
        assert [{"GET", @filters_path, _params}] = requests()
      end
    end
  end

  test "the module doc cites the parts of the design that offer boards and saved filters" do
    {:docs_v1, _, _, _, %{"en" => doc}, _, _} = Code.fetch_docs(JiraCloud.Boards)
    design = File.read!("docs/plans/IMPORT-FROM-JIRA-DESIGN.md")

    assert doc =~ ~r/boards \(.*section 6\.1\)/
    assert design =~ ~r/^### 6\.1 .*\n(?:(?!^###? ).*\n)*?.*board/m

    assert doc =~ ~r/saved filters \(its goal G597\)/
    assert design =~ ~r/^#### G597 .*filters/m
  end
end
