defmodule Kanban.PinnedHttpTest do
  use ExUnit.Case, async: true

  alias Kanban.PinnedHttp

  @public {93, 184, 216, 34}
  @private {10, 0, 0, 1}

  defp resolver(addresses), do: fn _host -> {:ok, addresses} end

  defp public, do: [resolver: resolver([@public])]

  # Every request goes through the Req.Test plug, so nothing leaves the machine.
  defp req_options(extra \\ []),
    do: Keyword.merge([plug: {Req.Test, PinnedHttp}, retry: false], extra)

  describe "pin/2" do
    test "PinnedHttp sends to the approved address with the original Host header" do
      assert {:ok, options} =
               PinnedHttp.pin("https://jira.example.com/rest/api/3/search", public())

      assert options[:url] == "https://93.184.216.34/rest/api/3/search"
      assert options[:headers] == [{"host", "jira.example.com"}]
      assert options[:connect_options] == [hostname: "jira.example.com"]
      assert options[:redirect] == false
    end

    test "keeps a non-default port in the URL and the Host header" do
      assert {:ok, options} = PinnedHttp.pin("https://jira.example.com:8443/x?a=1", public())

      assert options[:url] == "https://93.184.216.34:8443/x?a=1"
      assert options[:headers] == [{"host", "jira.example.com:8443"}]
    end

    test "prefers an IPv4 address and brackets an IPv6 one" do
      v6 = {0x2606, 0x4700, 0, 0, 0, 0, 0, 1}

      assert {:ok, options} =
               PinnedHttp.pin("https://jira.example.com/x", resolver: resolver([v6, @public]))

      assert options[:url] == "https://93.184.216.34/x"

      assert {:ok, options} =
               PinnedHttp.pin("https://jira.example.com/x", resolver: resolver([v6]))

      assert options[:url] == "https://[2606:4700::1]/x"
      assert options[:headers] == [{"host", "jira.example.com"}]
    end

    test "PinnedHttp refuses an http URL" do
      # The test environment does not set force_ssl, so UrlGuard's own default
      # would allow http here: this proves allow_http: false is passed.
      assert {:error, :unsafe_url} = PinnedHttp.pin("http://jira.example.com/x", public())
    end

    test "PinnedHttp refuses a host resolving to a private address" do
      assert {:error, :unsafe_url} =
               PinnedHttp.pin("https://jira.example.com/x", resolver: resolver([@private]))
    end

    test "refuses loopback, by resolution and as a literal" do
      assert {:error, :unsafe_url} =
               PinnedHttp.pin("https://jira.example.com/x", resolver: resolver([{127, 0, 0, 1}]))

      assert {:error, :unsafe_url} =
               PinnedHttp.pin("https://jira.example.com/x",
                 resolver: resolver([{0, 0, 0, 0, 0, 0, 0, 1}])
               )

      assert {:error, :unsafe_url} = PinnedHttp.pin("https://127.0.0.1/x", public())
      assert {:error, :unsafe_url} = PinnedHttp.pin("https://[::1]/x", public())
    end

    test "refuses a host that resolves to both a public and a private address" do
      assert {:error, :unsafe_url} =
               PinnedHttp.pin("https://jira.example.com/x",
                 resolver: resolver([@public, @private])
               )

      assert {:error, :unsafe_url} =
               PinnedHttp.pin("https://jira.example.com/x",
                 resolver: resolver([@private, @public])
               )
    end

    test "refuses an unresolvable host and a URL that is not a string" do
      assert {:error, :unsafe_url} =
               PinnedHttp.pin("https://jira.example.com/x",
                 resolver: fn _ -> {:error, :nxdomain} end
               )

      assert {:error, :unsafe_url} = PinnedHttp.pin(nil, public())
    end
  end

  describe "request/3" do
    test "PinnedHttp sends to the approved address with the original Host header" do
      test_pid = self()

      Req.Test.stub(PinnedHttp, fn conn ->
        send(
          test_pid,
          {:request, conn.host, conn.request_path, Plug.Conn.get_req_header(conn, "host")}
        )

        Plug.Conn.send_resp(conn, 200, "ok")
      end)

      assert {:ok, %Req.Response{status: 200, body: "ok"}} =
               PinnedHttp.request(
                 "https://jira.example.com/rest/api/3/myself",
                 req_options(),
                 public()
               )

      assert_received {:request, "93.184.216.34", "/rest/api/3/myself", ["jira.example.com"]}
    end

    test "keeps the caller's headers but never its url, base_url, redirect or host header" do
      test_pid = self()

      Req.Test.stub(PinnedHttp, fn conn ->
        send(
          test_pid,
          {:request, conn.host, Plug.Conn.get_req_header(conn, "host"),
           Plug.Conn.get_req_header(conn, "accept")}
        )

        Plug.Conn.send_resp(conn, 200, "")
      end)

      options =
        req_options(
          url: "https://internal.example.com/",
          base_url: "https://internal.example.com",
          redirect: true,
          headers: [{"accept", "application/json"}, {"Host", "internal.example.com"}]
        )

      assert {:ok, %Req.Response{status: 200}} =
               PinnedHttp.request("https://jira.example.com/x", options, public())

      assert_received {:request, "93.184.216.34", ["jira.example.com"], ["application/json"]}
    end

    test "PinnedHttp returns an error on a 302" do
      test_pid = self()

      Req.Test.stub(PinnedHttp, fn conn ->
        send(test_pid, {:request, conn.request_path})

        conn
        |> Plug.Conn.put_resp_header("location", "https://jira.example.com/elsewhere")
        |> Plug.Conn.send_resp(302, "")
      end)

      assert {:error, {:redirect, 302}} =
               PinnedHttp.request("https://jira.example.com/x", req_options(), public())

      # The redirect was not followed: one request, to the original path.
      assert_received {:request, "/x"}
      refute_received {:request, _path}
    end

    test "every 3xx status is an error, even when the caller asks to follow redirects" do
      for status <- [301, 303, 307, 308] do
        Req.Test.stub(PinnedHttp, fn conn ->
          conn
          |> Plug.Conn.put_resp_header("location", "https://jira.example.com/elsewhere")
          |> Plug.Conn.send_resp(status, "")
        end)

        assert {:error, {:redirect, ^status}} =
                 PinnedHttp.request(
                   "https://jira.example.com/x",
                   req_options(redirect: true),
                   public()
                 )
      end
    end

    test "sends nothing when the check refuses the URL" do
      Req.Test.stub(PinnedHttp, fn _conn -> flunk("must not send a request") end)

      assert {:error, :unsafe_url} =
               PinnedHttp.request("http://jira.example.com/x", req_options(), public())

      assert {:error, :unsafe_url} =
               PinnedHttp.request("https://jira.example.com/x", req_options(),
                 resolver: resolver([@public, @private])
               )
    end

    test "returns a non-redirect error response as a response" do
      Req.Test.stub(PinnedHttp, &Plug.Conn.send_resp(&1, 404, "missing"))

      assert {:ok, %Req.Response{status: 404, body: "missing"}} =
               PinnedHttp.request("https://jira.example.com/x", req_options(), public())
    end

    test "a redirect is an error even with Req's deprecated follow_redirects: true" do
      test_pid = self()

      Req.Test.stub(PinnedHttp, fn conn ->
        send(test_pid, {:request, conn.request_path})

        conn
        |> Plug.Conn.put_resp_header("location", "https://jira.example.com/elsewhere")
        |> Plug.Conn.send_resp(302, "")
      end)

      assert {:error, {:redirect, 302}} =
               PinnedHttp.request(
                 "https://jira.example.com/x",
                 req_options(follow_redirects: true),
                 public()
               )

      assert_received {:request, "/x"}
      refute_received {:request, _path}
    end
  end

  describe "request_options/2" do
    setup do
      {:ok, pinned} = PinnedHttp.pin("https://jira.example.com/x", public())
      %{pinned: pinned}
    end

    test "drops the options that would reach another address or follow a redirect", %{
      pinned: pinned
    } do
      options =
        PinnedHttp.request_options(pinned,
          follow_redirects: true,
          unix_socket: "/tmp/socket",
          finch_request: fn request, finch_request, finch_name, finch_options ->
            {request, finch_request, finch_name, finch_options}
          end,
          finch: Kanban.SomeOtherFinch,
          adapter: fn request -> {request, Req.Response.new(status: 200)} end,
          plugins: [:some_plugin],
          base_url: "https://internal.example.com",
          url: "https://internal.example.com/",
          redirect: true,
          receive_timeout: 1_000
        )

      for key <- [
            :follow_redirects,
            :unix_socket,
            :finch_request,
            :finch,
            :adapter,
            :plugins,
            :base_url
          ] do
        refute Keyword.has_key?(options, key), "#{key} was kept"
      end

      assert options[:redirect] == false
      assert options[:url] == "https://93.184.216.34/x"
      assert options[:receive_timeout] == 1_000
    end

    test "keeps the options a request needs", %{pinned: pinned} do
      into = fn {:data, _data}, acc -> {:cont, acc} end

      options =
        PinnedHttp.request_options(pinned,
          method: :get,
          params: [startAt: 50],
          auth: {:basic, "user:token"},
          retry: false,
          into: into,
          plug: {Req.Test, PinnedHttp}
        )

      assert options[:method] == :get
      assert options[:params] == [startAt: 50]
      assert options[:auth] == {:basic, "user:token"}
      assert options[:retry] == false
      assert options[:into] == into
      assert options[:plug] == {Req.Test, PinnedHttp}
    end

    test "keeps only the safe connect_options and always the pinned host name", %{
      pinned: pinned
    } do
      options =
        PinnedHttp.request_options(pinned,
          connect_options: [
            timeout: 5_000,
            protocols: [:http1],
            proxy: {:http, "proxy.example.com", 8080, []},
            proxy_headers: [{"proxy-authorization", "x"}],
            hostname: "internal.example.com"
          ]
        )

      assert Enum.sort(options[:connect_options]) ==
               Enum.sort(timeout: 5_000, protocols: [:http1], hostname: "jira.example.com")
    end
  end
end
