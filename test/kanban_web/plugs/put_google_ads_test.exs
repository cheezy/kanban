defmodule KanbanWeb.Plugs.PutGoogleAdsTest do
  @moduledoc """
  The Google Ads CSP widening (W2945): only `/`, `/pricing`, `/resources`,
  `/users/register` and `/users/confirmation-pending` get the Google origins,
  and only when `KanbanWeb.GoogleAds.enabled?/1` is true.

  Google Ads and Umami are configured with fake values through the
  application environment, so the module is not async; every test restores
  the environment it found.
  """
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias KanbanWeb.GoogleAds
  alias KanbanWeb.Plugs.CspNonce
  alias KanbanWeb.Plugs.PutGoogleAds

  @flag :google_ads_conversion
  @config [tag_id: "AW-123456789", signup_conversion_label: "AbC-12_xyz"]
  @landing_pages ["/", "/pricing", "/resources", "/users/register", "/users/confirmation-pending"]
  @other_pages [
    "/resources/getting-started",
    "/product",
    "/about",
    "/privacy",
    "/demo",
    "/users/log-in"
  ]
  @google_hosts ~r/google|doubleclick/

  setup do
    saved = for key <- [:google_ads, :umami], do: {key, Application.fetch_env(:kanban, key)}

    on_exit(fn ->
      for {key, value} <- saved do
        case value do
          {:ok, value} -> Application.put_env(:kanban, key, value)
          :error -> Application.delete_env(:kanban, key)
        end
      end
    end)

    Application.delete_env(:kanban, :google_ads)
    Application.delete_env(:kanban, :umami)
    :ok
  end

  defp enable do
    Application.put_env(:kanban, :google_ads, @config)
    :ok = FeatureFlags.enable_for_everyone(@flag)
  end

  defp csp(conn) do
    [header] = get_resp_header(conn, "content-security-policy")
    header
  end

  defp nonce_of(policy) do
    [_, nonce] = Regex.run(~r/'nonce-([A-Za-z0-9_-]+)'/, policy)
    nonce
  end

  defp directives(policy) do
    policy
    |> String.split(";", trim: true)
    |> Map.new(fn directive ->
      [name | sources] = String.split(directive)
      {name, sources}
    end)
  end

  defp pipe_through(%{verb: verb, path: path}) do
    method = verb |> Atom.to_string() |> String.upcase()

    case Phoenix.Router.route_info(KanbanWeb.Router, method, path, "") do
      %{pipe_through: pipes} -> pipes
      _ -> []
    end
  end

  defp browser_conn(scope) do
    build_conn()
    |> CspNonce.call([])
    |> Plug.Conn.assign(:current_scope, scope)
  end

  describe "init/1 and call/2" do
    test "init/1 passes its options through" do
      assert PutGoogleAds.init(foo: :bar) == [foo: :bar]
    end

    test "when enabled, assigns :google_ads and widens the policy for the assigned nonce" do
      enable()
      conn = browser_conn(nil)
      nonce = conn.assigns.csp_nonce

      conn = PutGoogleAds.call(conn, [])

      assert conn.assigns.google_ads == true
      assert csp(conn) == CspNonce.policy(nonce, GoogleAds.csp_sources())
    end

    test "with the flag off, no widening and no :google_ads assign" do
      Application.put_env(:kanban, :google_ads, @config)
      conn = browser_conn(nil)
      before = csp(conn)

      conn = PutGoogleAds.call(conn, [])

      refute Map.has_key?(conn.assigns, :google_ads)
      assert csp(conn) == before
    end

    test "unconfigured or malformed, no widening even with the flag on" do
      :ok = FeatureFlags.enable_for_everyone(@flag)

      for config <- [nil, Keyword.put(@config, :tag_id, "GTM-ABC123")] do
        if config,
          do: Application.put_env(:kanban, :google_ads, config),
          else: Application.delete_env(:kanban, :google_ads)

        conn = browser_conn(nil)
        before = csp(conn)
        conn = PutGoogleAds.call(conn, [])

        refute Map.has_key?(conn.assigns, :google_ads)
        assert csp(conn) == before
      end
    end

    test "follows the flag for a signed-in visitor's scope" do
      Application.put_env(:kanban, :google_ads, @config)
      user = user_fixture()
      :ok = FeatureFlags.enable_for_user(@flag, user)

      assert browser_conn(Scope.for_user(user))
             |> PutGoogleAds.call([])
             |> Map.get(:assigns)
             |> Map.get(:google_ads)

      refute browser_conn(nil)
             |> PutGoogleAds.call([])
             |> Map.get(:assigns)
             |> Map.has_key?(:google_ads)
    end
  end

  describe "routes" do
    test "the five landing pages get exactly the Google origins when enabled", %{conn: conn} do
      enable()

      for path <- @landing_pages do
        policy = conn |> get(path) |> csp()

        assert policy == policy |> nonce_of() |> CspNonce.policy(GoogleAds.csp_sources()),
               "#{path} was not widened"
      end
    end

    test "every other page never carries Google origins when enabled", %{conn: conn} do
      enable()

      for path <- @other_pages do
        policy = conn |> get(path) |> csp()

        refute policy =~ @google_hosts, "#{path} carries a Google origin"
        assert policy == policy |> nonce_of() |> CspNonce.policy(), "#{path} changed its policy"
      end
    end

    test "a failed POST /users/register keeps a valid, unwidened policy, and the page it returns to is widened",
         %{conn: conn} do
      enable()

      conn = post(conn, ~p"/users/register", %{"user" => %{"email" => "nobody"}})
      policy = csp(conn)

      assert redirected_to(conn) == ~p"/users/register"
      assert policy == policy |> nonce_of() |> CspNonce.policy()

      widened = conn |> recycle() |> get(~p"/users/register") |> csp()
      assert widened == widened |> nonce_of() |> CspNonce.policy(GoogleAds.csp_sources())
    end

    test "with Google Ads disabled, the landing pages keep the default policy", %{conn: conn} do
      Application.put_env(:kanban, :google_ads, @config)

      for path <- @landing_pages do
        policy = conn |> get(path) |> csp()

        assert policy == policy |> nonce_of() |> CspNonce.policy(), "#{path} was widened"
      end
    end

    test "a signed-in visitor is widened on / and /resources but not on settings or a board",
         %{conn: conn} do
      enable()
      %{conn: conn} = register_and_log_in_user(%{conn: conn})

      for path <- ["/", "/resources"] do
        assert conn |> get(path) |> csp() =~ "https://www.googletagmanager.com", path
      end

      for path <- ["/users/settings", "/boards"] do
        refute conn |> get(path) |> csp() =~ @google_hosts, path
      end
    end

    test "with Umami also configured, connect-src lists 'self', Umami and Google once each",
         %{conn: conn} do
      enable()

      Application.put_env(:kanban, :umami,
        script_url: "https://umami.example.test/script.js",
        website_id: "0b4c2a3e-1f2d-4c5b-8a9e-7d6f5e4c3b2a",
        host_url: "https://collect.example.test"
      )

      policy = conn |> get(~p"/pricing") |> csp()
      widened = directives(policy)

      assert widened["connect-src"] == [
               "'self'",
               "https://collect.example.test",
               "https://www.google.com",
               "https://googleads.g.doubleclick.net",
               "https://www.googleadservices.com",
               "https://www.googletagmanager.com"
             ]

      assert widened["script-src"] == [
               "'self'",
               "'nonce-#{nonce_of(policy)}'",
               "https://umami.example.test",
               "https://www.googletagmanager.com"
             ]
    end

    test "only the five landing GET routes pipe through :put_google_ads" do
      piped =
        for route <- Phoenix.Router.routes(KanbanWeb.Router),
            :put_google_ads in pipe_through(route),
            do: {route.verb, route.path}

      assert Enum.sort(piped) == @landing_pages |> Enum.map(&{:get, &1}) |> Enum.sort()
    end
  end
end
