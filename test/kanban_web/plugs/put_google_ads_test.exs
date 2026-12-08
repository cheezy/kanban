defmodule KanbanWeb.Plugs.PutGoogleAdsTest do
  @moduledoc """
  The ad vendors' CSP widening: only `/`, `/pricing`, `/resources`,
  `/users/register` and `/users/confirmation-pending` get the Google origins
  (W2945) and the Meta Pixel origins (W3021), each only when its vendor is
  enabled, merged into one header when both are.

  Google Ads, the Meta Pixel and Umami are configured with fake values through the
  application environment, so the module is not async; every test restores
  the environment it found.
  """
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias KanbanWeb.GoogleAds
  alias KanbanWeb.GoogleAdsConsent
  alias KanbanWeb.MetaPixel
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
  @meta_flag :meta_pixel_conversion
  @meta_config [pixel_id: "1234567890"]
  @meta_hosts ~r/facebook/

  setup do
    saved =
      for key <- [:google_ads, :umami, :meta_pixel],
          do: {key, Application.fetch_env(:kanban, key)}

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
    Application.delete_env(:kanban, :meta_pixel)
    :ok
  end

  defp enable do
    Application.put_env(:kanban, :google_ads, @config)
    :ok = FeatureFlags.enable_for_everyone(@flag)
  end

  defp enable_meta do
    Application.put_env(:kanban, :meta_pixel, @meta_config)
    :ok = FeatureFlags.enable_for_everyone(@meta_flag)
  end

  defp both_sources,
    do: CspNonce.merge_sources([GoogleAds.csp_sources(), MetaPixel.csp_sources()])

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

    test "with no vendor enabled, assigns :meta_pixel_page and leaves the policy alone (W3048)" do
      conn = browser_conn(nil)
      before = csp(conn)

      conn = PutGoogleAds.call(conn, [])

      assert conn.assigns.meta_pixel_page == true
      refute Map.has_key?(conn.assigns, :google_ads)
      refute Map.has_key?(conn.assigns, :meta_pixel)
      assert csp(conn) == before
    end

    test "with a vendor enabled, still assigns :meta_pixel_page" do
      enable()

      assert browser_conn(nil)
             |> PutGoogleAds.call([])
             |> Map.fetch!(:assigns)
             |> Map.fetch!(:meta_pixel_page)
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
               "https://www.googletagmanager.com",
               "https://ad.doubleclick.net"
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

  describe "Meta Pixel (W3021)" do
    test "landing plug widens with Meta origins only when Meta is enabled" do
      enable_meta()
      conn = browser_conn(nil)
      nonce = conn.assigns.csp_nonce

      conn = PutGoogleAds.call(conn, [])
      policy = csp(conn)

      assert conn.assigns.meta_pixel == true
      refute Map.has_key?(conn.assigns, :google_ads)
      # One shared prompt (W3022), here for the Meta Pixel alone.
      assert GoogleAdsConsent.render_prompt?(conn.assigns)
      assert GoogleAdsConsent.prompt_vendor?(conn.assigns, :meta_pixel)
      refute GoogleAdsConsent.prompt_vendor?(conn.assigns, :google_ads)
      assert policy == CspNonce.policy(nonce, MetaPixel.csp_sources())
      refute policy =~ @google_hosts

      widened = directives(policy)

      assert widened["script-src"] == [
               "'self'",
               "'nonce-#{nonce}'",
               "https://connect.facebook.net"
             ]

      assert widened["connect-src"] == ["'self'", "https://www.facebook.com"]
      assert widened["img-src"] == ["'self'", "data:", "blob:", "https://www.facebook.com"]
      refute Map.has_key?(widened, "frame-src")

      :ok = FeatureFlags.disable_for_everyone(@meta_flag)
      conn = browser_conn(nil)
      before = csp(conn)
      conn = PutGoogleAds.call(conn, [])

      refute Map.has_key?(conn.assigns, :meta_pixel)
      assert csp(conn) == before
    end

    test "Meta configured but unconfigured or malformed pixel id never widens" do
      :ok = FeatureFlags.enable_for_everyone(@meta_flag)

      for config <- [nil, [pixel_id: "12ab"]] do
        if config,
          do: Application.put_env(:kanban, :meta_pixel, config),
          else: Application.delete_env(:kanban, :meta_pixel)

        conn = browser_conn(nil)
        before = csp(conn)
        conn = PutGoogleAds.call(conn, [])

        refute Map.has_key?(conn.assigns, :meta_pixel)
        assert csp(conn) == before
      end
    end

    test "landing plug merges Google and Meta origins in one header" do
      enable()
      enable_meta()
      conn = browser_conn(nil)
      nonce = conn.assigns.csp_nonce

      conn = PutGoogleAds.call(conn, [])

      assert [policy] = get_resp_header(conn, "content-security-policy")
      assert conn.assigns.google_ads == true
      assert conn.assigns.meta_pixel == true
      assert policy == CspNonce.policy(nonce, both_sources())

      widened = directives(policy)

      assert widened["script-src"] == [
               "'self'",
               "'nonce-#{nonce}'",
               "https://www.googletagmanager.com",
               "https://connect.facebook.net"
             ]

      hits = [
        "https://www.google.com",
        "https://googleads.g.doubleclick.net",
        "https://www.googleadservices.com",
        "https://www.googletagmanager.com",
        "https://ad.doubleclick.net",
        "https://www.facebook.com"
      ]

      assert widened["connect-src"] == ["'self'" | hits]
      assert widened["img-src"] == ["'self'", "data:", "blob:" | hits]
      refute Map.has_key?(widened, "frame-src")
    end

    test "landing plug keeps the Google-only policy unchanged" do
      enable()
      Application.put_env(:kanban, :meta_pixel, @meta_config)
      :ok = FeatureFlags.disable_for_everyone(@meta_flag)
      conn = browser_conn(nil)
      nonce = conn.assigns.csp_nonce

      conn = PutGoogleAds.call(conn, [])
      policy = csp(conn)

      assert conn.assigns.google_ads == true
      refute Map.has_key?(conn.assigns, :meta_pixel)
      refute policy =~ @meta_hosts

      assert policy ==
               "default-src 'self'; " <>
                 "script-src 'self' 'nonce-#{nonce}' https://www.googletagmanager.com; " <>
                 "connect-src 'self' https://www.google.com https://googleads.g.doubleclick.net " <>
                 "https://www.googleadservices.com https://www.googletagmanager.com https://ad.doubleclick.net; " <>
                 "img-src 'self' data: blob: https://www.google.com https://googleads.g.doubleclick.net " <>
                 "https://www.googleadservices.com https://www.googletagmanager.com https://ad.doubleclick.net; " <>
                 "style-src 'self' 'unsafe-inline'; font-src 'self'; base-uri 'self'; " <>
                 "form-action 'self'; object-src 'none'; frame-ancestors 'self'"
    end

    test "landing plug leaves the policy alone when no vendor is enabled" do
      Application.put_env(:kanban, :google_ads, @config)
      Application.put_env(:kanban, :meta_pixel, @meta_config)
      :ok = FeatureFlags.disable_for_everyone(@flag)
      :ok = FeatureFlags.disable_for_everyone(@meta_flag)
      conn = browser_conn(nil)
      before = csp(conn)

      conn = PutGoogleAds.call(conn, [])

      refute Map.has_key?(conn.assigns, :google_ads)
      refute Map.has_key?(conn.assigns, :meta_pixel)
      assert csp(conn) == before
    end

    test "Meta enabled with the Google flag on but Google not configured widens for Meta alone" do
      :ok = FeatureFlags.enable_for_everyone(@flag)
      enable_meta()
      conn = browser_conn(nil)
      nonce = conn.assigns.csp_nonce

      conn = PutGoogleAds.call(conn, [])

      refute Map.has_key?(conn.assigns, :google_ads)
      assert conn.assigns.meta_pixel == true
      assert csp(conn) == CspNonce.policy(nonce, MetaPixel.csp_sources())
    end

    test "follows the Meta flag for a signed-in visitor's scope" do
      Application.put_env(:kanban, :meta_pixel, @meta_config)
      user = user_fixture()
      :ok = FeatureFlags.enable_for_user(@meta_flag, user)

      assert browser_conn(Scope.for_user(user)) |> PutGoogleAds.call([]) |> csp() =~ @meta_hosts
      refute browser_conn(nil) |> PutGoogleAds.call([]) |> csp() =~ @meta_hosts
    end
  end

  describe "Meta Pixel routes (W3021)" do
    test "the five landing pages get exactly the Meta origins with Meta alone", %{conn: conn} do
      enable_meta()

      for path <- @landing_pages do
        policy = conn |> get(path) |> csp()

        assert policy == policy |> nonce_of() |> CspNonce.policy(MetaPixel.csp_sources()),
               "#{path} was not widened for Meta alone"

        refute policy =~ @google_hosts, "#{path} carries a Google origin"
      end
    end

    test "the five landing pages list both vendors with both enabled", %{conn: conn} do
      enable()
      enable_meta()

      for path <- @landing_pages do
        policy = conn |> get(path) |> csp()

        assert policy == policy |> nonce_of() |> CspNonce.policy(both_sources()),
               "#{path} does not list both vendors"
      end
    end

    test "with neither vendor enabled, the landing pages keep the default policy", %{conn: conn} do
      Application.put_env(:kanban, :google_ads, @config)
      Application.put_env(:kanban, :meta_pixel, @meta_config)

      for path <- @landing_pages do
        policy = conn |> get(path) |> csp()

        assert policy == policy |> nonce_of() |> CspNonce.policy(), "#{path} was widened"
      end
    end

    test "every non-landing route keeps the default CSP with Meta enabled", %{conn: conn} do
      enable()
      enable_meta()

      for path <- @other_pages do
        policy = conn |> get(path) |> csp()

        refute policy =~ @meta_hosts, "#{path} carries a Meta origin"
        assert policy == policy |> nonce_of() |> CspNonce.policy(), "#{path} changed its policy"
      end

      %{conn: conn} = register_and_log_in_user(%{conn: conn})

      for path <- ["/users/settings", "/boards"] do
        refute conn |> get(path) |> csp() =~ @meta_hosts, path
      end
    end

    test "a failed POST /users/register keeps the unwidened policy with Meta enabled",
         %{conn: conn} do
      enable_meta()

      conn = post(conn, ~p"/users/register", %{"user" => %{"email" => "nobody"}})
      policy = csp(conn)

      assert redirected_to(conn) == ~p"/users/register"
      assert policy == policy |> nonce_of() |> CspNonce.policy()

      widened = conn |> recycle() |> get(~p"/users/register") |> csp()
      assert widened == widened |> nonce_of() |> CspNonce.policy(MetaPixel.csp_sources())
    end

    test "turning the Meta flag off between two page loads drops the Meta origins",
         %{conn: conn} do
      enable_meta()

      conn = get(conn, ~p"/pricing")
      assert csp(conn) =~ @meta_hosts

      :ok = FeatureFlags.disable_for_everyone(@meta_flag)
      policy = conn |> recycle() |> get(~p"/pricing") |> csp()

      assert policy == policy |> nonce_of() |> CspNonce.policy()
    end

    test "/resources is widened for Meta and /resources/:id is not", %{conn: conn} do
      enable_meta()

      assert conn |> get(~p"/resources") |> csp() =~ "https://connect.facebook.net"
      refute conn |> get(~p"/resources/getting-started") |> csp() =~ @meta_hosts
    end

    test "live navigation from /resources to an article keeps the widened header",
         %{conn: conn} do
      enable_meta()
      conn = get(conn, ~p"/resources")
      widened = csp(conn)
      assert widened == widened |> nonce_of() |> CspNonce.policy(MetaPixel.csp_sources())

      {:ok, view, html} = live(conn)
      [article | _] = Regex.run(~r{/resources/[a-z0-9-]+}, html)

      assert {:error, {:live_redirect, %{to: ^article}}} =
               view |> element(~s|a[href="#{article}"]|) |> render_click()

      # Same live_session: the article mounts over the open socket, with no
      # new HTTP response, so the header sent with /resources stays in force.
      {:ok, view, _html} = live(conn)
      assert {:ok, _article, _html} = live_redirect(view, to: article)
      assert csp(conn) == widened
    end
  end
end
