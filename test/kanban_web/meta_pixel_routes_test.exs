defmodule KanbanWeb.MetaPixelRoutesTest do
  @moduledoc """
  The route guard for the Meta Pixel (W3023): the `#meta-pixel-tag`
  container, the only thing `assets/js/meta_pixel.js` loads fbevents.js from,
  renders on the five landing pages and nowhere else, and the
  `CompleteRegistration` element renders only on `/users/confirmation-pending`
  right after a successful registration.

  The Meta Pixel and Google Ads are configured with fake values through the
  application environment, so the module is not async; every test restores
  the environment it found. The conversion tests live here rather than in the
  async `confirmation_pending_test.exs` for the same reason. The browser side
  is tested in `assets/js/meta_pixel.test.mjs`.
  """
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Kanban.FeatureFlags

  @flag :meta_pixel_conversion
  @pixel_id "1234567890123"
  @config [pixel_id: @pixel_id]
  @google_ads [tag_id: "AW-123456789", signup_conversion_label: "AbC-12_xyz"]
  # Keep in step with LANDING_PATHS in assets/js/google_ads_consent.js and the
  # :put_google_ads routes pinned in test/kanban_web/plugs/put_google_ads_test.exs.
  @landing_pages ["/", "/pricing", "/resources", "/users/register", "/users/confirmation-pending"]
  @signed_out_pages ["/users/log-in", "/users/forgot-password", "/privacy", "/product"]
  @signed_in_pages ["/boards", "/users/settings"]

  setup do
    for key <- [:meta_pixel, :google_ads] do
      saved = Application.fetch_env(:kanban, key)

      on_exit(fn ->
        case saved do
          {:ok, value} -> Application.put_env(:kanban, key, value)
          :error -> Application.delete_env(:kanban, key)
        end
      end)

      Application.delete_env(:kanban, key)
    end

    :ok
  end

  defp enable do
    Application.put_env(:kanban, :meta_pixel, @config)
    :ok = FeatureFlags.enable_for_everyone(@flag)
  end

  defp enable_google_ads do
    Application.put_env(:kanban, :google_ads, @google_ads)
    :ok = FeatureFlags.enable_for_everyone(:google_ads_conversion)
  end

  defp page(conn, path) do
    conn = get(conn, path)
    assert conn.status == 200, "#{path} answered #{conn.status}"
    html_response(conn, 200)
  end

  defp count(html, selector),
    do: html |> LazyHTML.from_document() |> LazyHTML.query(selector) |> Enum.count()

  # No Meta markup: neither element, the data attribute nor the pixel id.
  # Matching "meta-pixel-" as text would also match prose such as a link to a
  # docs anchor, so the check is by selector and by attribute name.
  defp refute_meta_markup(html, path) do
    assert count(html, "#meta-pixel-tag") == 0, "#{path} renders the Meta tag container"

    assert count(html, "#meta-pixel-signup-conversion") == 0,
           "#{path} renders the Meta conversion"

    refute html =~ "data-meta-pixel-id", "#{path} renders the Meta pixel id attribute"
    refute html =~ "MetaPixelSignup", "#{path} renders the Meta conversion hook"
    refute html =~ @pixel_id, "#{path} renders the pixel id"
    refute html =~ "fbevents.js", "#{path} renders the Meta script"
  end

  defp signed_out_paths do
    how_to = KanbanWeb.ResourcesLive.HowToData.all_how_tos() |> hd()

    Enum.uniq(
      KanbanWeb.SeoXML.public_paths() ++
        ["/resources/#{how_to.id}"] ++ @landing_pages ++ @signed_out_pages
    )
  end

  # The token pages share the :current_user live_session with the sign-up
  # pages, so they render the consent prompt but never the tag.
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
    test "meta markup renders only on the five landing routes", %{conn: conn} do
      enable()

      for path <- @landing_pages do
        conn = get(conn, path)
        html = html_response(conn, 200)
        tag = html |> LazyHTML.from_document() |> LazyHTML.query("#meta-pixel-tag")

        assert Enum.count(tag) == 1, "#{path} has no Meta tag container"
        assert LazyHTML.attribute(tag, "data-meta-pixel-id") == [@pixel_id]
        assert LazyHTML.attribute(tag, "nonce") == [conn.assigns.csp_nonce]
        assert LazyHTML.attribute(tag, "hidden") == [""]

        # The page renders no Meta script; meta_pixel.js inserts it after consent.
        refute html =~ "fbevents.js", "#{path} renders the Meta script"

        # Only confirmation-pending, right after a registration, sends a conversion.
        assert count(html, "#meta-pixel-signup-conversion") == 0, "#{path} sends a conversion"
      end

      for path <- signed_out_paths() -- @landing_pages do
        conn |> page(path) |> refute_meta_markup(path)
      end

      for path <- token_paths() do
        conn |> page(path) |> refute_meta_markup(path)
      end

      %{conn: signed_in} = register_and_log_in_user(%{conn: build_conn()})

      for path <- @signed_in_pages do
        signed_in |> page(path) |> refute_meta_markup(path)
      end
    end

    test "nothing Meta-related renders anywhere when the flag is off", %{conn: conn} do
      Application.put_env(:kanban, :meta_pixel, @config)
      :ok = FeatureFlags.disable_for_everyone(@flag)

      for path <- signed_out_paths() do
        conn |> page(path) |> refute_meta_markup(path)
      end

      conn = register(conn)

      conn
      |> recycle()
      |> get(redirected_to(conn))
      |> html_response(200)
      |> refute_meta_markup("after registration")
    end

    test "nothing renders when the Meta Pixel is not configured", %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(@flag)

      for path <- @landing_pages do
        conn |> page(path) |> refute_meta_markup(path)
      end
    end

    test "Meta and Google Ads render independently", %{conn: conn} do
      enable()

      for path <- @landing_pages do
        html = page(conn, path)
        assert count(html, "#meta-pixel-tag") == 1, "#{path} lost the Meta tag container"
        assert count(html, "#google-ads-tag") == 0, "#{path} renders the Google tag container"
      end

      :ok = FeatureFlags.disable_for_everyone(@flag)
      enable_google_ads()

      for path <- @landing_pages do
        html = page(conn, path)
        assert count(html, "#google-ads-tag") == 1, "#{path} lost the Google tag container"
        refute_meta_markup(html, path)
      end
    end
  end

  describe "the domain verification tag (W3048)" do
    @verification ~s(meta[name="facebook-domain-verification"])
    @code "m63wqu7w7nkpwvcvwx4vl4etzvg6o9"

    defp assert_verification(html, path) do
      doc = LazyHTML.from_document(html)
      in_head = LazyHTML.query(doc, "head " <> @verification)

      assert Enum.count(in_head) == 1, "#{path} has no single verification tag in head"
      assert LazyHTML.attribute(in_head, "content") == [@code]
      assert count(html, @verification) == 1, "#{path} renders the verification tag twice"
    end

    test "renders in head on the five landing routes with the flag off and no pixel id",
         %{conn: conn} do
      :ok = FeatureFlags.disable_for_everyone(@flag)

      for path <- @landing_pages do
        conn |> page(path) |> assert_verification(path)
      end
    end

    test "renders once on the five landing routes with both vendors on for everyone",
         %{conn: conn} do
      enable()
      enable_google_ads()

      for path <- @landing_pages do
        conn |> page(path) |> assert_verification(path)
      end
    end

    test "no other page renders it", %{conn: conn} do
      enable()

      for path <- (signed_out_paths() -- @landing_pages) ++ token_paths() do
        assert count(page(conn, path), @verification) == 0, "#{path} renders the tag"
      end

      %{conn: signed_in} = register_and_log_in_user(%{conn: build_conn()})

      for path <- @signed_in_pages do
        assert count(page(signed_in, path), @verification) == 0, "#{path} renders the tag"
      end
    end
  end

  describe "the referrer allow-list" do
    # meta_pixel.js loads nothing when a referrer from this site is not one of
    # LANDING_PATHS in google_ads_consent.js, since fbevents.js would send the
    # referrer to Meta. So that list may only name these five pages, and none
    # of them may take a path parameter that could carry an id or a token.
    test "the landing paths are the five pages and none takes a path parameter" do
      source = File.read!("assets/js/google_ads_consent.js")

      [list] =
        Regex.run(~r/export const LANDING_PATHS = \[(.*?)\]/s, source, capture: :all_but_first)

      landing = Regex.scan(~r/"([^"]*)"/, list, capture: :all_but_first) |> List.flatten()

      assert Enum.sort(landing) == Enum.sort(@landing_pages)

      # Only double-quoted literals may sit in the list: a single-quoted or
      # template-literal entry, a spread or a call would be missed above.
      assert list |> String.replace(~r/"[^"]*"/, "") |> String.replace(~r/[\s,]/, "") == "",
             "LANDING_PATHS holds an entry that is not a double-quoted literal"

      # Nothing else may change the list: its declaration and one read only.
      uses =
        Regex.scan(~r/LANDING_PATHS[^\n]*/, source)
        |> List.flatten()
        |> Enum.map(&String.trim/1)

      assert uses == ["LANDING_PATHS = [", "LANDING_PATHS.includes(trimmed)"],
             "LANDING_PATHS is referenced in a way that could change it: #{inspect(uses)}"

      routes =
        for %{verb: :get, path: path} <- Phoenix.Router.routes(KanbanWeb.Router), do: path

      for path <- landing do
        assert path in routes, "#{path} is not a GET route"
        refute path =~ ":", "#{path} takes a path parameter"
      end
    end
  end

  describe "the sign-up conversion" do
    test "confirmation pending renders the Meta conversion once after registration",
         %{conn: conn} do
      enable()
      enable_google_ads()
      conn = register(conn)
      path = redirected_to(conn)

      first = conn |> recycle() |> get(path)
      html = html_response(first, 200)

      conversion =
        html |> LazyHTML.from_document() |> LazyHTML.query("#meta-pixel-signup-conversion")

      assert Enum.count(conversion) == 1
      assert LazyHTML.attribute(conversion, "phx-hook") == ["MetaPixelSignup"]
      assert LazyHTML.attribute(conversion, "hidden") == [""]

      # The element carries nothing: no email reaches Meta from it.
      refute conversion |> LazyHTML.to_html() =~ "@"
      refute conversion |> LazyHTML.to_html() =~ "data-"

      # The page address carries no query, so the pixel's page URL has no email.
      refute path =~ "?"

      # Google's conversion is unchanged beside it.
      assert count(html, "#google-ads-signup-conversion") == 1

      reload = first |> recycle() |> get(path) |> html_response(200)
      assert count(reload, "#meta-pixel-signup-conversion") == 0

      direct = build_conn() |> get(path) |> html_response(200)
      assert count(direct, "#meta-pixel-signup-conversion") == 0
    end

    test "the connected LiveView keeps the element so its hook can mount", %{conn: conn} do
      enable()
      conn = register(conn)

      {:ok, view, _html} = conn |> recycle() |> live(redirected_to(conn))

      assert has_element?(view, "#meta-pixel-signup-conversion[phx-hook=MetaPixelSignup]")
    end

    test "a failed registration renders no conversion", %{conn: conn} do
      enable()

      conn =
        post(conn, ~p"/users/register", %{
          "user" => %{"email" => "not-an-email", "password" => "x"}
        })

      assert count(
               conn |> recycle() |> get(redirected_to(conn)) |> html_response(200),
               "#meta-pixel-signup-conversion"
             ) == 0
    end
  end
end
