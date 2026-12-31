defmodule KanbanWeb.PrivacyMobileAppsTest do
  @moduledoc """
  The Mobile apps section of `/privacy`: Google Play and the App Store point at
  this page, so it must name the app, say what a device sends and who delivers
  its notifications, and give the way to delete an account without signing in.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

  alias Kanban.Devices.Device
  alias KanbanWeb.PrivacyMobileApps

  @app_name "Stride: Kanban for AI Agents"
  # No Chinese text keeps the English word "agent" (KanbanWeb.I18nTest), so the
  # Chinese page gives the app's Chinese store name.
  @translated_app_names %{"zh" => "Stride: AI 智能体看板"}
  @paragraphs ~w(scope device approvals notifications storage)

  # heading, delete-account link, notification services label, last updated date
  @translations %{
    "de" =>
      {"Mobile Apps", "„Konto löschen“ öffnen", "Benachrichtigungsdienste von Apple und Google",
       "29. Dezember 2026"},
    "es" =>
      {"Aplicaciones móviles", "Abrir «Eliminar cuenta»",
       "Servicios de notificaciones de Apple y Google", "29 de diciembre de 2026"},
    "fr" =>
      {"Applications mobiles", "Ouvrir « Supprimer le compte »",
       "Services de notifications d'Apple et de Google", "29 décembre 2026"},
    "ja" => {"モバイルアプリ", "「アカウントを削除」を開く", "Apple と Google の通知サービス", "2026年12月29日"},
    "pt" =>
      {"Aplicativos móveis", "Abrir “Excluir conta”",
       "Serviços de notificações da Apple e do Google", "29 de dezembro de 2026"},
    "zh" => {"移动应用", "打开“删除账户”", "Apple 和 Google 的通知服务", "2026年12月29日"}
  }

  defp document(conn, locale \\ "en") do
    conn
    |> Plug.Test.init_test_session(%{"locale" => locale})
    |> get(~p"/privacy")
    |> html_response(200)
    |> LazyHTML.from_document()
  end

  defp text(document, selector) do
    document
    |> LazyHTML.query(selector)
    |> LazyHTML.text()
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
  end

  describe "the section in English" do
    test "covers the app by its store name on all three devices", %{conn: conn} do
      scope =
        conn |> document() |> text("main section#privacy-mobile-apps #privacy-mobile-apps-scope")

      assert scope =~ @app_name
      assert scope =~ "iPhone, iPad and Android"
      assert scope =~ "no advertising, analytics or crash reporting"
    end

    test "names each detail a device sends at sign-in", %{conn: conn} do
      device = conn |> document() |> text("#privacy-mobile-apps-device")

      phrases = %{
        name: "device's name and model",
        model: "device's name and model",
        device_class: "a phone or a tablet",
        os_version: "versions of its operating system",
        app_version: "and of the app",
        locale: "its language",
        time_zone: "its time zone",
        last_seen_at: "when the device was last used"
      }

      assert Enum.reject(phrases, fn {_field, phrase} -> device =~ phrase end) == []
      assert Enum.reject(phrases, fn {field, _} -> field in Device.__schema__(:fields) end) == []
      assert device =~ "the IP address you signed in from"
      assert device =~ "org-admins can see your signed-in devices and sign them out"
    end

    test "says every stored device field that is personal is covered" do
      # A new column on user_devices needs a sentence in the policy: add it to
      # the section, then here.
      covered = ~w(id user_id client_id platform device_class name model os_version app_version
                   locale time_zone push_token push_environment approval_public_key last_seen_at
                   revoked_at revoked_by_id sso_organization_id inserted_at updated_at)a

      # The policy does not name these yet: no released app sends a check. W3465
      # makes the iPhone app send Apple's, and W3482 the Android app Google's,
      # which fills the first three. Each owes the sentence about its check, and
      # the first to ship moves the columns it fills to the list above.
      waiting_for_w3465 = ~w(attestation_kind attestation_checked_at attestation_environment
                   app_attest_key_id app_attest_public_key app_attest_counter)a

      stored = Device.__schema__(:fields)

      assert Enum.sort(stored) == Enum.sort(covered ++ waiting_for_w3465)
    end

    test "says only the public half of the approval key arrives and no biometrics", %{conn: conn} do
      approvals = conn |> document() |> text("#privacy-mobile-apps-approvals")

      assert approvals =~ "only the public half of that key"
      assert approvals =~ "face, fingerprint or screen lock itself, and we never receive them"
    end

    test "names Apple and Google and what a notification carries", %{conn: conn} do
      notifications = conn |> document() |> text("#privacy-mobile-apps-notifications")

      assert notifications =~ "Apple's or Google's notification service"
      assert notifications =~ "the identifier and title of the task or goal"
      assert notifications =~ "never contains code, comments, review notes or your email address"
      assert notifications =~ "an Organization can have the titles and names left out"
      assert notifications =~ "signing out of the app deletes the token from our servers"
    end

    test "says what stays on the device and what we keep after a sign-out", %{conn: conn} do
      storage = conn |> document() |> text("#privacy-mobile-apps-storage")

      assert storage =~ "removes both when you sign out"
      assert storage =~ "without its token, until you delete your account"
    end

    test "gives the way to delete an account, with the web page and the address", %{conn: conn} do
      document = document(conn)
      deletion = text(document, "section#privacy-mobile-apps #privacy-account-deletion")

      assert deletion =~ "Sign in at stridelikeaboss.com, open Delete account"
      assert deletion =~ "privacy@letstango.ca"
      assert deletion =~ "Data retention below"

      assert document
             |> LazyHTML.query("a#privacy-account-deletion-link")
             |> LazyHTML.attribute("href") == ["/users/settings?section=danger_zone"]
    end

    test "stands before the sections that point up to it or that it points down to", %{conn: conn} do
      body = conn |> get(~p"/privacy") |> html_response(200)

      positions =
        for id <- ~w(privacy-mobile-apps privacy-sharing-notifications privacy-deletion) do
          {start, _length} = :binary.match(body, ~s(id="#{id}"))
          start
        end

      assert positions == Enum.sort(positions)
    end
  end

  test "names the notification services as recipients whether or not ads are on", %{conn: conn} do
    item = conn |> document() |> text("main section li#privacy-sharing-notifications")

    assert item =~ ~r/^Apple and Google notification services — if you allow notifications/
    assert item =~ "described in Mobile apps above"
  end

  # Android notifications go through Google and can carry a task's title, so
  # no sentence may say that Google never receives any workspace content.
  test "makes no blanket claim that Google never receives workspace data" do
    template = File.read!("lib/kanban_web/controllers/page_html/privacy.html.heex")

    refute template =~ "we never send Google"

    [_before, google | _rest] = String.split(template, ~s(id="privacy-sharing-google"))
    [google | _meta] = String.split(google, ~s(id="privacy-sharing-meta"))
    refute google =~ "It never receives"
    assert google =~ "Ad measurement never sends Google your email address"
  end

  for {locale, {heading, link, services, date}} <- @translations do
    test "renders translated under #{locale}", %{conn: conn} do
      document = document(conn, unquote(locale))
      english = document(build_conn())

      assert text(document, "#privacy-mobile-apps h2") == unquote(heading)
      assert text(document, "#privacy-account-deletion-link") == unquote(link)
      assert text(document, "#privacy-sharing-notifications strong") == unquote(services)
      assert text(document, "main") =~ unquote(date)

      assert text(document, "#privacy-mobile-apps-scope") =~
               unquote(Map.get(@translated_app_names, locale, @app_name))

      assert text(document, "#privacy-account-deletion") =~ "privacy@letstango.ca"

      ids = Enum.map(@paragraphs, &"#privacy-mobile-apps-#{&1}") ++ ["#privacy-account-deletion"]

      assert Enum.filter(ids, &(text(document, &1) in ["", text(english, &1)])) == []
    end
  end

  test "renders on its own, in full-strength text" do
    html = %{__changed__: nil} |> PrivacyMobileApps.privacy_mobile_apps() |> rendered_to_string()

    assert html =~ ~s(id="privacy-mobile-apps")
    refute html =~ "opacity-"
  end
end
