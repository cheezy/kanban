defmodule KanbanWeb.GoogleAdsConsentTest do
  @moduledoc """
  The Google Ads consent prompt (W2946): it renders, hidden, only on the five
  landing pages and the other pages of their live_sessions, and only while
  Google Ads is enabled; the `/privacy` choices
  control follows the same switch; and neither loads a Google script.

  Google Ads is configured with fake values through the application
  environment, so the module is not async; every test restores the
  environment it found. The prompt's behaviour in the browser is tested in
  `assets/js/google_ads_consent.test.mjs`.
  """
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Kanban.FeatureFlags
  alias KanbanWeb.GoogleAdsConsent

  @flag :google_ads_conversion
  @config [tag_id: "AW-123456789", signup_conversion_label: "AbC-12_xyz"]
  @landing_pages ["/", "/pricing", "/resources", "/users/register", "/users/confirmation-pending"]
  @translations [
    {"en", "Ad measurement", "Accept", "Decline"},
    {"de", "Anzeigenmessung", "Akzeptieren", "Ablehnen"},
    {"es", "Medición de anuncios", "Aceptar", "Rechazar"},
    {"fr", "Mesure publicitaire", "Accepter", "Refuser"},
    {"ja", "広告の効果測定", "同意する", "拒否する"},
    {"pt", "Medição de anúncios", "Aceitar", "Recusar"},
    {"zh", "广告效果衡量", "接受", "拒绝"}
  ]
  @other_pages ["/product", "/about", "/privacy", "/demo"]
  # Not landing pages, but they share a live_session with one (W2946).
  @shared_session_pages ["/resources/getting-started", "/users/log-in", "/users/forgot-password"]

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

  defp body(conn, path), do: conn |> get(path) |> html_response(200)

  defp prompt(html), do: html |> LazyHTML.from_document() |> LazyHTML.query("#google-ads-consent")

  defp in_locale(conn, locale), do: Plug.Test.init_test_session(conn, %{"locale" => locale})

  describe "consent_version/0" do
    test "is the approved version string the stored choice must match" do
      assert GoogleAdsConsent.consent_version() == "2026-11-28"
    end
  end

  describe "consent_prompt/1" do
    test "renders a hidden, labelled region with Accept and Decline when google_ads is true" do
      html = render_component(&GoogleAdsConsent.consent_prompt/1, google_ads: true)
      doc = LazyHTML.from_fragment(html)
      region = LazyHTML.query(doc, "section#google-ads-consent")

      assert LazyHTML.attribute(region, "hidden") == [""]
      assert LazyHTML.attribute(region, "role") == ["region"]
      assert LazyHTML.attribute(region, "aria-labelledby") == ["google-ads-consent-heading"]
      assert LazyHTML.attribute(region, "data-consent-version") == ["2026-11-28"]

      choices = LazyHTML.query(doc, "[data-google-ads-consent-choice]")

      assert LazyHTML.attribute(choices, "data-google-ads-consent-choice") == [
               "granted",
               "denied"
             ]

      assert [class, class] = LazyHTML.attribute(choices, "class")
      assert LazyHTML.attribute(choices, "type") == ["button", "button"]

      pill = LazyHTML.query(doc, "[data-google-ads-consent-pill]")
      assert LazyHTML.attribute(pill, "hidden") == [""]

      assert doc |> LazyHTML.query("[role=status][aria-live=polite]") |> Enum.count() == 1

      # A live region inside the hidden section would never be announced.
      assert region |> LazyHTML.query("[data-google-ads-consent-status]") |> Enum.count() == 0
      assert doc |> LazyHTML.query("#google-ads-consent-status") |> Enum.count() == 1
      assert html =~ ~s(href="/privacy#privacy-ad-measurement")
    end

    test "renders nothing when google_ads is false or missing" do
      assert render_component(&GoogleAdsConsent.consent_prompt/1, google_ads: false) == ""
      assert render_component(&GoogleAdsConsent.consent_prompt/1, %{}) == ""
    end
  end

  describe "render_prompt?/1" do
    test "is true on a landing page or a page that shares its live_session" do
      assert GoogleAdsConsent.render_prompt?(%{google_ads: true})
      assert GoogleAdsConsent.render_prompt?(%{google_ads_prompt: true})
    end

    test "is false when neither plug opted the page in" do
      refute GoogleAdsConsent.render_prompt?(%{})
      refute GoogleAdsConsent.render_prompt?(%{google_ads: false, google_ads_prompt: nil})
    end
  end

  describe "choices_control/1" do
    test "renders hidden, with the current-choice labels and the two choice buttons" do
      html = render_component(&GoogleAdsConsent.choices_control/1, %{})
      doc = LazyHTML.from_fragment(html)

      # Without the script the label would be wrong and the buttons inert.
      assert doc |> LazyHTML.query("#google-ads-consent-control") |> LazyHTML.attribute("hidden") ==
               [""]

      current = LazyHTML.query(doc, "[data-google-ads-consent-current]")

      assert LazyHTML.attribute(current, "data-label-granted") == ["Allowed"]
      assert LazyHTML.attribute(current, "data-label-denied") == ["Declined"]
      assert LazyHTML.attribute(current, "data-label-none") == ["No choice yet"]

      choices = LazyHTML.query(doc, "[data-google-ads-consent-choice]")

      assert LazyHTML.attribute(choices, "data-google-ads-consent-choice") == [
               "granted",
               "denied"
             ]
    end
  end

  describe "landing pages" do
    test "the hidden prompt renders on the five landing pages when Google Ads is enabled",
         %{conn: conn} do
      enable()

      for path <- @landing_pages do
        html = body(conn, path)
        region = prompt(html)

        assert Enum.count(region) == 1, "#{path} has no consent prompt"
        assert LazyHTML.attribute(region, "hidden") == [""], "#{path} prompt is not hidden"
        refute html =~ "googletagmanager.com/gtag", "#{path} loads the Google tag"
      end
    end

    test "the prompt is absent from every other page when Google Ads is enabled", %{conn: conn} do
      enable()

      for path <- @other_pages do
        assert conn |> body(path) |> prompt() |> Enum.count() == 0, "#{path} has a prompt"
      end
    end

    test "pages sharing a live_session with a landing page render the prompt hidden, unwidened",
         %{conn: conn} do
      enable()

      for path <- @shared_session_pages do
        conn = get(conn, path)
        region = conn |> html_response(200) |> prompt()

        assert Enum.count(region) == 1, "#{path} has no consent prompt"
        assert LazyHTML.attribute(region, "hidden") == [""], "#{path} prompt is not hidden"

        refute conn |> get_resp_header("content-security-policy") |> hd() =~ "google",
               "#{path} widened the CSP"
      end
    end

    test "pages sharing a live_session with a landing page have no prompt when disabled",
         %{conn: conn} do
      for path <- @shared_session_pages do
        assert conn |> body(path) |> prompt() |> Enum.count() == 0, "#{path} has a prompt"
      end
    end

    test "the prompt is absent on a board and settings for a signed-in visitor", %{conn: conn} do
      enable()
      %{conn: conn} = register_and_log_in_user(%{conn: conn})

      for path <- ["/boards", "/users/settings"] do
        assert conn |> body(path) |> prompt() |> Enum.count() == 0, "#{path} has a prompt"
      end
    end

    test "the prompt is absent when the flag is off", %{conn: conn} do
      Application.put_env(:kanban, :google_ads, @config)
      :ok = FeatureFlags.disable_for_everyone(@flag)

      for path <- @landing_pages do
        assert conn |> body(path) |> prompt() |> Enum.count() == 0, "#{path} has a prompt"
      end
    end

    test "the prompt is absent when Google Ads is not configured", %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(@flag)

      for path <- @landing_pages do
        assert conn |> body(path) |> prompt() |> Enum.count() == 0, "#{path} has a prompt"
      end
    end

    test "the prompt is translated in all seven locales", %{conn: conn} do
      enable()

      for {locale, heading, accept, decline} <- @translations do
        region = conn |> in_locale(locale) |> body("/pricing") |> prompt()

        assert region |> LazyHTML.query("h2") |> LazyHTML.text() =~ heading, locale

        assert region
               |> LazyHTML.query("[data-google-ads-consent-choice]")
               |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim())) == [accept, decline],
               locale
      end
    end
  end

  describe "styles" do
    # Long German and Japanese labels must wrap inside the buttons rather than
    # overflow them; the browser check at 375px is in the task's completion notes.
    test "the choice buttons wrap long labels and keep a 44px target" do
      css = File.read!("assets/css/app.css")
      [rule] = Regex.run(~r/\.stride-consent-btn \{[^}]*\}/, css)

      assert rule =~ "white-space: normal"
      assert rule =~ "overflow-wrap: anywhere"
      assert rule =~ "min-height: 44px"
    end

    test "phones keep the prompt in the page flow; wider screens pin it and reserve room" do
      css = File.read!("assets/css/app.css")
      [base] = Regex.run(~r/\n\.stride-consent \{[^}]*\}/, css)

      [pinned] =
        Regex.run(
          ~r/@media \(min-width: 640px\) \{\n  \.stride-consent,\n  \.stride-consent-pill \{[^}]*\}/,
          css
        )

      refute base =~ "position: fixed"
      assert pinned =~ "position: fixed"
      assert css =~ "body:has(.stride-consent:not([hidden])):not(:has(#app-shell))"
      assert css =~ ~r/\.stride-consent\[hidden\],\s*\.stride-consent-pill\[hidden\]/
    end
  end

  describe "app shell pages" do
    test "/resources pins the prompt and reserves room inside the shell's own scroll area",
         %{conn: conn} do
      enable()

      dock =
        conn
        |> body("/resources")
        |> LazyHTML.from_document()
        |> LazyHTML.query(".stride-consent-pinned #google-ads-consent")

      assert Enum.count(dock) == 1

      css = File.read!("assets/css/app.css")

      assert css =~
               ~r/\.stride-consent-pinned \.stride-consent,\n\.stride-consent-pinned \.stride-consent-pill \{\n  position: fixed;/

      # The phone-width rule, at the top level rather than inside the 640px query.
      assert css =~
               ~r/\nbody:has\(\.stride-consent-pinned \.stride-consent:not\(\[hidden\]\)\) #app-shell main \{\n  padding-bottom: calc\(min\(50vh, 20rem\)/

      # The pill stays pinned after a choice, so it reserves room too.
      assert css =~
               ~r/\nbody:has\(\.stride-consent-pinned \.stride-consent-pill:not\(\[hidden\]\)\) #app-shell main \{\n  padding-bottom: calc\(3rem/

      assert css =~
               ~r/\n  body:has\(\.stride-consent-pill:not\(\[hidden\]\)\):not\(:has\(#app-shell\)\) \{\n    padding-bottom: calc\(3rem/
    end
  end

  describe "/privacy" do
    test "shows the ad measurement section and its control only when enabled", %{conn: conn} do
      refute conn |> body("/privacy") =~ "privacy-ad-measurement"

      enable()
      html = conn |> body("/privacy")
      doc = LazyHTML.from_document(html)

      assert doc |> LazyHTML.query("section#privacy-ad-measurement") |> Enum.count() == 1
      assert doc |> LazyHTML.query("#google-ads-consent-control") |> Enum.count() == 1
      refute html =~ "googletagmanager.com/gtag"
    end
  end
end
