defmodule Kanban.Imports.Sources.JiraCloud.ClientTest do
  # Not async: the logging test lowers the global Logger level to :debug, as
  # Kanban.AuditLogTest does, because a per-process level does not reach below
  # the :warning level config/test.exs sets.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Sources.JiraCloud
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.JiraFixtures

  require Logger

  @email "importer@example.com"
  @token "jira-tok-W3059-do-not-log"
  @site "https://example-site.atlassian.net"

  defp connection(overrides \\ []) do
    struct!(%Connection{site_url: @site, email: @email, api_token: @token}, overrides)
  end

  defp basic_auth, do: "Basic " <> Base.encode64(@email <> ":" <> @token)

  defp json(conn, status, body) do
    conn
    |> Plug.Conn.put_status(status)
    |> Req.Test.json(body)
  end

  # The recorded 429 headers, as a server sends them (Plug wants lower-case
  # names; Req.Test.json/2 sets the content type itself).
  defp rate_limited(conn, headers \\ JiraFixtures.load!("rate_limited_429.headers")) do
    headers
    |> Enum.reject(fn {name, _value} -> String.downcase(name) == "content-type" end)
    |> Enum.reduce(conn, fn {name, value}, conn ->
      Plug.Conn.put_resp_header(conn, String.downcase(name), value)
    end)
    |> json(429, JiraFixtures.load!("rate_limited_429"))
  end

  # Answers any request, and tells the test that one was sent.
  defp stub_requests do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      send(test_pid, :requested)
      Req.Test.json(conn, JiraFixtures.load!("myself"))
    end)
  end

  defp stub_status(status, body \\ %{"errorMessages" => ["no"]}) do
    Req.Test.stub(Client, &json(&1, status, body))
  end

  # Answers myself and serverInfo from the fixtures, with `server_info`
  # replacing the recorded serverInfo when given.
  defp stub_jira(myself \\ JiraFixtures.load!("myself"), server_info \\ nil) do
    server_info = server_info || JiraFixtures.load!("server_info")

    Req.Test.stub(Client, fn conn ->
      case conn.request_path do
        "/rest/api/3/myself" -> Req.Test.json(conn, myself)
        "/rest/api/3/serverInfo" -> Req.Test.json(conn, server_info)
      end
    end)
  end

  describe "get/3" do
    test "decodes the JSON body, with basic auth and the original host on a pinned address" do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, {:request, conn})
        Req.Test.json(conn, JiraFixtures.load!("myself"))
      end)

      assert {:ok, %{"displayName" => "Test Importer"}} =
               Client.get(connection(), "/rest/api/3/myself")

      assert_received {:request, conn}
      assert conn.method == "GET"
      assert conn.host == "93.184.216.34"
      assert conn.request_path == "/rest/api/3/myself"
      assert Plug.Conn.get_req_header(conn, "host") == ["example-site.atlassian.net"]
      assert Plug.Conn.get_req_header(conn, "authorization") == [basic_auth()]
      assert Plug.Conn.get_req_header(conn, "accept") == ["application/json"]
    end

    test "sends params as the query string" do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, {:query, conn.query_string})
        Req.Test.json(conn, [])
      end)

      assert {:ok, []} =
               Client.get(connection(), "/rest/api/3/project/search", params: [maxResults: 50])

      assert_received {:query, "maxResults=50"}
    end

    test "401 maps to :unauthorized" do
      stub_status(401)
      assert Client.get(connection(), "/rest/api/3/myself") == {:error, :unauthorized}
    end

    test "403 maps to :forbidden and 404 to :not_found" do
      stub_status(403)
      assert Client.get(connection(), "/rest/api/3/myself") == {:error, :forbidden}

      stub_status(404)
      assert Client.get(connection(), "/rest/api/3/issue/X-1") == {:error, :not_found}
    end

    test "any other error status maps to {:http_status, status}" do
      stub_status(500)
      assert Client.get(connection(), "/rest/api/3/myself") == {:error, {:http_status, 500}}
    end

    test "429 with Retry-After gives {:retry_after, n}" do
      Req.Test.stub(Client, &rate_limited/1)
      assert Client.get(connection(), "/rest/api/3/myself") == {:error, {:retry_after, 1}}
    end

    test "429 with no Retry-After and no reset waits 60 seconds" do
      Req.Test.stub(Client, &rate_limited(&1, %{}))
      assert Client.get(connection(), "/rest/api/3/myself") == {:error, {:retry_after, 60}}
    end

    test "a 429 is never retried" do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, :requested)
        rate_limited(conn)
      end)

      assert {:error, {:retry_after, 1}} = Client.get(connection(), "/rest/api/3/myself")
      assert_received :requested
      refute_received :requested
    end

    test "a 200 with an HTML body (captive portal) is :invalid_response" do
      Req.Test.stub(Client, &Req.Test.html(&1, "<html><body>Sign in to the Wi-Fi</body></html>"))
      assert Client.get(connection(), "/rest/api/3/myself") == {:error, :invalid_response}
    end

    test "a 200 whose JSON is not an object or array is :invalid_response" do
      Req.Test.stub(Client, &Req.Test.json(&1, "a string"))
      assert Client.get(connection(), "/rest/api/3/myself") == {:error, :invalid_response}
    end

    test "a redirect is an error and is not followed" do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, :requested)

        conn
        |> Plug.Conn.put_resp_header("location", "https://api.media.atlassian.com/file")
        |> Plug.Conn.send_resp(303, "")
      end)

      assert Client.get(connection(), "/rest/api/3/attachment/content/1") ==
               {:error, {:redirect, 303}}

      assert_received :requested
      refute_received :requested
    end

    test "a transport error maps to {:transport, reason}" do
      Req.Test.stub(Client, &Req.Test.transport_error(&1, :timeout))
      assert Client.get(connection(), "/rest/api/3/myself") == {:error, {:transport, :timeout}}
    end

    test "a site resolving to a private address is :unsafe_url and nothing is sent" do
      stub_requests()
      conn = connection(site_url: "https://internal-site.atlassian.net")
      assert Client.get(conn, "/rest/api/3/myself") == {:error, :unsafe_url}
      refute_received :requested
    end

    # The fixture resolver gives both public hosts a public address, so only
    # the client's own host rule can refuse them.
    test "a site that is not a single-label atlassian.net host is :unsafe_url and nothing is sent" do
      stub_requests()

      for site <- [
            "https://foreign-site.example",
            "https://nested.example-site.atlassian.net",
            "http://example-site.atlassian.net",
            nil
          ] do
        conn = connection(site_url: site)
        assert Client.get(conn, "/rest/api/3/myself") == {:error, :unsafe_url}
      end

      refute_received :requested
    end

    test "a missing, blank or unreadable token or email is :token_missing" do
      for overrides <- [
            [api_token: nil],
            [api_token: ""],
            [api_token: :unreadable],
            [email: nil],
            [email: ""]
          ] do
        conn = connection(overrides)
        assert Client.get(conn, "/rest/api/3/myself") == {:error, :token_missing}
      end
    end

    test "a path that is not a REST path raises" do
      for path <- ["rest/api/3/myself", "//evil.example/x", "/rest/../x", "/rest/x?jql=a", "@x"] do
        assert_raise ArgumentError, fn -> Client.get(connection(), path) end
      end
    end

    test "no error carries the token" do
      for status <- [401, 403, 404, 500] do
        stub_status(status, %{"echo" => @token})
        {:error, reason} = Client.get(connection(), "/rest/api/3/myself")
        refute inspect(reason) =~ @token
      end
    end
  end

  describe "post/3" do
    @count_path "/rest/api/3/search/approximate-count"

    test "sends the body as JSON, with basic auth and the original host on a pinned address" do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        {:ok, raw, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:request, conn, raw})
        Req.Test.json(conn, JiraFixtures.load!("approximate_count"))
      end)

      assert Client.post(connection(), @count_path, %{"jql" => ~s|project in ("STRA")|}) ==
               {:ok, %{"count" => 40}}

      assert_received {:request, conn, raw}
      assert conn.method == "POST"
      assert conn.host == "93.184.216.34"
      assert conn.request_path == @count_path
      assert conn.query_string == ""
      assert Jason.decode!(raw) == %{"jql" => ~s|project in ("STRA")|}
      assert Plug.Conn.get_req_header(conn, "host") == ["example-site.atlassian.net"]
      assert Plug.Conn.get_req_header(conn, "authorization") == [basic_auth()]
      assert [content_type] = Plug.Conn.get_req_header(conn, "content-type")
      assert content_type =~ "application/json"
    end

    test "a 429 gives {:retry_after, n} and is never retried" do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, :requested)
        rate_limited(conn)
      end)

      assert Client.post(connection(), @count_path, %{"jql" => "x"}) ==
               {:error, {:retry_after, 1}}

      assert_received :requested
      refute_received :requested
    end

    test "a 400 maps to {:http_status, 400}, without Jira's message" do
      stub_status(400, %{"errorMessages" => ["The value 'x' does not exist"]})

      assert Client.post(connection(), @count_path, %{"jql" => "x"}) ==
               {:error, {:http_status, 400}}
    end

    test "a redirect is an error and is not followed" do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, :requested)

        conn
        |> Plug.Conn.put_resp_header("location", "https://elsewhere.example/search")
        |> Plug.Conn.send_resp(307, "")
      end)

      assert Client.post(connection(), @count_path, %{"jql" => "x"}) ==
               {:error, {:redirect, 307}}

      assert_received :requested
      refute_received :requested
    end

    test "a missing token or an unsafe site sends nothing" do
      stub_requests()

      no_token = connection(api_token: nil)
      assert Client.post(no_token, @count_path, %{}) == {:error, :token_missing}

      private_site = connection(site_url: "https://internal-site.atlassian.net")
      assert Client.post(private_site, @count_path, %{}) == {:error, :unsafe_url}

      refute_received :requested
    end

    test "a path that is not a REST path raises" do
      for path <- ["rest/api/3/search/jql", "/rest/../x", "/rest/x?jql=a"] do
        assert_raise ArgumentError, fn -> Client.post(connection(), path, %{}) end
      end
    end

    test "no error carries the token" do
      for status <- [400, 401, 403, 404, 500] do
        stub_status(status, %{"echo" => @token})
        {:error, reason} = Client.post(connection(), @count_path, %{"jql" => "x"})
        refute inspect(reason) =~ @token
      end
    end
  end

  describe "post/4" do
    test "sends the params in the query and the headers besides accept" do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, {:request, Plug.Conn.fetch_query_params(conn)})
        Req.Test.json(conn, %{"queries" => []})
      end)

      assert {:ok, %{"queries" => []}} =
               Client.post(connection(), "/rest/api/3/jql/parse", %{"queries" => ["a = b"]},
                 params: [validation: "strict"],
                 headers: [{"accept-language", "de"}]
               )

      assert_received {:request, conn}
      assert conn.query_params == %{"validation" => "strict"}
      assert Plug.Conn.get_req_header(conn, "accept-language") == ["de"]
      assert Plug.Conn.get_req_header(conn, "accept") == ["application/json"]
      assert Plug.Conn.get_req_header(conn, "authorization") == [basic_auth()]
    end
  end

  describe "download/4" do
    @describetag :tmp_dir

    setup %{tmp_dir: tmp_dir}, do: %{path: Path.join(tmp_dir, "file")}

    test "writes the body, asked for with redirect=false on a pinned address", %{path: path} do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, {:request, conn})
        Plug.Conn.send_resp(conn, 200, "file bytes")
      end)

      assert Client.download(connection(), "10019", path, 10) == {:ok, 10}
      assert File.read!(path) == "file bytes"

      assert_received {:request, conn}
      assert conn.method == "GET"
      assert conn.request_path == "/rest/api/3/attachment/content/10019"
      assert Plug.Conn.fetch_query_params(conn).query_params == %{"redirect" => "false"}
      assert Plug.Conn.get_req_header(conn, "host") == ["example-site.atlassian.net"]
      assert Plug.Conn.get_req_header(conn, "authorization") == [basic_auth()]
      assert conn.host == "93.184.216.34"
    end

    test "a body past the limit is refused and never written past it", %{path: path} do
      Req.Test.stub(Client, &Plug.Conn.send_resp(&1, 200, "file bytes"))

      assert Client.download(connection(), "10019", path, 9) == {:error, :body_too_large}
      assert File.stat!(path).size <= 9
    end

    test "an empty body is written as an empty file", %{path: path} do
      Req.Test.stub(Client, &Plug.Conn.send_resp(&1, 200, ""))

      assert Client.download(connection(), "10019", path, 9) == {:ok, 0}
      assert File.read!(path) == ""
    end

    test "a redirect is an error and is not followed", %{path: path} do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, {:requested, conn.request_path})

        conn
        |> Plug.Conn.put_resp_header("location", "https://api.media.atlassian.com/file/1/binary")
        |> Plug.Conn.send_resp(303, "moved")
      end)

      assert Client.download(connection(), "10019", path, 100) == {:error, {:redirect, 303}}
      assert_received {:requested, "/rest/api/3/attachment/content/10019"}
      refute_received {:requested, _path}
      assert File.read!(path) == ""
    end

    test "an error status maps as in get/3 and its body is not written", %{path: path} do
      for {status, reason} <- [
            {401, :unauthorized},
            {403, :forbidden},
            {404, :not_found},
            {500, {:http_status, 500}},
            {206, :invalid_response}
          ] do
        Req.Test.stub(Client, &Plug.Conn.send_resp(&1, status, "secret detail"))

        assert Client.download(connection(), "10019", path, 100) == {:error, reason}
        assert File.read!(path) == ""
      end
    end

    test "a 429 gives {:retry_after, n}, and a transport error its reason", %{path: path} do
      Req.Test.stub(Client, &rate_limited/1)
      assert {:error, {:retry_after, _}} = Client.download(connection(), "10019", path, 100)

      Req.Test.stub(Client, &Req.Test.transport_error(&1, :timeout))
      assert Client.download(connection(), "10019", path, 100) == {:error, {:transport, :timeout}}
    end

    test "nothing is sent for an id that is not a number, an unsafe site or no token",
         %{path: path} do
      stub_requests()

      for id <- ["", "1/../2", "10019?x=1", "abc", "10019\n"] do
        assert Client.download(connection(), id, path, 100) == {:error, :not_found}
      end

      unsafe = connection(site_url: "https://internal-site.atlassian.net")
      assert Client.download(unsafe, "10019", path, 100) == {:error, :unsafe_url}

      no_token = connection(api_token: nil)

      assert Client.download(no_token, "10019", path, 100) ==
               {:error, :token_missing}

      refute_received :requested
    end

    test "a file that cannot be opened sends nothing", %{tmp_dir: tmp_dir} do
      stub_requests()

      assert Client.download(connection(), "10019", Path.join(tmp_dir, "no/dir"), 100) ==
               {:error, :unwritable}

      refute_received :requested
    end
  end

  describe "retry_after/2" do
    @now ~U[2026-12-12 00:48:30Z]

    test "reads Retry-After in whole seconds" do
      assert Client.retry_after(%{"retry-after" => ["1"]}, @now) == 1
      assert Client.retry_after(%{"retry-after" => [" 7 "]}, @now) == 7
    end

    test "without a numeric Retry-After, waits until X-RateLimit-Reset" do
      assert Client.retry_after(%{"x-ratelimit-reset" => ["2026-12-12T00:49Z"]}, @now) == 30

      assert Client.retry_after(
               %{
                 "retry-after" => ["Sat, 12 Dec 2026 00:49:00 GMT"],
                 "x-ratelimit-reset" => ["2026-12-12T00:50:00Z"]
               },
               @now
             ) == 90
    end

    test "defaults to 60 seconds when neither header is usable" do
      assert Client.retry_after(%{}, @now) == 60
      assert Client.retry_after(%{"retry-after" => ["abc"]}, @now) == 60
      assert Client.retry_after(%{"x-ratelimit-reset" => ["soon"]}, @now) == 60
    end

    test "waits at least 1 second and at most an hour" do
      assert Client.retry_after(%{"retry-after" => ["0"]}, @now) == 1
      assert Client.retry_after(%{"x-ratelimit-reset" => ["2026-12-12T00:40Z"]}, @now) == 1
      assert Client.retry_after(%{"retry-after" => ["999999"]}, @now) == 3600
    end
  end

  describe "JiraCloud.test_connection/1" do
    test "test_connection/1 succeeds with the myself and serverInfo fixtures" do
      stub_jira()

      assert JiraCloud.test_connection(connection()) ==
               {:ok, %{site: "Jira", account: "Test Importer"}}
    end

    test "401 maps to :unauthorized and 403 to :forbidden" do
      stub_status(401)
      assert JiraCloud.test_connection(connection()) == {:error, :unauthorized}

      stub_status(403)
      assert JiraCloud.test_connection(connection()) == {:error, :forbidden}
    end

    test "A non-Cloud serverInfo maps to :not_cloud" do
      server_info = JiraFixtures.load!("server_info")

      for info <- [
            Map.put(server_info, "deploymentType", "Server"),
            Map.put(server_info, "deploymentType", "DataCenter"),
            Map.delete(server_info, "deploymentType")
          ] do
        stub_jira(JiraFixtures.load!("myself"), info)
        assert JiraCloud.test_connection(connection()) == {:error, :not_cloud}
      end
    end

    test "a Cloud site without a title is named by its address" do
      untitled = "server_info" |> JiraFixtures.load!() |> Map.delete("serverTitle")
      stub_jira(JiraFixtures.load!("myself"), untitled)

      assert {:ok, %{site: @site}} = JiraCloud.test_connection(connection())
    end

    test "a myself answer without a display name is :invalid_response" do
      "myself" |> JiraFixtures.load!() |> Map.delete("displayName") |> stub_jira()
      assert JiraCloud.test_connection(connection()) == {:error, :invalid_response}
    end

    test "a 429 gives {:retry_after, n}" do
      Req.Test.stub(Client, &rate_limited/1)
      assert JiraCloud.test_connection(connection()) == {:error, {:retry_after, 1}}
    end
  end

  describe "logging" do
    setup do
      original = Logger.level()
      Logger.configure(level: :debug)
      on_exit(fn -> Logger.configure(level: original) end)
    end

    test "CaptureLog shows no token or Authorization header" do
      log =
        capture_log([level: :debug], fn ->
          Logger.debug("W3059 log capture canary")

          stub_jira()
          assert {:ok, _} = JiraCloud.test_connection(connection())

          for stub <- [
                &json(&1, 401, %{}),
                &rate_limited/1,
                &Req.Test.html(&1, "<html></html>"),
                &Req.Test.transport_error(&1, :econnrefused)
              ] do
            Req.Test.stub(Client, stub)
            assert {:error, _reason} = Client.get(connection(), "/rest/api/3/myself")
          end
        end)

      # The canary shows debug logs were captured, so the refutes can fail.
      assert log =~ "W3059 log capture canary"
      refute log =~ @token
      refute log =~ Base.encode64(@email <> ":" <> @token)
      refute log =~ ~r/authorization/i
      refute log =~ "Basic "
    end

    test "an inspected connection hides the token and email" do
      refute inspect(connection()) =~ @token
      refute inspect(connection()) =~ @email
    end
  end
end
