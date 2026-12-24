defmodule Kanban.Imports.Sources.JiraCloud.JqlCheckTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Jql
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Imports.Sources.JiraCloud.JqlCheck

  @parsed %{"structure" => %{"where" => %{"clauses" => []}}}

  defp connection do
    %Connection{
      site_url: "https://example-site.atlassian.net",
      email: "importer@example.com",
      api_token: "jira-tok-W3204"
    }
  end

  # Answers each query with the entry of `answers` in its place, and sends the
  # test the request and the queries.
  defp stub_parse(answers, status \\ 200) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      {:ok, raw, conn} = Plug.Conn.read_body(conn)
      conn = Plug.Conn.fetch_query_params(conn)
      send(test_pid, {:parse, conn, Jason.decode!(raw)["queries"]})

      conn |> Plug.Conn.put_status(status) |> Req.Test.json(%{"queries" => answers})
    end)
  end

  defp header(conn, name), do: Plug.Conn.get_req_header(conn, name)

  describe "check/3" do
    test "asks Jira's strict parser about the condition, in one request" do
      stub_parse([@parsed])

      assert JqlCheck.check(connection(), " labels = api ", "en") == {:ok, []}

      assert_received {:parse, conn, ["labels = api"]}
      assert {conn.method, conn.request_path} == {"POST", "/rest/api/3/jql/parse"}
      assert conn.query_params == %{"validation" => "strict"}
      assert header(conn, "accept") == ["application/json"]
      refute_received {:parse, _conn, _queries}
    end

    test "sends the text as typed too when an ORDER BY was dropped, and tells its errors" do
      stub_parse([@parsed, %{"errors" => ["Field 'nope' does not exist."]}])

      assert JqlCheck.check(connection(), "labels = api ORDER BY nope", "en") ==
               {:error, {:jql, {:refused, ["Field 'nope' does not exist."]}}}

      assert_received {:parse, _conn, ["labels = api", "labels = api ORDER BY nope"]}
    end

    test "asks about the text on its own, so text only closed by the wrapping is refused" do
      stub_parse([%{"errors" => ["Error in the JQL Query: ')'"]}])

      assert {:error, {:jql, {:refused, [_message]}}} =
               JqlCheck.check(connection(), "a = 1) OR (b = 2", "en")

      assert_received {:parse, _conn, ["a = 1) OR (b = 2"]}
    end

    test "returns the warnings of a query Jira can read" do
      stub_parse([Map.merge(@parsed, %{"errors" => [], "warnings" => ["No project 'X'."]})])

      assert JqlCheck.check(connection(), "project = X", "en") == {:ok, ["No project 'X'."]}
    end

    test "refuses an answer that is not one condition, whatever the errors say" do
      for answer <- [
            %{},
            %{"structure" => nil},
            %{"structure" => %{"orderBy" => %{"fields" => []}}},
            %{"structure" => %{"where" => %{}, "orderBy" => %{"fields" => []}}}
          ] do
        stub_parse([answer])

        assert JqlCheck.check(connection(), "labels = api", "en") ==
                 {:error, {:jql, {:refused, []}}},
               inspect(answer)
      end
    end

    test "an answer that is not what Jira sends is an invalid response" do
      for answers <- [[], [@parsed, @parsed], ["x"], [nil]] do
        stub_parse(answers)

        assert JqlCheck.check(connection(), "labels = api", "en") == {:error, :invalid_response},
               inspect(answers)
      end
    end

    test "a 400 refuses the query, and any other failure is the client's error" do
      stub_parse([], 400)

      assert JqlCheck.check(connection(), "labels = api", "en") ==
               {:error, {:jql, {:refused, []}}}

      stub_parse([], 401)
      assert JqlCheck.check(connection(), "labels = api", "en") == {:error, :unauthorized}
    end

    test "sends nothing for text that cannot be a condition" do
      stub_parse([@parsed])

      for {typed, reason} <- [
            {" ", :blank},
            {nil, :blank},
            {"ORDER BY key", :only_order},
            {"a = \0", :unreadable},
            {String.duplicate("a", Jql.max_length() + 1), :too_long}
          ] do
        assert JqlCheck.check(connection(), typed, "en") == {:error, {:jql, reason}}
      end

      refute_received {:parse, _conn, _queries}
    end

    test "gives at most five messages, each one line, without repeats, and marks what it cut" do
      long = "Error:\n\tline 2\u202E " <> String.duplicate("x", 600) <> " is not a field."
      messages = [long, "same", "same", " ", 3 | Enum.map(1..9, &"m#{&1}")]
      stub_parse([%{"errors" => messages}])

      assert {:error, {:jql, {:refused, shown}}} = JqlCheck.check(connection(), "a", "en")

      assert ["Error: line 2 x" <> _rest = first, "same", "m1", "m2", "m3", "…"] = shown
      assert first =~ "x … x"
      assert String.ends_with?(first, "x is not a field.")
      assert String.length(first) == 503
    end

    test "five messages of the most a message may have are given whole" do
      messages = Enum.map(1..5, &(String.duplicate("x", 499) <> "#{&1}"))
      stub_parse([%{"errors" => messages}])

      assert JqlCheck.check(connection(), "a", "en") == {:error, {:jql, {:refused, messages}}}
    end

    test "Every Locale: asks for the errors in the importer's language" do
      named = %{"pt" => "pt-BR, pt;q=0.9", "zh" => "zh-CN, zh;q=0.9"}
      stub_parse([@parsed])

      for locale <- Gettext.known_locales(KanbanWeb.Gettext) do
        assert {:ok, []} = JqlCheck.check(connection(), "a = b", locale)

        assert_received {:parse, conn, _queries}
        assert header(conn, "accept-language") == [Map.get(named, locale, locale)]
        assert header(conn, "x-force-accept-language") == ["true"]
      end
    end

    test "a locale that is not one is not put in a header" do
      stub_parse([@parsed])
      assert {:ok, []} = JqlCheck.check(connection(), "a = b", "en\r\nx: y")

      assert_received {:parse, conn, _queries}
      assert header(conn, "accept-language") == []
    end
  end
end
