defmodule Kanban.JiraStub do
  @moduledoc """
  A `Req.Test` stub of Jira Cloud for the import tests that run the fetch.

  `stub/1` routes every request the Jira client makes to `answer.(method,
  path, payload)`, `payload` being the query params of a GET and the decoded
  JSON body of a POST, and sends the test `{:jira, method, path, payload}`
  for each request. The answer is a body (sent as a 200), `{status, body}`,
  or `:rate_limited` for the recorded 429 with its headers. `requests/0`
  collects the requests seen so far, in order.

  `fetch_answer/2` answers everything a fetch asks: the field catalogue, the
  priorities, the statuses, the approximate count, the search pages by their
  `nextPageToken` (nil for the first), and the recorded comment and
  changelog pages of the cut-short issue.
  """

  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.JiraFixtures

  @doc "Routes the Jira client's requests in this test to `answer`."
  def stub(answer) when is_function(answer, 3) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      {payload, conn} = payload(conn)
      send(test_pid, {:jira, conn.method, conn.request_path, payload})
      respond(conn, answer.(conn.method, conn.request_path, payload))
    end)
  end

  @doc """
  Stubs a whole fetch over the two-page search (`two_pages/0`), with
  `overrides` as for `fetch_answer/2`.
  """
  def stub_fetch(overrides \\ %{}), do: stub_pages(two_pages(), overrides)

  @doc "Stubs a whole fetch over `pages`, with `overrides` as for `fetch_answer/2`."
  def stub_pages(pages, overrides \\ %{}), do: pages |> fetch_answer(overrides) |> stub()

  @doc "Every request the stub has seen and not yet collected, in order."
  def requests(acc \\ []) do
    receive do
      {:jira, method, path, payload} -> requests([{method, path, payload} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  @doc """
  The two-page search: the recorded first page, whose token leads to the
  recorded last page (12 issues in all).
  """
  def two_pages do
    page_1 = JiraFixtures.load!("search_jql_page_1")
    %{nil => page_1, page_1["nextPageToken"] => JiraFixtures.load!("search_jql_last_page")}
  end

  @doc """
  An answer for a whole fetch. `pages` maps a page token (nil for the first
  page) to the search answer; `overrides` maps `{method, path}` or
  `{:search, token}` to an answer that replaces the default, and may give
  `:count`.
  """
  def fetch_answer(pages, overrides \\ %{}) do
    fn method, path, payload ->
      key = if path == "/rest/api/3/search/jql", do: {:search, payload["nextPageToken"]}

      cond do
        key && Map.has_key?(overrides, key) ->
          answer_override(overrides[key], payload)

        Map.has_key?(overrides, {method, path}) ->
          answer_override(overrides[{method, path}], payload)

        true ->
          default(method, path, payload, pages, Map.get(overrides, :count, 12))
      end
    end
  end

  defp answer_override(fun, payload) when is_function(fun, 1), do: fun.(payload)
  defp answer_override(answer, _payload), do: answer

  defp default("GET", "/rest/api/3/field", _payload, _pages, _count),
    do: JiraFixtures.load!("field")

  defp default("GET", "/rest/api/3/priority/search", _payload, _pages, _count),
    do: JiraFixtures.load!("priority_search")

  defp default("GET", "/rest/api/3/status", _payload, _pages, _count),
    do: JiraFixtures.load!("status")

  defp default("POST", "/rest/api/3/search/approximate-count", _payload, _pages, count),
    do: %{"count" => count}

  defp default("POST", "/rest/api/3/search/jql", payload, pages, _count),
    do: Map.fetch!(pages, payload["nextPageToken"])

  defp default("GET", "/rest/api/3/issue/" <> rest, payload, _pages, _count) do
    cond do
      String.ends_with?(rest, "/comment") -> comment_page(payload["startAt"])
      String.ends_with?(rest, "/changelog") -> changelog_page(payload["startAt"])
    end
  end

  # The recorded comment pages hold comments 0-49 and 50-59 of 60.
  defp comment_page(start_at) do
    start_at = String.to_integer(start_at)

    [first, second] = [
      JiraFixtures.load!("issue_comment_page_1"),
      JiraFixtures.load!("issue_comment_page_2")
    ]

    comments = Enum.drop(first["comments"] ++ second["comments"], start_at)
    %{"startAt" => start_at, "maxResults" => 100, "total" => 60, "comments" => comments}
  end

  defp changelog_page("0"), do: JiraFixtures.load!("issue_changelog_page_1")
  defp changelog_page("100"), do: JiraFixtures.load!("issue_changelog_page_2")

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
end
