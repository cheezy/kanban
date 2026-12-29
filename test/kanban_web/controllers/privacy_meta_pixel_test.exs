defmodule KanbanWeb.PrivacyMetaPixelTest do
  @moduledoc """
  The privacy page's Meta Pixel wording (W3024): with the
  :meta_pixel_conversion flag on and a pixel configured, `/privacy` carries the
  owner-approved Meta paragraph, names Meta as a recipient, and reads right for
  Meta only and for Google Ads and Meta together. With the flag off the page is
  unchanged.

  Google Ads and the Meta Pixel are configured with fake values through the
  application environment, so the module is not async; every test restores the
  environment it found. The Google-only wording is pinned in
  `KanbanWeb.PageControllerTest` ("GET /privacy and Google Ads").
  """
  use KanbanWeb.ConnCase, async: false

  alias Kanban.FeatureFlags

  @google_config [tag_id: "AW-123456789", signup_conversion_label: "AbC-12_xyz"]
  @meta_config [pixel_id: "1234567890"]
  @no_advertising "We do not run advertising on Stride."
  @no_ad_cookies "We do not use third-party advertising or analytics cookies."
  # technical_details.owner_approved_meta_privacy_text on W3024, verbatim.
  @approved_sentences [
    "If you accept ad measurement, our landing pages and sign-up confirmation page load Meta's pixel.",
    "It sends Meta the page address, the page you came from, your browser and device details, your IP address and a Meta cookie, and records a page view and, when you finish signing up, a completed registration.",
    "We send no name, email address or account details.",
    "Meta may combine this with information it already holds about you, for example if you are signed in to Facebook or Instagram, under Meta's own privacy policy.",
    "If you decline or make no choice, the pixel is never loaded."
  ]
  @meta_dates %{
    "en" => "December 29, 2026",
    "de" => "29. Dezember 2026",
    "es" => "29 de diciembre de 2026",
    "fr" => "29 décembre 2026",
    "ja" => "2026年12月29日",
    "pt" => "29 de dezembro de 2026",
    "zh" => "2026年12月29日"
  }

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
    :ok = FeatureFlags.disable_for_everyone(:google_ads_conversion)
    :ok = FeatureFlags.disable_for_everyone(:meta_pixel_conversion)
    :ok
  end

  defp enable(vendors) do
    if :google_ads in vendors do
      Application.put_env(:kanban, :google_ads, @google_config)
      :ok = FeatureFlags.enable_for_everyone(:google_ads_conversion)
    end

    if :meta_pixel in vendors do
      Application.put_env(:kanban, :meta_pixel, @meta_config)
      :ok = FeatureFlags.enable_for_everyone(:meta_pixel_conversion)
    end

    :ok
  end

  defp privacy_html(conn, locale \\ "en") do
    conn
    |> Plug.Test.init_test_session(%{"locale" => locale})
    |> get(~p"/privacy")
    |> html_response(200)
  end

  defp main_html(conn) do
    conn
    |> privacy_html()
    |> LazyHTML.from_document()
    |> LazyHTML.query("main")
    |> LazyHTML.to_html()
  end

  defp squished(node), do: node |> LazyHTML.text() |> String.replace(~r/\s+/u, " ")

  # The page's text blocks that name Google, apart from the two that say who
  # delivers the mobile app's notifications, which show whatever ads are on.
  defp google_mentions(document) do
    blocks =
      document
      |> LazyHTML.query(
        "main section:not(#privacy-mobile-apps) h2, main section:not(#privacy-mobile-apps) p, main section:not(#privacy-mobile-apps) li:not(#privacy-sharing-notifications)"
      )
      |> Enum.map(&squished/1)

    assert length(blocks) > 20
    Enum.filter(blocks, &(&1 =~ "Google"))
  end

  defp href(document, selector),
    do: document |> LazyHTML.query(selector) |> LazyHTML.attribute("href")

  describe "GET /privacy with the Meta Pixel" do
    test "privacy page shows the Meta section when the Meta flag is on", %{conn: conn} do
      enable([:meta_pixel])
      html = privacy_html(conn)
      document = LazyHTML.from_document(html)
      section = LazyHTML.query(document, "section#privacy-ad-measurement")
      section_text = squished(section)
      text = document |> LazyHTML.query("main") |> squished()

      assert section |> LazyHTML.query("h2") |> LazyHTML.text() |> String.trim() ==
               "Ad measurement"

      pixel_text = document |> LazyHTML.query("#privacy-meta-pixel") |> squished()
      assert pixel_text =~ "Meta Pixel."
      for sentence <- @approved_sentences, do: assert(pixel_text =~ sentence, sentence)

      # The page address is sent as is: no claim that it is stripped, as it is for Google.
      assert section_text =~
               "The page address is sent to Meta as is, including any ad click and campaign tags it carries, such as fbclid and utm parameters."

      refute section_text =~ "without its query string"
      assert section_text =~ "_fbp"
      assert section_text =~ "_fbc"
      assert section_text =~ "up to 90 days"
      assert section_text =~ "Meta Platforms receives this data"
      assert section_text =~ "To remove cookies Meta already set, clear them in your browser."

      assert href(document, "#privacy-meta-privacy-policy") == [
               "https://www.facebook.com/privacy/policy/"
             ]

      assert href(document, "#privacy-meta-cookie-policy") == [
               "https://www.facebook.com/privacy/policies/cookies/"
             ]

      assert section |> LazyHTML.query("#google-ads-consent-control") |> Enum.count() == 1

      sharing = document |> LazyHTML.query("li#privacy-sharing-meta") |> squished()
      assert sharing =~ ~r/^\s*Meta — if you accept ad measurement/u
      assert sharing =~ "described in Ad measurement above"
      assert sharing =~ "never receives your email address"

      assert text =~ "We advertise Stride through Meta, but we show no ads in Stride."
      assert text =~ "We measure our ads only as described in Ad measurement above."
      assert text =~ "the Meta Pixel also sets advertising cookies"
      assert text =~ "See Ad measurement above."
      assert text =~ "Last updated: December 29, 2026"

      for id <- ~w(privacy-advertising privacy-cookies) do
        assert document
               |> LazyHTML.query("##{id} a[href='#privacy-ad-measurement']")
               |> Enum.count() == 1,
               id
      end

      # Nothing about ads on a Meta-only page claims Google, or that no ads run.
      assert google_mentions(document) == []
      refute text =~ @no_advertising
      refute text =~ @no_ad_cookies
      assert document |> LazyHTML.query("#privacy-sharing-google") |> Enum.count() == 0

      # The pixel id never appears anywhere in the document.
      refute html =~ "1234567890"
    end

    test "privacy page wording for both vendors names Google and Meta", %{conn: conn} do
      enable([:google_ads, :meta_pixel])
      html = privacy_html(conn)
      document = LazyHTML.from_document(html)
      section = LazyHTML.query(document, "section#privacy-ad-measurement")
      text = document |> LazyHTML.query("main") |> squished()

      assert section |> LazyHTML.query("h2") |> LazyHTML.text() |> String.trim() ==
               "Ad measurement"

      assert squished(section) =~ "Google LLC receives this data"
      assert squished(section) =~ "Meta Platforms receives this data"
      assert section |> LazyHTML.query("ul a") |> Enum.count() == 4

      choice = document |> LazyHTML.query("#privacy-meta-choice") |> squished()

      assert choice =~
               "You can change it here at any time. To remove cookies Google and Meta already set, clear them in your browser."

      # The decline clause names only Google's tag, so it stays off the both-vendor page.
      refute squished(section) =~ "declining stops the tag"

      google = document |> LazyHTML.query("li#privacy-sharing-google") |> squished()
      meta = document |> LazyHTML.query("li#privacy-sharing-meta") |> squished()
      assert google =~ "Google receives the data described in Ad measurement above."
      assert meta =~ "Meta receives the data described in Ad measurement above."

      assert text =~
               "We advertise Stride through Google Ads and Meta, but we show no ads in Stride."

      assert text =~ "Google Ads and the Meta Pixel also set advertising cookies"
      assert text =~ "Last updated: December 29, 2026"
      refute text =~ "Google Ads measurement above"
      refute text =~ @no_advertising
      refute text =~ @no_ad_cookies

      refute html =~ "1234567890"
      refute html =~ "AW-123456789"
    end

    test "privacy page is unchanged when the Meta flag is off", %{conn: conn} do
      # Neither vendor: the Umami-only page.
      baseline_off = main_html(conn)
      Application.put_env(:kanban, :meta_pixel, @meta_config)
      assert main_html(build_conn()) == baseline_off
      assert baseline_off =~ "Last updated: December 29, 2026"
      assert baseline_off =~ @no_advertising
      refute baseline_off =~ ~r/\bMeta\b/

      # Google Ads on, Meta configured but its flag off: the Google-only page.
      Application.delete_env(:kanban, :meta_pixel)
      enable([:google_ads])
      baseline_google = main_html(build_conn())
      Application.put_env(:kanban, :meta_pixel, @meta_config)
      assert main_html(build_conn()) == baseline_google
      assert baseline_google =~ "Last updated: December 29, 2026"
      assert baseline_google =~ "Google Ads measurement"
      refute baseline_google =~ ~r/\bMeta\b/
      refute baseline_google =~ "_fbp"
      refute baseline_google =~ "privacy-sharing-meta"
    end

    test "the Developer Guidebook and /security make no claim that contradicts it",
         %{conn: conn} do
      enable([:meta_pixel])
      security = conn |> get(~p"/security") |> html_response(200)

      for {name, text} <- [
            {"README.md", File.read!("README.md")},
            {"docs/analytics.md", File.read!("docs/analytics.md")},
            {"/security", security}
          ] do
        refute text =~ ~r/no (third-party )?advertising (or analytics )?cookies/i, name
        refute text =~ ~r/do not use third-party advertising/i, name
        refute text =~ ~r/do not run advertising/i, name
      end

      doc = File.read!("docs/analytics.md")
      assert doc =~ "Meta Pixel"
      assert doc =~ "December 29, 2026"
    end

    for {locale, date} <- @meta_dates do
      test "privacy page renders in each locale with the Meta flag on (#{locale})",
           %{conn: conn} do
        enable([:meta_pixel])
        document = conn |> privacy_html(unquote(locale)) |> LazyHTML.from_document()
        text = document |> LazyHTML.query("main") |> squished()

        assert text =~ unquote(date)
        assert text =~ "_fbp"
        assert text =~ "fbclid"
        assert google_mentions(document) == []

        for id <- ~w(privacy-meta-pixel privacy-meta-privacy-policy privacy-meta-cookie-policy
                     privacy-sharing-meta) do
          assert document |> LazyHTML.query("##{id}") |> Enum.count() == 1, id
        end

        if unquote(locale) != "en" do
          for english <-
                Enum.map(@approved_sentences, &String.slice(&1, 0, 30)) ++
                  [
                    "Meta Platforms receives this data",
                    "is sent to Meta as is",
                    "We advertise Stride through Meta",
                    "See Ad measurement above",
                    "if you accept ad measurement",
                    "To remove cookies Meta already set",
                    "December 29, 2026"
                  ] do
            refute text =~ english, "#{unquote(locale)} shows #{inspect(english)}"
          end
        end
      end
    end
  end
end
