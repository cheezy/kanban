defmodule KanbanWeb.OAuthCallbackTest do
  # GET /oauth/callback, the claimed HTTPS redirect URI's browser fallback (W2964).
  use KanbanWeb.ConnCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.DevicesFixtures

  alias Kanban.Devices.AuthorizationCode
  alias Kanban.Devices.DeviceToken
  alias Kanban.Repo

  @code "W2964codeVALUEq8Zr"
  @state "W2964stateVALUEm3Kp"
  @locales ~w(en de es fr ja pt zh)

  defp callback_path(params), do: "/oauth/callback?" <> URI.encode_query(params)

  defp https_uri, do: KanbanWeb.Endpoint.url() <> "/oauth/callback"

  defp translated(locale, msgid) do
    Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
      Gettext.gettext(KanbanWeb.Gettext, msgid)
    end)
  end

  # Every href, src, action and content attribute on the page.
  defp attribute_values(html) do
    document = LazyHTML.from_document(html)

    for attribute <- ~w(href src action content),
        element <- document |> LazyHTML.query("[#{attribute}]") |> Enum.to_list(),
        value <- LazyHTML.attribute(element, attribute),
        do: value
  end

  describe "GET /oauth/callback" do
    test "tells the person to open the app and start signing in again", %{conn: conn} do
      conn = get(conn, callback_path(%{"code" => @code, "state" => @state}))
      html = html_response(conn, 200)
      document = LazyHTML.from_document(html)

      assert document |> LazyHTML.query("#oauth-callback-title") |> LazyHTML.text() =~
               "Continue in the Stride app"

      assert document |> LazyHTML.query("#oauth-callback-message") |> LazyHTML.text() =~
               "Open the Stride app and start signing in again."
    end

    test "never echoes the code or the state, in the text or any link", %{conn: conn} do
      conn = get(conn, callback_path(%{"code" => @code, "state" => @state}))
      html = html_response(conn, 200)

      refute html =~ @code
      refute html =~ @state
      refute html =~ "W2964"

      for value <- attribute_values(html) do
        refute value =~ "code=", value
        refute value =~ "state=", value
      end

      for {_name, value} <- conn.resp_headers do
        refute value =~ @code
        refute value =~ @state
      end
    end

    test "never reflects a crafted state, however long or marked up", %{conn: conn} do
      crafted = ~s|<script>alert("W2964")</script>| <> String.duplicate("s", 4000)

      conn =
        get(conn, callback_path(%{"code" => String.duplicate("c", 4000), "state" => crafted}))

      html = html_response(conn, 200)

      refute html =~ "alert("
      refute html =~ "&lt;script&gt;"
      refute html =~ String.duplicate("c", 100)
      refute html =~ String.duplicate("s", 100)
    end

    test "shows the same page with no query at all", %{conn: conn} do
      conn = get(conn, ~p"/oauth/callback")

      assert html_response(conn, 200) =~ "Continue in the Stride app"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "shows the same page to a signed-in person, without redirecting", %{conn: conn} do
      conn =
        conn
        |> log_in_user(user_fixture())
        |> get(callback_path(%{"code" => @code, "state" => @state}))

      assert html_response(conn, 200) =~ "Continue in the Stride app"
    end

    test "sends no-store, no-referrer, noindex and a same-origin policy", %{conn: conn} do
      conn = get(conn, callback_path(%{"code" => @code, "state" => @state}))

      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert get_resp_header(conn, "pragma") == ["no-cache"]
      assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
      assert get_resp_header(conn, "x-robots-tag") == ["noindex, nofollow"]
      assert html_response(conn, 200) =~ ~s(<meta name="robots" content="noindex, nofollow">)

      [policy] = get_resp_header(conn, "content-security-policy")
      assert policy =~ "default-src 'self';"
      assert policy =~ "form-action 'self';"

      # Every source the policy allows is this origin or an inline/nonce
      # keyword: nothing loads from another origin.
      sources =
        policy
        |> String.split(";", trim: true)
        |> Enum.flat_map(&(&1 |> String.split() |> tl()))

      for source <- sources do
        assert source in ~w('self' 'none' 'unsafe-inline' data: blob:) or
                 String.starts_with?(source, "'nonce-"),
               "unexpected source #{source}"
      end
    end

    test "the page loads nothing from another origin", %{conn: conn} do
      html = conn |> get(~p"/oauth/callback") |> html_response(200)
      document = LazyHTML.from_document(html)

      for attribute <- ~w(src href),
          element <-
            document |> LazyHTML.query("script[src], link[href], img[src]") |> Enum.to_list(),
          value <- LazyHTML.attribute(element, attribute) do
        # A root-relative path, or this origin's own absolute URL (the
        # canonical link).
        same_origin? =
          String.starts_with?(value, KanbanWeb.Endpoint.url() <> "/") or
            (String.starts_with?(value, "/") and not String.starts_with?(value, "//"))

        assert same_origin?, "external resource #{value}"
      end
    end

    test "reads correctly in all seven locales", %{conn: conn} do
      for locale <- @locales do
        html =
          conn
          |> recycle()
          |> Plug.Test.init_test_session(locale: locale)
          |> get(callback_path(%{"code" => @code, "state" => @state}))
          |> html_response(200)

        heading = translated(locale, "Continue in the Stride app")
        message = translated(locale, "Open the Stride app and start signing in again.")

        assert html =~ Phoenix.HTML.html_escape(heading) |> Phoenix.HTML.safe_to_string(),
               locale

        assert html =~ Phoenix.HTML.html_escape(message) |> Phoenix.HTML.safe_to_string(),
               locale

        if locale != "en" do
          refute heading == "Continue in the Stride app", "#{locale} heading is untranslated"
          refute message == "Open the Stride app and start signing in again.", locale
        end
      end
    end

    test "redeems nothing: the app can still exchange the code afterwards", %{conn: conn} do
      scope = user_scope_fixture()
      code = authorization_code_fixture(scope, %{redirect_uri: https_uri()})

      stored_before =
        Repo.get_by!(AuthorizationCode, code_hash: DeviceToken.hash_token(code.code))

      count_before = Repo.aggregate(AuthorizationCode, :count)

      page = get(conn, callback_path(%{"code" => code.code, "state" => @state}))
      assert html_response(page, 200)
      refute page.resp_body =~ code.code

      # The page wrote nothing: the code is still there and still unused.
      assert Repo.aggregate(AuthorizationCode, :count) == count_before
      stored_after = Repo.get_by!(AuthorizationCode, code_hash: DeviceToken.hash_token(code.code))
      assert stored_after.used_at == nil
      assert stored_after.used_at == stored_before.used_at

      token =
        build_conn()
        |> put_req_header("accept", "application/json")
        |> post(~p"/oauth/token", %{
          "grant_type" => "authorization_code",
          "client_id" => code.client_id,
          "code" => code.code,
          "code_verifier" => valid_code_verifier(),
          "redirect_uri" => https_uri(),
          "platform" => "ios",
          "device_class" => "phone",
          "model" => "iPhone15,2",
          "os_version" => "18.1",
          "app_version" => "1.0.0 (42)",
          "locale" => "en-GB",
          "time_zone" => "Europe/London",
          "approval_public_key" => valid_approval_public_key()
        })

      assert %{"access_token" => access_token} = json_response(token, 200)
      assert is_binary(access_token)
    end
  end

  describe "the route" do
    test "is routed with log: false, so the router logs no parameters" do
      assert %{plug: KanbanWeb.OAuthController, plug_opts: :callback, log: false} =
               Phoenix.Router.route_info(KanbanWeb.Router, "GET", "/oauth/callback", "")
    end
  end

  describe "other requests to /oauth/callback" do
    test "HEAD answers like GET, with no body", %{conn: conn} do
      conn = head(conn, callback_path(%{"code" => @code, "state" => @state}))

      assert conn.status == 200
      assert conn.resp_body == ""
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
    end

    test "a wrong verb or a path under it is the browser's 404, still no-store" do
      for {label, request} <- [
            {"POST", &post(&1, "/oauth/callback", %{"code" => @code, "state" => @state})},
            {"PUT", &put(&1, "/oauth/callback")},
            {"an unrouted path under it", &get(&1, "/oauth/callback/extra")}
          ] do
        conn = request.(build_conn())

        assert conn.status == 404, label
        assert get_resp_header(conn, "content-type") == ["text/html; charset=utf-8"], label
        assert get_resp_header(conn, "cache-control") == ["no-store"], label
        refute conn.resp_body =~ @code, label
      end
    end

    test "a malformed query is the browser's 400, still no-store" do
      {400, headers, body} =
        assert_error_sent 400, fn ->
          get(build_conn(), "/oauth/callback?code=#{@code}&state=%FF")
        end

      headers = Map.new(headers)
      assert headers["content-type"] == "text/html; charset=utf-8"
      assert headers["cache-control"] == "no-store"
      refute body =~ @code
    end
  end
end

defmodule KanbanWeb.OAuthCallbackLogTest do
  # The router's debug log of the callback (W2964). Not async: it lowers
  # Phoenix.Logger's level for the whole VM while it runs. The test env's
  # primary level is :warning, which a process level does not override, so
  # the module level is what lets the router's Parameters line through.
  use KanbanWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  @code "W2964codeVALUEq8Zr"
  @state "W2964stateVALUEm3Kp"

  setup do
    Logger.put_module_level(Phoenix.Logger, :debug)
    on_exit(fn -> Logger.delete_module_level(Phoenix.Logger) end)
  end

  test "logs the callback's path but never its code or state" do
    log =
      capture_log([level: :debug], fn ->
        # The control: a route that logs its parameters shows they reach
        # this capture, so a missing log: false would fail below.
        get(build_conn(), "/users/log-in?probe=W2964controlVALUE")

        get(
          build_conn(),
          "/oauth/callback?" <> URI.encode_query(%{"code" => @code, "state" => @state})
        )
      end)

    assert log =~ "W2964controlVALUE"
    assert log =~ "GET /oauth/callback"
    refute log =~ @code
    refute log =~ @state
  end
end
