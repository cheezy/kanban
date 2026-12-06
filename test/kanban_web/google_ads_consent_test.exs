defmodule KanbanWeb.GoogleAdsConsentTest do
  @moduledoc """
  The ad measurement consent prompt (W2946, vendor-aware since W3022): it
  renders, hidden, only on the five landing pages and the other pages of
  their live_sessions, and only while Google Ads or the Meta Pixel is
  enabled; its owner-approved wording is the same for every vendor set while
  its version names the enabled vendors; the `/privacy` choices control
  follows the same switch; and neither loads a Google or Meta script.

  Google Ads and the Meta Pixel are configured with fake values through the
  application environment, so the module is not async; every test restores
  the environment it found. The prompt's behaviour in the browser is tested in
  `assets/js/google_ads_consent.test.mjs`.
  """
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Kanban.FeatureFlags
  alias KanbanWeb.GoogleAdsConsent

  @flag :google_ads_conversion
  @config [tag_id: "AW-123456789", signup_conversion_label: "AbC-12_xyz"]
  @meta_flag :meta_pixel_conversion
  @meta_config [pixel_id: "1234567890"]
  # The owner-approved wording (technical_details.owner_approved_consent_copy
  # on W3022), the same for every vendor set.
  @approved_copy "May we use advertising cookies to measure whether our ads lead to sign-ups? They are set only if you accept, and you can change your choice at any time."
  @saved_granted "Saved: ad measurement is allowed."
  @saved_denied "Saved: ad measurement is declined."
  # Each vendor combination: its name, the vendors it enables, and its
  # version suffix.
  @combos [
    {"Google Ads only", [:google_ads], "google"},
    {"Meta Pixel only", [:meta_pixel], "meta"},
    {"both vendors", [:google_ads, :meta_pixel], "google+meta"}
  ]
  # The approved prompt in German, the locale the task names for the phone-width
  # check (French is the longest of the seven; every locale is checked below).
  @german_copy "Dürfen wir Werbe-Cookies verwenden, um zu messen, ob unsere Anzeigen zu Registrierungen führen? Sie werden nur gesetzt, wenn Sie zustimmen, und Sie können Ihre Wahl jederzeit ändern."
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
  # The owner-approved prompt sentence and the two saved messages in each
  # locale, as literals so a .po change cannot silently move the expectation:
  # {locale, prompt, saved granted, saved denied}.
  @approved_wording [
    {"en", @approved_copy, @saved_granted, @saved_denied},
    {"de", @german_copy, "Gespeichert: Anzeigenmessung ist erlaubt.",
     "Gespeichert: Anzeigenmessung ist abgelehnt."},
    {"es",
     "¿Podemos usar cookies publicitarias para medir si nuestros anuncios generan registros? Solo se instalan si aceptas, y puedes cambiar tu elección en cualquier momento.",
     "Guardado: la medición de anuncios está permitida.",
     "Guardado: la medición de anuncios está rechazada."},
    {"fr",
     "Pouvons-nous utiliser des cookies publicitaires pour mesurer si nos annonces mènent à des inscriptions ? Ils ne sont déposés que si vous acceptez, et vous pouvez modifier votre choix à tout moment.",
     "Enregistré : la mesure publicitaire est autorisée.",
     "Enregistré : la mesure publicitaire est refusée."},
    {"ja",
     "広告がご登録につながっているかを測定するために、広告用の Cookie を使用してもよろしいですか？Cookie は同意された場合にのみ設定され、選択はいつでも変更できます。",
     "保存しました：広告の効果測定を許可しています。", "保存しました：広告の効果測定を拒否しています。"},
    {"pt",
     "Podemos usar cookies de publicidade para medir se nossos anúncios levam a cadastros? Eles só são definidos se você aceitar, e você pode mudar sua escolha a qualquer momento.",
     "Salvo: a medição de anúncios está permitida.",
     "Salvo: a medição de anúncios está recusada."},
    {"zh", "我们可以使用广告 Cookie 来衡量我们的广告是否带来注册吗？只有在您接受后才会设置这些 Cookie，您可以随时更改您的选择。", "已保存：已允许广告效果衡量。",
     "已保存：已拒绝广告效果衡量。"}
  ]
  @other_pages ["/product", "/about", "/privacy", "/demo"]
  # Not landing pages, but they share a live_session with one (W2946).
  @shared_session_pages ["/resources/getting-started", "/users/log-in", "/users/forgot-password"]

  setup do
    saved = for key <- [:google_ads, :meta_pixel], do: {key, Application.fetch_env(:kanban, key)}

    on_exit(fn ->
      for {key, value} <- saved do
        case value do
          {:ok, value} -> Application.put_env(:kanban, key, value)
          :error -> Application.delete_env(:kanban, key)
        end
      end
    end)

    Application.delete_env(:kanban, :google_ads)
    Application.delete_env(:kanban, :meta_pixel)
    :ok
  end

  defp enable, do: enable([:google_ads])

  defp enable(vendors) do
    if :google_ads in vendors do
      Application.put_env(:kanban, :google_ads, @config)
      :ok = FeatureFlags.enable_for_everyone(@flag)
    end

    if :meta_pixel in vendors do
      Application.put_env(:kanban, :meta_pixel, @meta_config)
      :ok = FeatureFlags.enable_for_everyone(@meta_flag)
    end

    :ok
  end

  defp vendor_attrs(vendors), do: Map.new(vendors, &{&1, true})

  defp copy(region), do: region |> LazyHTML.query("#google-ads-consent-copy") |> LazyHTML.text()

  # The prompt sentence alone: the copy paragraph minus its "How we use it" link.
  defp sentence(region) do
    link = region |> LazyHTML.query("#google-ads-consent-copy a") |> LazyHTML.text()
    region |> copy() |> String.replace(link, "", global: false) |> String.trim()
  end

  defp body(conn, path), do: conn |> get(path) |> html_response(200)

  defp prompt(html), do: html |> LazyHTML.from_document() |> LazyHTML.query("#google-ads-consent")

  defp in_locale(conn, locale), do: Plug.Test.init_test_session(conn, %{"locale" => locale})

  describe "consent_version/0" do
    test "is the base version, bumped from the Google-only wording" do
      assert GoogleAdsConsent.consent_version() == "2026-12-04"
    end
  end

  describe "consent_version/1" do
    test "carries the vendor set, whatever its order" do
      assert GoogleAdsConsent.consent_version([:google_ads]) == "2026-12-04:google"
      assert GoogleAdsConsent.consent_version([:meta_pixel]) == "2026-12-04:meta"

      assert GoogleAdsConsent.consent_version([:meta_pixel, :google_ads]) ==
               "2026-12-04:google+meta"

      assert GoogleAdsConsent.consent_version([:google_ads, :meta_pixel]) ==
               "2026-12-04:google+meta"
    end

    test "a choice stored under the previous consent version reads as no choice" do
      versions = for {_, vendors, _} <- @combos, do: GoogleAdsConsent.consent_version(vendors)

      # The JS reads a stored choice only when its version matches exactly:
      # neither the Google-only version nor the unreleased first vendor-aware
      # wording is current.
      assert versions |> Enum.uniq() |> length() == 3

      for previous <- [
            "2026-11-28",
            "2026-12-03:google",
            "2026-12-03:meta",
            "2026-12-03:google+meta"
          ] do
        refute previous in versions
      end
    end

    test "is the base version with no vendor" do
      assert GoogleAdsConsent.consent_version([]) == "2026-12-04"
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
      assert LazyHTML.attribute(region, "data-consent-version") == ["2026-12-04:google"]
      assert copy(region) =~ @approved_copy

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

    test "consent prompt does not render when no vendor is enabled" do
      assert render_component(&GoogleAdsConsent.consent_prompt/1, google_ads: false) == ""

      assert render_component(&GoogleAdsConsent.consent_prompt/1,
               google_ads: false,
               meta_pixel: false
             ) == ""

      assert render_component(&GoogleAdsConsent.consent_prompt/1, %{}) == ""
    end

    test "consent prompt renders when only Meta is enabled" do
      html = render_component(&GoogleAdsConsent.consent_prompt/1, meta_pixel: true)
      doc = LazyHTML.from_fragment(html)
      region = LazyHTML.query(doc, "section#google-ads-consent")

      assert LazyHTML.attribute(region, "hidden") == [""]
      assert LazyHTML.attribute(region, "data-consent-version") == ["2026-12-04:meta"]
      assert copy(region) =~ @approved_copy
      refute copy(region) =~ "Google"
      assert LazyHTML.attribute(region, "data-saved-granted") == [@saved_granted]
      assert LazyHTML.attribute(region, "data-saved-denied") == [@saved_denied]

      # Accept and Decline carry the same weight, and nothing is pre-selected.
      choices = LazyHTML.query(doc, "[data-google-ads-consent-choice]")
      assert [class, class] = LazyHTML.attribute(choices, "class")
      refute html =~ "checked"
      refute html =~ "aria-pressed"
      refute html =~ "fbq("
      refute html =~ "fbevents"
    end

    # The owner-approved wording names no vendor (the vendors are named on
    # /privacy), so the version is what names exactly the enabled vendors.
    test "consent prompt names only the enabled vendors" do
      for {name, vendors, suffix} <- @combos do
        html = render_component(&GoogleAdsConsent.consent_prompt/1, vendor_attrs(vendors))
        region = html |> LazyHTML.from_fragment() |> LazyHTML.query("section#google-ads-consent")

        assert copy(region) =~ @approved_copy, name
        assert LazyHTML.attribute(region, "data-saved-granted") == [@saved_granted], name
        assert LazyHTML.attribute(region, "data-saved-denied") == [@saved_denied], name

        assert LazyHTML.attribute(region, "data-consent-version") == ["2026-12-04:" <> suffix],
               name

        for text <- [copy(region), @saved_granted, @saved_denied], vendor <- ["Google", "Meta"] do
          refute text =~ vendor, "#{name}: #{text}"
        end
      end
    end
  end

  describe "render_prompt?/1" do
    test "is true on a landing page or a page that shares its live_session" do
      assert GoogleAdsConsent.render_prompt?(%{google_ads: true})
      assert GoogleAdsConsent.render_prompt?(%{google_ads_prompt: true})
    end

    test "is true for the Meta Pixel alone, on a landing page or a shared page" do
      assert GoogleAdsConsent.render_prompt?(%{meta_pixel: true})
      assert GoogleAdsConsent.render_prompt?(%{meta_pixel_prompt: true})
    end

    test "is false when neither plug opted the page in" do
      refute GoogleAdsConsent.render_prompt?(%{})
      refute GoogleAdsConsent.render_prompt?(%{google_ads: false, google_ads_prompt: nil})
      refute GoogleAdsConsent.render_prompt?(%{meta_pixel: false, meta_pixel_prompt: nil})
    end
  end

  describe "prompt_vendor?/2" do
    test "follows each vendor's own landing and shared-page assigns" do
      assert GoogleAdsConsent.prompt_vendor?(%{google_ads: true}, :google_ads)
      assert GoogleAdsConsent.prompt_vendor?(%{google_ads_prompt: true}, :google_ads)
      assert GoogleAdsConsent.prompt_vendor?(%{meta_pixel: true}, :meta_pixel)
      assert GoogleAdsConsent.prompt_vendor?(%{meta_pixel_prompt: true}, :meta_pixel)

      refute GoogleAdsConsent.prompt_vendor?(
               %{meta_pixel: true, meta_pixel_prompt: true},
               :google_ads
             )

      refute GoogleAdsConsent.prompt_vendor?(
               %{google_ads: true, google_ads_prompt: true},
               :meta_pixel
             )

      refute GoogleAdsConsent.prompt_vendor?(%{google_ads: "true"}, :google_ads)
      refute GoogleAdsConsent.prompt_vendor?(%{}, :meta_pixel)
    end
  end

  describe "choices_control/1" do
    test "renders hidden, with the current-choice labels and the two choice buttons" do
      html = render_component(&GoogleAdsConsent.choices_control/1, google_ads: true)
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

    test "carries the prompt's version and saved messages for every vendor combination" do
      for {name, vendors, _} <- @combos do
        attrs = vendor_attrs(vendors)
        control = render_component(&GoogleAdsConsent.choices_control/1, attrs)
        prompt = render_component(&GoogleAdsConsent.consent_prompt/1, attrs)

        for attr <- ["data-consent-version", "data-saved-granted", "data-saved-denied"] do
          from_control =
            control |> LazyHTML.from_fragment() |> LazyHTML.query("#google-ads-consent-control")

          from_prompt =
            prompt |> LazyHTML.from_fragment() |> LazyHTML.query("#google-ads-consent")

          assert LazyHTML.attribute(from_control, attr) == LazyHTML.attribute(from_prompt, attr),
                 "#{name}: #{attr}"
        end
      end
    end

    test "renders nothing when no vendor is enabled" do
      assert render_component(&GoogleAdsConsent.choices_control/1, %{}) == ""
    end
  end

  describe "vendor combinations" do
    for {name, vendors, _suffix} <- @combos do
      @vendors vendors

      test "landing pages render the prompt and non-landing pages do not, per vendor combination: #{name}",
           %{conn: conn} do
        enable(@vendors)
        version = GoogleAdsConsent.consent_version(@vendors)

        for path <- @landing_pages ++ @shared_session_pages do
          html = body(conn, path)
          region = prompt(html)

          assert Enum.count(region) == 1, "#{path} has no consent prompt"
          assert LazyHTML.attribute(region, "hidden") == [""], "#{path} prompt is not hidden"
          assert LazyHTML.attribute(region, "data-consent-version") == [version], path
          assert copy(region) =~ @approved_copy, path
          refute html =~ "fbevents", "#{path} loads the Meta Pixel"
          refute html =~ "fbq(", "#{path} calls fbq"
        end

        for path <- @other_pages do
          assert conn |> body(path) |> prompt() |> Enum.count() == 0, "#{path} has a prompt"
        end
      end

      test "the prompt uses the translated approved wording in every locale: #{name}",
           %{conn: conn} do
        enable(@vendors)

        for {locale, approved, granted, denied} <- @approved_wording do
          region = conn |> in_locale(locale) |> body("/pricing") |> prompt()
          text = sentence(region)

          assert text == approved, "#{locale}: #{text}"
          for vendor <- ["Google", "Meta"], do: refute(text =~ vendor, "#{locale}: #{text}")
          assert LazyHTML.attribute(region, "data-saved-granted") == [granted], locale
          assert LazyHTML.attribute(region, "data-saved-denied") == [denied], locale
        end
      end

      test "the /privacy control carries the approved saved messages in every locale: #{name}",
           %{conn: conn} do
        enable(@vendors)

        for {locale, _, granted, denied} <- @approved_wording do
          control =
            conn
            |> in_locale(locale)
            |> body("/privacy")
            |> LazyHTML.from_document()
            |> LazyHTML.query("#google-ads-consent-control")

          assert LazyHTML.attribute(control, "data-saved-granted") == [granted], locale
          assert LazyHTML.attribute(control, "data-saved-denied") == [denied], locale
        end
      end
    end

    test "landing pages render the prompt and non-landing pages do not, per vendor combination: neither",
         %{conn: conn} do
      for path <- @landing_pages ++ @shared_session_pages ++ @other_pages do
        assert conn |> body(path) |> prompt() |> Enum.count() == 0, "#{path} has a prompt"
      end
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

  describe "German at phone width" do
    # Every Locale: the task names German (the approved copy is longest in
    # French, at 197 characters to German's 182). At phone width the
    # prompt stays in the page flow, so long copy pushes the choices down
    # rather than covering them; the copy and both choices must render, in
    # that order, with the copy wrapping. The 375px browser check is in the
    # task's completion notes.
    test "the German prompt for both vendors keeps its copy and both choices", %{conn: conn} do
      enable([:google_ads, :meta_pixel])
      region = conn |> in_locale("de") |> body("/pricing") |> prompt()

      assert copy(region) =~ @german_copy

      assert region
             |> LazyHTML.query(
               "#google-ads-consent-copy ~ .stride-consent-actions .stride-consent-btn"
             )
             |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim())) == ["Akzeptieren", "Ablehnen"]

      css = File.read!("assets/css/app.css")
      [base] = Regex.run(~r/\n\.stride-consent \{[^}]*\}/, css)
      [copy_rule] = Regex.run(~r/\n\.stride-consent-copy \{[^}]*\}/, css)

      refute base =~ "position: fixed"
      refute base =~ "max-height"
      assert copy_rule =~ "overflow-wrap: anywhere"
      refute copy_rule =~ "nowrap"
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

    test "the control matches the prompt's version and wording when both vendors are on",
         %{conn: conn} do
      enable([:google_ads, :meta_pixel])

      control =
        conn
        |> body("/privacy")
        |> LazyHTML.from_document()
        |> LazyHTML.query("#google-ads-consent-control")

      assert LazyHTML.attribute(control, "data-consent-version") == ["2026-12-04:google+meta"]

      assert LazyHTML.attribute(control, "data-saved-granted") == [@saved_granted]
      assert LazyHTML.attribute(control, "data-saved-denied") == [@saved_denied]
    end

    test "the Meta Pixel alone keeps the prompt's link target and the control, with no Google text",
         %{conn: conn} do
      enable([:meta_pixel])

      html = conn |> body("/privacy")
      doc = LazyHTML.from_document(html)
      section = LazyHTML.query(doc, "section#privacy-ad-measurement")

      assert Enum.count(section) == 1

      assert section |> LazyHTML.query("h2") |> LazyHTML.text() |> String.trim() ==
               "Ad measurement"

      control = LazyHTML.query(section, "#google-ads-consent-control")
      assert LazyHTML.attribute(control, "data-consent-version") == ["2026-12-04:meta"]

      refute section |> LazyHTML.text() =~ "Google"
      refute html =~ "googletagmanager.com/gtag"
    end

    test "Google Ads alone keeps its heading and Google wording", %{conn: conn} do
      enable()

      section =
        conn
        |> body("/privacy")
        |> LazyHTML.from_document()
        |> LazyHTML.query("section#privacy-ad-measurement")

      assert section |> LazyHTML.query("h2") |> LazyHTML.text() |> String.trim() ==
               "Google Ads measurement"

      assert section |> LazyHTML.text() =~ "Google LLC receives this data"
      assert section |> LazyHTML.query("ul a") |> Enum.count() == 2
    end
  end
end
