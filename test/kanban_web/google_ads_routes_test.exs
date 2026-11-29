defmodule KanbanWeb.GoogleAdsRoutesTest do
  @moduledoc """
  The route guard for the Google Ads tag (W2947): the `#google-ads-tag`
  container, the only thing `assets/js/google_ads.js` loads gtag.js from,
  renders on the five landing pages and nowhere else, and the sign-up
  conversion element renders only on `/users/confirmation-pending` right
  after a successful registration.

  Google Ads is configured with fake values through the application
  environment, so the module is not async; every test restores the
  environment it found. The browser side is tested in
  `assets/js/google_ads.test.mjs`.
  """
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Kanban.FeatureFlags

  @flag :google_ads_conversion
  @config [tag_id: "AW-123456789", signup_conversion_label: "AbC-12_xyz"]
  # Keep in step with LANDING_PATHS in assets/js/google_ads_consent.js and the
  # :put_google_ads routes pinned in test/kanban_web/plugs/put_google_ads_test.exs.
  @landing_pages ["/", "/pricing", "/resources", "/users/register", "/users/confirmation-pending"]
  @signed_out_pages ["/users/log-in", "/users/forgot-password", "/privacy", "/product"]
  @signed_in_pages ["/boards", "/users/settings"]

  setup do
    saved = Application.fetch_env(:kanban, :google_ads)

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:kanban, :google_ads, value)
        :error -> Application.delete_env(:kanban, :google_ads)
      end
    end)

    Application.delete_env(:kanban, :google_ads)
    :ok
  end

  defp enable do
    Application.put_env(:kanban, :google_ads, @config)
    :ok = FeatureFlags.enable_for_everyone(@flag)
  end

  defp page(conn, path) do
    conn = get(conn, path)
    assert conn.status == 200, "#{path} answered #{conn.status}"
    html_response(conn, 200)
  end

  defp count(html, selector),
    do: html |> LazyHTML.from_document() |> LazyHTML.query(selector) |> Enum.count()

  defp signed_out_paths do
    how_to = KanbanWeb.ResourcesLive.HowToData.all_how_tos() |> hd()

    Enum.uniq(
      KanbanWeb.SeoXML.public_paths() ++
        ["/resources/#{how_to.id}"] ++ @landing_pages ++ @signed_out_pages
    )
  end

  # The token pages share the :current_user live_session with the sign-up
  # pages (W2946), so they render the consent prompt but never the tag.
  defp token_paths do
    reset =
      extract_user_token(fn url ->
        Kanban.Accounts.deliver_user_reset_password_instructions(user_fixture(), url)
      end)

    confirm =
      extract_user_token(fn url ->
        Kanban.Accounts.deliver_user_confirmation_instructions(unconfirmed_user_fixture(), url)
      end)

    ["/users/reset-password/#{reset}", "/users/confirm/#{confirm}"]
  end

  defp register(conn) do
    post(conn, ~p"/users/register", %{
      "user" => %{"email" => unique_user_email(), "password" => valid_user_password()}
    })
  end

  describe "the tag container" do
    test "renders on the five landing pages, carrying the tag id and the request nonce",
         %{conn: conn} do
      enable()

      for path <- @landing_pages do
        conn = get(conn, path)
        html = html_response(conn, 200)
        tag = html |> LazyHTML.from_document() |> LazyHTML.query("#google-ads-tag")

        assert Enum.count(tag) == 1, "#{path} has no tag container"
        assert LazyHTML.attribute(tag, "data-google-ads-tag") == ["AW-123456789"]
        assert LazyHTML.attribute(tag, "nonce") == [conn.assigns.csp_nonce]
        assert LazyHTML.attribute(tag, "hidden") == [""]

        # The page renders no Google script; google_ads.js inserts it after consent.
        refute html =~ "googletagmanager.com/gtag", "#{path} renders the Google script"

        # Only confirmation-pending, right after a registration, sends a conversion.
        assert count(html, "#google-ads-signup-conversion") == 0, "#{path} sends a conversion"
      end
    end

    test "renders on no other public page", %{conn: conn} do
      enable()

      for path <- signed_out_paths() -- @landing_pages do
        html = page(conn, path)

        assert count(html, "#google-ads-tag") == 0, "#{path} renders the Google tag container"
        refute html =~ "data-google-ads-send-to", "#{path} renders a conversion"
      end
    end

    test "renders on no token page", %{conn: conn} do
      enable()

      for path <- token_paths() do
        html = page(conn, path)

        assert count(html, "#google-ads-consent") == 1, "#{path} lost the hidden consent prompt"
        assert count(html, "#google-ads-tag") == 0, "#{path} renders the Google tag container"
        refute html =~ "data-google-ads-send-to", "#{path} renders a conversion"
      end
    end

    test "renders on no signed-in page", %{conn: conn} do
      enable()
      %{conn: conn} = register_and_log_in_user(%{conn: conn})

      for path <- @signed_in_pages do
        html = page(conn, path)

        assert count(html, "#google-ads-tag") == 0, "#{path} renders the Google tag container"
        refute html =~ "data-google-ads-send-to", "#{path} renders a conversion"
      end
    end

    test "nothing Google-related renders anywhere when the flag is off", %{conn: conn} do
      Application.put_env(:kanban, :google_ads, @config)
      :ok = FeatureFlags.disable_for_everyone(@flag)

      for path <- signed_out_paths() do
        html = page(conn, path)

        # Every Google Ads id and data attribute starts "google-ads-"; prose
        # such as the changelog's link to docs/google-ads.md is not markup.
        refute html =~ "google-ads-", "#{path} renders Google Ads markup"
        refute html =~ "AW-123456789", "#{path} renders the tag id"
      end
    end

    test "nothing renders when Google Ads is not configured", %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(@flag)

      for path <- @landing_pages do
        assert conn |> page(path) |> count("#google-ads-tag") == 0
      end
    end
  end

  describe "the sign-up conversion" do
    test "renders once after a registration and not on a reload or a direct visit",
         %{conn: conn} do
      enable()
      conn = register(conn)
      path = redirected_to(conn)

      first = conn |> recycle() |> get(path)
      html = html_response(first, 200)

      conversion =
        html |> LazyHTML.from_document() |> LazyHTML.query("#google-ads-signup-conversion")

      assert LazyHTML.attribute(conversion, "phx-hook") == ["GoogleAdsSignup"]

      assert LazyHTML.attribute(conversion, "data-google-ads-send-to") == [
               "AW-123456789/AbC-12_xyz"
             ]

      assert LazyHTML.attribute(conversion, "hidden") == [""]

      # The element carries only send_to: no email reaches Google from it.
      refute conversion |> LazyHTML.to_html() =~ "@"

      reload = first |> recycle() |> get(path) |> html_response(200)
      assert count(reload, "#google-ads-signup-conversion") == 0

      direct = build_conn() |> get(path) |> html_response(200)
      assert count(direct, "#google-ads-signup-conversion") == 0
    end

    test "the connected LiveView keeps the element so its hook can mount", %{conn: conn} do
      enable()
      conn = register(conn)

      {:ok, view, _html} = conn |> recycle() |> live(redirected_to(conn))

      assert has_element?(view, "#google-ads-signup-conversion[phx-hook=GoogleAdsSignup]")
    end

    test "a failed registration renders no conversion", %{conn: conn} do
      enable()

      conn =
        post(conn, ~p"/users/register", %{
          "user" => %{"email" => "not-an-email", "password" => "x"}
        })

      assert count(
               conn |> recycle() |> get(redirected_to(conn)) |> html_response(200),
               "#google-ads-signup-conversion"
             ) == 0
    end

    test "renders no conversion when Google Ads is off", %{conn: conn} do
      Application.put_env(:kanban, :google_ads, @config)
      conn = register(conn)

      html = conn |> recycle() |> get(redirected_to(conn)) |> html_response(200)
      refute html =~ "google-ads-signup-conversion"
    end
  end
end
