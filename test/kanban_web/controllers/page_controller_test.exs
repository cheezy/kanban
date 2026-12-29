defmodule KanbanWeb.PageControllerTest do
  use KanbanWeb.ConnCase

  test "GET / puts the marketing sections in one <main> landmark", %{conn: conn} do
    document = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

    assert document |> LazyHTML.query("main") |> Enum.count() == 1
    assert document |> LazyHTML.query("main h1") |> Enum.count() == 1
  end

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    body = html_response(conn, 200)
    # New marketing hero headline (set in MarketingComponents.marketing_hero/1).
    # The second line is asserted loosely so the specific subject ("Stride" /
    # "Your kanban" / etc.) can change without breaking the test — the load-
    # bearing brand line is the first one.
    assert body =~ "Tasks are conversations."
    assert body =~ "speak both ways."
    # The hero shows the demo card, which replaced the static mini board.
    assert body =~ "data-demo-band"
    refute body =~ "W198"
  end

  test "GET / shows the demo card once, inside the hero", %{conn: conn} do
    page = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

    assert page |> LazyHTML.query("[data-demo-band]") |> Enum.count() == 1

    assert page |> LazyHTML.query("main > section:first-of-type [data-demo-band]") |> Enum.count() ==
             1

    assert page |> LazyHTML.query("[data-demo-link]") |> Enum.count() == 1
  end

  test "GET / renders the Blog link in the top navigation, not the footer", %{conn: conn} do
    document = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

    assert document |> LazyHTML.query("nav a[href='/blog']") |> Enum.count() >= 1
    assert document |> LazyHTML.query("footer a[href='/blog']") |> Enum.count() == 0
  end

  # W2462: each feature-grid card leads into the closest showcase section.
  # Capability matching has no section of its own yet, so it lands on the claim
  # stage of the lifecycle. The hrefs are pinned in card order because other pages and
  # outside links rely on these section ids staying stable, and every anchor
  # must land on a real section of the page it names.
  @feature_grid_hrefs ~w(
    /workflows#lifecycle
    /workflows#hooks
    /product#build
    /product#review
    /product#plan
    /product#measure
  )

  test "GET / links the feature grid into the showcase sections", %{conn: conn} do
    cards =
      conn
      |> get(~p"/")
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query(~s(main a[aria-labelledby^="feature-card-"]))

    assert Enum.flat_map(cards, &LazyHTML.attribute(&1, "href")) == @feature_grid_hrefs

    # Each card's accessible name is its own visible title.
    for card <- cards do
      [label_id] = LazyHTML.attribute(card, "aria-labelledby")
      title = LazyHTML.query(card, ~s(h3[id="#{label_id}"]))
      assert Enum.count(title) == 1, "#{label_id} does not name a title inside its card"
      assert title |> LazyHTML.text() |> String.trim() != ""
    end

    @feature_grid_hrefs
    |> Enum.map(&String.split(&1, "#"))
    |> Enum.group_by(&hd/1, &List.last/1)
    |> Enum.each(fn {path, ids} ->
      page = build_conn() |> get(path) |> html_response(200) |> LazyHTML.from_document()

      for id <- ids do
        sections = LazyHTML.query(page, ~s(main section[id="#{id}"]))
        assert Enum.count(sections) == 1, "#{path}##{id} does not resolve to a section"
      end
    end)
  end

  test "GET / links the public demo board for visitors and signed-in users", %{conn: conn} do
    html = conn |> get(~p"/") |> html_response(200)
    assert html =~ ~s(data-demo-link)
    assert html =~ ~s(href="/demo")

    %{conn: signed_in} = register_and_log_in_user(%{conn: build_conn()})
    assert signed_in |> get(~p"/") |> html_response(200) =~ ~s(href="/demo")
  end

  describe "GET / half-day session band" do
    test "renders the HitMe band linking to /HitMe", %{conn: conn} do
      page = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()
      band = LazyHTML.query(page, "main section[data-hitme-band]")

      assert Enum.count(band) == 1
      assert band |> LazyHTML.query(~s(a[data-hitme-link][href="/HitMe"])) |> Enum.count() == 1
      assert LazyHTML.text(band) =~ "Book a half-day session"
    end

    test "the HitMe band mentions the half-day session", %{conn: conn} do
      band =
        conn
        |> get(~p"/")
        |> html_response(200)
        |> LazyHTML.from_document()
        |> LazyHTML.query("section[data-hitme-band]")

      assert band |> LazyHTML.query("h2") |> LazyHTML.text() =~
               "Half-day AI proof-of-concept sessions"

      assert LazyHTML.text(band) =~ "In half a day"
    end

    test "renders the HitMe band for a signed-in user" do
      %{conn: signed_in} = register_and_log_in_user(%{conn: build_conn()})
      html = signed_in |> get(~p"/") |> html_response(200)

      assert html =~ "data-hitme-band"
      assert html =~ ~s(href="/HitMe")
    end

    test "a signed-in user with boards keeps the hero's primary action above the band" do
      %{conn: signed_in, user: user} = register_and_log_in_user(%{conn: build_conn()})
      Kanban.BoardsFixtures.board_fixture(user)
      html = signed_in |> get(~p"/") |> html_response(200)

      {hero_action, _} = :binary.match(html, "Go to my boards")
      {band, _} = :binary.match(html, "data-hitme-band")

      assert hero_action < band
      assert html =~ ~s(href="/HitMe")
    end

    test "the band uses the /HitMe page's own wording for the offer", %{conn: conn} do
      hit_me = conn |> get(~p"/HitMe") |> html_response(200)

      band =
        build_conn()
        |> get(~p"/")
        |> html_response(200)
        |> LazyHTML.from_document()
        |> LazyHTML.query("section[data-hitme-band]")
        |> LazyHTML.text()

      for phrase <- [
            "Stride with us",
            "Book a half-day session",
            "In half a day: your backlog and agents set up, part of your proof of concept delivered, and your team is ready."
          ] do
        assert band =~ phrase
        assert hit_me =~ phrase
      end

      assert hit_me =~
               ~s(<meta property="og:title" content="Half-day AI proof-of-concept sessions">)
    end

    test "renders the HitMe band in French", %{conn: conn} do
      html =
        conn
        |> Plug.Test.init_test_session(%{"locale" => "fr"})
        |> get(~p"/")
        |> html_response(200)

      assert html =~ "data-hitme-band"
      assert html =~ "Réserver une session d&#39;une demi-journée"
      refute html =~ "Book a half-day session"
      assert html =~ ~s(href="/HitMe")
    end

    test "following the band's link reaches /HitMe", %{conn: conn} do
      [href] =
        conn
        |> get(~p"/")
        |> html_response(200)
        |> LazyHTML.from_document()
        |> LazyHTML.query("a[data-hitme-link]")
        |> LazyHTML.attribute("href")

      assert build_conn() |> get(href) |> html_response(200) =~ "hitme-hero"
    end
  end

  test "GET /about", %{conn: conn} do
    conn = get(conn, ~p"/about")
    assert html_response(conn, 200)
  end

  test "GET /acceptable-use", %{conn: conn} do
    conn = get(conn, ~p"/acceptable-use")
    body = html_response(conn, 200)
    assert body =~ "Acceptable Use Policy"
    assert body =~ "Prohibited uses"
    assert body =~ "Agent-action attribution"
    assert body =~ "Enforcement"
    assert body =~ "privacy@letstango.ca"
  end

  test "GET /terms", %{conn: conn} do
    conn = get(conn, ~p"/terms")
    body = html_response(conn, 200)
    assert body =~ "Terms of Service"
    assert body =~ "Your content"
    assert body =~ "AI agents and the attribution clause"
    assert body =~ "Limitation of liability"
    assert body =~ "privacy@letstango.ca"
  end

  describe "GET /terms plans and termination" do
    test "Fees and plans describes the free plan limits and the Organization agreement",
         %{conn: conn} do
      body = conn |> get(~p"/terms") |> html_response(200)

      assert body =~ "a board can have up to 3 people, not counting AI agents"
      assert body =~ "some features are available only to Organizations"

      assert body =~
               "The Organization plan is sold under a separate written agreement between us and your organization."

      assert body =~
               "Fees are invoiced outside the service, and Stride has no self-serve billing."

      assert body =~
               "Free-plan features and limits may change over time, for example when a feature becomes available only to Organizations. We will give advance notice before such a change takes effect."
    end

    test "Fees and plans no longer promises advance billing or an automatic downgrade",
         %{conn: conn} do
      body = conn |> get(~p"/terms") |> html_response(200)

      refute body =~ "billed in advance"
      refute body =~ "grace period"
      refute body =~ "downgrade your account"
    end

    test "keeps the no-reduction promise for paid periods", %{conn: conn} do
      body = conn |> get(~p"/terms") |> html_response(200)

      assert body =~
               "We will not materially reduce the core functionality of a paid plan during a period you have already paid for."
    end

    test "Termination says every user can delete their own account", %{conn: conn} do
      body = conn |> get(~p"/terms") |> html_response(200)

      assert body =~
               "Every user, on the free plan or in an Organization, can delete their own account in their account settings."

      assert body =~
               "We may suspend or terminate your access if you materially breach these terms"
    end

    test "keeps every existing section heading", %{conn: conn} do
      document = conn |> get(~p"/terms") |> html_response(200) |> LazyHTML.from_document()

      headings =
        document
        |> LazyHTML.query("main h2")
        |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

      assert headings == [
               "The service",
               "Your account",
               "Your content",
               "AI agents and the attribution clause",
               "Acceptable use",
               "Fees and plans",
               "Termination",
               "Disclaimers",
               "Limitation of liability",
               "Changes to these terms",
               "Contact us"
             ]
    end
  end

  # The Fees and plans and Termination copy is long, so each locale must render
  # translated (not fall back to English) inside the same wrapping paragraph
  # markup as English: a leading-relaxed <p> with no truncate or nowrap class.
  # The locale is seeded into the session so KanbanWeb.Plugs.Locale runs.
  @terms_translations %{
    "de" => [
      "Ein Board kann bis zu 3 Personen haben",
      "kann sein eigenes Konto in seinen Kontoeinstellungen löschen"
    ],
    "es" => [
      "un tablero puede tener hasta 3 personas",
      "pueden eliminar su propia cuenta en la configuración de su cuenta"
    ],
    "fr" => [
      "certaines fonctionnalités sont réservées aux organisations",
      "peut supprimer son propre compte dans les paramètres de son compte"
    ],
    "ja" => ["一部の機能は組織でのみ利用できます", "アカウント設定から自分のアカウントを削除できます"],
    "pt" => [
      "um quadro pode ter até 3 pessoas",
      "podem excluir a própria conta nas configurações da conta"
    ],
    "zh" => ["部分功能仅对组织开放", "都可以在账户设置中删除自己的账户"]
  }

  for {locale, expected} <- @terms_translations do
    test "GET /terms renders the plans and termination copy translated under #{locale}",
         %{conn: conn} do
      document =
        conn
        |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
        |> get(~p"/terms")
        |> html_response(200)
        |> LazyHTML.from_document()

      paragraphs =
        document
        |> LazyHTML.query("main section p")
        |> Enum.map(&{LazyHTML.text(&1), &1 |> LazyHTML.attribute("class") |> List.first("")})

      for phrase <- unquote(expected) do
        assert [{_text, class}] = Enum.filter(paragraphs, fn {text, _} -> text =~ phrase end),
               "expected one #{unquote(locale)} paragraph containing #{inspect(phrase)} on /terms"

        assert class =~ "leading-relaxed"
        refute class =~ "truncate"
        refute class =~ "nowrap"
      end

      text = document |> LazyHTML.query("main") |> LazyHTML.text()
      refute text =~ "a board can have up to 3 people"
      refute text =~ "can delete their own account in their account settings"
    end
  end

  # The "Last updated" date is translated text, not an English constant, so a
  # German reader sees a German month on every legal page.
  for {path, localized, english} <- [
        {"/terms", "21. Oktober 2026", "October 21, 2026"},
        {"/acceptable-use", "11. Juni 2026", "June 11, 2026"},
        {"/privacy", "29. Dezember 2026", "December 29, 2026"},
        {"/security", "14. Mai 2026", "May 14, 2026"}
      ] do
    test "GET #{path} shows the Last updated date with a German month under de", %{conn: conn} do
      body =
        conn
        |> Plug.Test.init_test_session(%{"locale" => "de"})
        |> get(unquote(path))
        |> html_response(200)

      assert body =~ "Zuletzt aktualisiert: #{unquote(localized)}"
      refute body =~ unquote(english)
    end
  end

  test "GET /privacy", %{conn: conn} do
    conn = get(conn, ~p"/privacy")
    body = html_response(conn, 200)
    assert body =~ "Privacy Policy"
    assert body =~ "Information we collect"
    assert body =~ "Your rights"
    assert body =~ "Contact us"
  end

  test "GET /privacy discloses that org-admins can view and export audit events", %{
    conn: conn
  } do
    body = conn |> get(~p"/privacy") |> html_response(200)

    assert body =~
             ~r/id="privacy-organization-administrators"[^>]*>\s*<strong>Organization administrators<\/strong>/

    assert body =~ "can view and export that Organization&#39;s security audit events"
  end

  # The Organization disclosures must render translated under every locale,
  # not fall back to English. The locale is seeded into the session so
  # KanbanWeb.Plugs.Locale runs.
  @privacy_organization_translations %{
    "de" => [
      "speichern wir den Namen und die Adresse der Organisation",
      "die Mitglieder der Organisation einschließlich ihrer Namen, E-Mail-Adressen und Rollen",
      "wenn Ihre Organisation Single Sign-On (SSO) aktiviert",
      "zum Beispiel Unterlagen zu Vereinbarungen mit Organisationen"
    ],
    "es" => [
      "almacenamos el nombre y la dirección de la organización",
      "pueden ver los miembros de la organización",
      "si tu organización activa el inicio de sesión único (SSO)",
      "registros relacionados con los acuerdos de las organizaciones"
    ],
    "fr" => [
      "nous enregistrons le nom et l'adresse de l'organisation",
      "ses administrateurs peuvent voir les membres de l'organisation",
      "si votre organisation active l'authentification unique (SSO)",
      "les documents liés aux accords conclus avec des organisations"
    ],
    "ja" => [
      "担当者の氏名・電話番号・メールアドレスを保存します",
      "組織のメンバー（氏名、メールアドレス、ロールを含む）",
      "組織がシングルサインオン（SSO）を有効にしている場合",
      "（例：組織との契約に関する記録）"
    ],
    "pt" => [
      "armazenamos o nome e o endereço da organização",
      "podem ver os membros da organização",
      "se a sua organização ativar o login único (SSO)",
      "registros relacionados a acordos com organizações"
    ],
    "zh" => [
      "我们会存储该组织的名称和地址",
      "该组织的成员（包括其姓名、电子邮件地址和角色）",
      "如果你的组织启用了单点登录（SSO）",
      "（例如与组织协议相关的记录）"
    ]
  }

  # Each new list item, the release announcement list (W2905) included, keeps
  # the "<strong>label</strong> — body" structure under every locale, with
  # both the label and the body translated.
  @privacy_organization_labels %{
    "de" => {"Organisationsinformationen", "Single Sign-On", "Liste für Release-Ankündigungen"},
    "es" =>
      {"Información de la organización", "Inicio de sesión único",
       "Lista de anuncios de versiones"},
    "fr" =>
      {"Informations sur l'organisation", "Authentification unique",
       "Liste des annonces de version"},
    "ja" => {"組織の情報", "シングルサインオン", "リリースのお知らせリスト"},
    "pt" => {"Informações da organização", "Login único", "Lista de anúncios de versões"},
    "zh" => {"组织信息", "单点登录", "版本发布通知列表"}
  }

  for {locale, expected} <- @privacy_organization_translations do
    test "GET /privacy renders the Organization disclosures translated under #{locale}",
         %{conn: conn} do
      document =
        conn
        |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
        |> get(~p"/privacy")
        |> html_response(200)
        |> LazyHTML.from_document()

      text = document |> LazyHTML.query("main") |> LazyHTML.text()

      for phrase <- unquote(expected) do
        assert text =~ phrase,
               "expected #{inspect(phrase)} on /privacy under #{unquote(locale)}"
      end

      refute text =~ "if your company has an Organization on Stride"
      refute text =~ "if your Organization enables single sign-on"

      {org_label, sso_label, release_label} =
        Map.fetch!(@privacy_organization_labels, unquote(locale))

      for {id, label, english} <- [
            {"privacy-organization-information", org_label, "Organization information"},
            {"privacy-single-sign-on", sso_label, "Single sign-on"},
            {"privacy-release-announcements", release_label, "Release announcement list"}
          ] do
        item = LazyHTML.query(document, "main section li##{id}")

        assert item |> LazyHTML.query("strong") |> LazyHTML.text() |> String.trim() == label
        refute item |> LazyHTML.text() =~ english

        assert item |> LazyHTML.text() |> String.replace(~r/\s+/u, " ") |> String.trim() =~
                 ~r/^#{Regex.escape(label)} — \S/u
      end
    end
  end

  # The Code diffs section (W2999) states the diff lifecycle: kept only for a
  # task that needs review, deleted when the review is decided, never exported,
  # refusable by an Organization policy, and kept by backups until they expire.
  @privacy_code_diffs_translations %{
    "en" =>
      {"Code diffs", "only for a task that needs a human review",
       "never included in a workspace export", "refuses all code diffs",
       "until the backup expires"},
    "de" =>
      {"Code-Diffs", "Prüfung durch einen Menschen", "in einem Workspace-Export",
       "alle Code-Diffs ablehnt", "bis das Backup abläuft"},
    "es" =>
      {"Diffs de código", "revisión humana", "exportación del espacio de trabajo",
       "rechaza todos los diffs de código", "hasta que la copia caduca"},
    "fr" =>
      {"Diffs de code", "relecture humaine", "exportation de l'espace de travail",
       "refuse tous les diffs de code", "jusqu'à leur expiration"},
    "ja" => {"コード差分", "人によるレビュー", "ワークスペースのエクスポート", "すべてのコード差分を拒否する", "有効期限が切れるまで"},
    "pt" =>
      {"Diffs de código", "revisão humana", "exportação do espaço de trabalho",
       "recusa todos os diffs de código", "até o backup expirar"},
    "zh" => {"代码差异", "需要人工审查", "工作区导出", "拒绝所有代码差异", "直到备份过期"}
  }

  for {locale, {heading, review_phrase, export_phrase, policy_phrase, backup_phrase}} <-
        @privacy_code_diffs_translations do
    test "GET /privacy renders the Code diffs section under #{locale}", %{conn: conn} do
      section =
        conn
        |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
        |> get(~p"/privacy")
        |> html_response(200)
        |> LazyHTML.from_document()
        |> LazyHTML.query("main section#privacy-code-diffs")

      assert section |> LazyHTML.query("h2") |> LazyHTML.text() |> String.trim() ==
               unquote(heading)

      lifecycle = section |> LazyHTML.query("#privacy-code-diffs-lifecycle") |> LazyHTML.text()
      assert lifecycle =~ unquote(review_phrase)
      assert lifecycle =~ unquote(export_phrase)

      assert section |> LazyHTML.query("#privacy-code-diffs-policy") |> LazyHTML.text() =~
               unquote(policy_phrase)

      assert section |> LazyHTML.query("#privacy-code-diffs-backups") |> LazyHTML.text() =~
               unquote(backup_phrase)

      if unquote(locale) != "en" do
        text = LazyHTML.text(section)

        for english <- [
              "When an AI agent completes a task",
              "needs a human review",
              "We delete a diff",
              "workspace export",
              "security policy that refuses",
              "Database backups"
            ] do
          refute text =~ english, "#{unquote(locale)} shows #{inspect(english)}"
        end
      end
    end
  end

  # The Developer Guidebook states the same diff lifecycle as the privacy
  # page, so a change to one that leaves the other behind fails here (W2999).
  test "the diff docs state the lifecycle the privacy page states" do
    contract = File.read!("docs/diff-contract.md")

    for fact <- [
          "The server stores the array only for a task whose `needs_review` is `true`",
          "approving the task or requesting changes clears it to `[]`",
          "when the task moves into a Done column by any path, and when the task is archived",
          "The workspace export never includes `changed_files`",
          "`refuse_code_diffs`",
          "a backup taken while a diff was stored keeps it until that backup expires"
        ] do
      assert contract =~ fact, "docs/diff-contract.md lost #{inspect(fact)}"
    end

    ios_cache = File.read!("docs/ios-cache.md")
    assert ios_cache =~ "[diff-contract.md](diff-contract.md#field-location)"
    assert ios_cache =~ "changes are requested here as well as when it is approved"

    for {name, text} <- [{"docs/diff-contract.md", contract}, {"docs/ios-cache.md", ios_cache}] do
      refute text =~ ~r/diffs? (are|is) kept after (the )?review/i, name
      refute text =~ ~r/kept indefinitely/i, name
    end
  end

  # The Umami disclosure (W2897) renders translated under every locale, with
  # the "<strong>label</strong> — body" structure and the provider named.
  @privacy_analytics_labels %{
    "en" => "Analytics",
    "de" => "Analyse",
    "es" => "Analítica",
    "fr" => "Mesure d'audience",
    "ja" => "アクセス解析",
    "pt" => "Análise de uso",
    "zh" => "访问分析"
  }

  for {locale, label} <- @privacy_analytics_labels do
    test "GET /privacy describes Umami analytics under #{locale}", %{conn: conn} do
      item =
        conn
        |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
        |> get(~p"/privacy")
        |> html_response(200)
        |> LazyHTML.from_document()
        |> LazyHTML.query("main section li#privacy-analytics")

      text = item |> LazyHTML.text() |> String.replace(~r/\s+/u, " ") |> String.trim()

      assert item |> LazyHTML.query("strong") |> LazyHTML.text() |> String.trim() ==
               unquote(label)

      assert text =~ ~r/^#{Regex.escape(unquote(label))} — \S/u
      assert text =~ "Umami"
      assert text =~ "GitHub"

      if unquote(locale) != "en" do
        refute text =~ "cookie-free analytics service"
      end
    end
  end

  describe "GET /privacy Organizations" do
    test "lists the Organization data collected and who can see it", %{conn: conn} do
      body = conn |> get(~p"/privacy") |> html_response(200)

      assert body =~
               ~r/id="privacy-organization-information"[^>]*>\s*<strong>Organization information<\/strong>/

      assert body =~
               "we store the Organization&#39;s name and address and a contact person&#39;s name, phone number and email address."

      assert body =~
               "We use them to set up and administer the Organization and its agreement with us."

      assert body =~ "The Organization&#39;s org-admins and the Stride team can see them."
    end

    test "discloses what org-admins can see, including actor emails and IP addresses in the audit log",
         %{conn: conn} do
      body = conn |> get(~p"/privacy") |> html_response(200)

      assert body =~
               "its org-admins can see the Organization&#39;s members, including their names, email addresses and roles, and its workspaces and boards."

      assert body =~
               "including your email address and IP address when you are the person who acted in that Organization."
    end

    test "mentions SSO processing for Organizations that enable it", %{conn: conn} do
      body = conn |> get(~p"/privacy") |> html_response(200)

      assert body =~ ~r/id="privacy-single-sign-on"[^>]*>\s*<strong>Single sign-on<\/strong>/

      assert body =~
               "if your Organization enables single sign-on (SSO), we process the identity details"
    end

    test "describes the release announcement list: what it stores, double opt-in and unsubscribing",
         %{conn: conn} do
      document = conn |> get(~p"/privacy") |> html_response(200) |> LazyHTML.from_document()
      item = LazyHTML.query(document, "main section li#privacy-release-announcements")

      assert item |> LazyHTML.query("strong") |> LazyHTML.text() |> String.trim() ==
               "Release announcement list"

      text = item |> LazyHTML.text() |> String.replace(~r/\s+/u, " ")

      assert text =~
               "we store your email address, your language, the consent wording you agreed to and when, and whether and when you confirmed the address."

      assert text =~ "only after you confirm the address from the email we send"
      assert text =~ "An account never joins the list by itself."

      assert text =~
               "Every email has an unsubscribe link, and unsubscribing deletes your address from the list at once."
    end

    test "retention refers to Organization agreements, not billing, and keeps self-service deletion",
         %{conn: conn} do
      body = conn |> get(~p"/privacy") |> html_response(200)

      assert body =~ "(for example, records related to Organization agreements)"
      refute body =~ "billing"
      assert body =~ "You can delete your account yourself in your account settings."
      assert body =~ "Delete your account and your personal data."
    end

    test "keeps every existing section heading", %{conn: conn} do
      document = conn |> get(~p"/privacy") |> html_response(200) |> LazyHTML.from_document()

      headings =
        document
        |> LazyHTML.query("main h2")
        |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

      assert headings == [
               "Information we collect",
               "Mobile apps",
               "How we use your information",
               "Data sharing",
               "Data retention",
               "Code diffs",
               "Your rights",
               "Cookies and local storage",
               "Security",
               "Changes to this policy",
               "Contact us"
             ]
    end
  end

  test "GET /security", %{conn: conn} do
    conn = get(conn, ~p"/security")
    body = html_response(conn, 200)
    assert body =~ "Authentication and access"
    assert body =~ "Transport and storage"
    assert body =~ "Vulnerability disclosure"
    assert body =~ "security@letstango.ca"
  end

  test "the legal page headings shrink and hyphenate on phones, so a long German word fits",
       %{conn: conn} do
    for path <- [~p"/terms", ~p"/privacy", ~p"/acceptable-use", ~p"/security"] do
      [class] =
        conn
        |> init_test_session(%{locale: "de"})
        |> get(path)
        |> html_response(200)
        |> LazyHTML.from_document()
        |> LazyHTML.query("main h1")
        |> LazyHTML.attribute("class")

      for token <- ~w(text-3xl sm:text-4xl break-words hyphens-auto) do
        assert token in String.split(class), "#{path} h1 lacks #{token}"
      end
    end
  end

  test "/privacy states the 90-day audit retention and that an Organization's own setting governs its events",
       %{conn: conn} do
    text =
      conn
      |> get(~p"/privacy")
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query("#privacy-retention")
      |> LazyHTML.text()

    assert text =~ "retained for up to 90 days"
    assert text =~ "kept for as long as that Organization's retention setting says"

    de =
      conn
      |> init_test_session(%{locale: "de"})
      |> get(~p"/privacy")
      |> html_response(200)

    assert de =~ "Aufbewahrungseinstellung dieser Organisation"
  end

  # §11.3 of the retention and legal hold design: a hold can keep personal
  # data longer than the usual periods, and account deletion still works.
  @privacy_legal_matter %{
    "en" => {"for as long as a legal matter requires", "the account is still removed"},
    "de" => {"wie es ein Rechtsverfahren erfordert", "Das Konto wird trotzdem entfernt"},
    "es" =>
      {"durante el tiempo que lo requiera un asunto legal", "la cuenta se elimina igualmente"},
    "fr" =>
      {"aussi longtemps qu'une affaire juridique l'exige", "le compte est tout de même supprimé"},
    "ja" => {"法的案件に必要な期間保持", "アカウントは削除されます"},
    "pt" => {"pelo tempo que um assunto jurídico exigir", "a conta é removida mesmo assim"},
    "zh" => {"在法律事务需要的期间内保留其数据", "账户仍会被删除"}
  }

  for {locale, {legal_matter, account_removed}} <- @privacy_legal_matter do
    test "GET /privacy says an Organization may keep its data for a legal matter, translated in every locale (#{locale})",
         %{conn: conn} do
      text =
        conn
        |> init_test_session(%{locale: unquote(locale)})
        |> get(~p"/privacy")
        |> html_response(200)
        |> LazyHTML.from_document()
        |> LazyHTML.query("#privacy-retention")
        |> LazyHTML.text()

      assert text =~ unquote(legal_matter)
      assert text =~ unquote(account_removed)

      if unquote(locale) != "en" do
        refute text =~ "legal matter requires"
        refute text =~ "still removed"
      end
    end
  end

  test "/privacy discloses that audit events about a deleted account are kept", %{conn: conn} do
    text =
      conn
      |> get(~p"/privacy")
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query("#privacy-deletion")
      |> LazyHTML.text()

    assert text =~ "we delete your account record"
    assert text =~ "including your email address and IP address, are not removed"
    assert text =~ "can still see the events that belong to it"

    for {locale, fragment} <- [
          {"de", "werden beim Löschen Ihres Kontos nicht entfernt"},
          {"ja", "アカウントを削除しても消去されません。"}
        ] do
      body =
        conn
        |> init_test_session(%{locale: locale})
        |> get(~p"/privacy")
        |> html_response(200)

      assert body =~ fragment
    end
  end

  test "/privacy and /terms say an identity provider can disable an account and how to have it deleted",
       %{conn: conn} do
    privacy = conn |> get(~p"/privacy") |> html_response(200) |> LazyHTML.from_document()
    terms = conn |> get(~p"/terms") |> html_response(200) |> LazyHTML.from_document()

    assert privacy |> LazyHTML.query("#privacy-single-sign-on") |> LazyHTML.text() =~
             "that provider can create, update and disable your account"

    for {document, id} <- [{privacy, "#privacy-deletion"}, {terms, "#terms-account-deletion"}] do
      assert document |> LazyHTML.query(id) |> LazyHTML.text() =~
               "has disabled your account, you cannot sign in to delete it yourself; email us at the address below"
    end

    de =
      conn
      |> init_test_session(%{locale: "de"})
      |> get(~p"/terms")
      |> html_response(200)

    assert de =~ "schreiben Sie uns an die unten genannte Adresse"
  end

  describe "GET /pricing" do
    test "the hero says hosted Stride is free for individuals and small teams", %{conn: conn} do
      body = conn |> get(~p"/pricing") |> html_response(200)

      assert body =~ "free to use hosted for individuals and small teams"
      refute body =~ "managed for you"
    end

    test "the switching FAQ says who can export and that free users email us to move",
         %{conn: conn} do
      faq =
        conn
        |> get(~p"/pricing")
        |> html_response(200)
        |> LazyHTML.from_document()
        |> LazyHTML.query("#faq-switch-hosting")

      text = LazyHTML.text(faq)

      assert text =~ "An Organization's org-admins export a workspace"
      assert text =~ "we import it on the other side"

      assert text =~
               "On the free plan, email enterprise@letstango.ca and we will help you move."

      refute text =~ "Export your workspace from one and import it into the other"

      assert faq |> LazyHTML.query("a[href='mailto:enterprise@letstango.ca']") |> Enum.count() ==
               1
    end

    test "shows exactly two plans, Free and Organization", %{conn: conn} do
      document = conn |> get(~p"/pricing") |> html_response(200) |> LazyHTML.from_document()

      plan_names =
        document
        |> LazyHTML.query("[id^='plan-'] h2")
        |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

      assert plan_names == ["Free", "Organization"]
      assert document |> LazyHTML.query("#plan-free") |> Enum.count() == 1
      assert document |> LazyHTML.query("#plan-organization") |> Enum.count() == 1
    end

    test "the Free plan states its limits and what it includes", %{conn: conn} do
      document = conn |> get(~p"/pricing") |> html_response(200) |> LazyHTML.from_document()
      free = document |> LazyHTML.query("#plan-free") |> LazyHTML.text()

      assert free =~ "Unlimited boards, tasks and goals"
      assert free =~ "Up to 3 people per board — AI agents do not count"
      assert free =~ "The full REST API and client-side hooks"
      assert free =~ "Metrics and exports"
      assert free =~ "Access to our Slack #stride-community channel"
      refute free =~ "#stride-support"

      assert document
             |> LazyHTML.query("#plan-free span.whitespace-nowrap")
             |> LazyHTML.text() == "#stride-community"
    end

    test "the Organization plan includes its own private support channel", %{conn: conn} do
      document = conn |> get(~p"/pricing") |> html_response(200) |> LazyHTML.from_document()
      organization = document |> LazyHTML.query("#plan-organization") |> LazyHTML.text()

      assert organization =~ "Everything in Free"

      text =
        document
        |> LazyHTML.query("#plan-organization #organization-support")
        |> LazyHTML.text()
        |> String.replace(~r/\s+/, " ")

      assert text =~
               "Your own Slack support channel that only your organization can see, with a response to support questions within 24 hours"

      assert text =~ "For every 100 users, or part of 100, add 2 people to the channel."
      assert text =~ "For example, 60 users get 2 people and 110 users get 4."
      refute organization =~ "#stride-support"
    end

    test "the Organization plan lists the twelve paid features and a contact call to action",
         %{conn: conn} do
      document = conn |> get(~p"/pricing") |> html_response(200) |> LazyHTML.from_document()
      organization = LazyHTML.query(document, "#plan-organization")
      text = LazyHTML.text(organization)

      for feature <- [
            "Notifications",
            "Organization audit log",
            "Single sign-on (SSO)",
            "Workspaces",
            "Bulk actions",
            "Integrations (webhooks)",
            "Task telemetry fields",
            "MCP access",
            "Attachments",
            "Audit log streaming",
            "Signed audit exports",
            "Retention and legal hold"
          ] do
        assert text =~ feature
      end

      assert text =~ "no user or board limits"

      assert organization
             |> LazyHTML.query("a[href='mailto:enterprise@letstango.ca']")
             |> LazyHTML.text() =~ "Talk to us"
    end

    # The Attachments item reuses the "Attachments" msgid, so each locale must
    # render its translation as one item of its own, not fall back to English.
    for {locale, expected} <- %{
          "de" => "Anhänge",
          "es" => "Archivos adjuntos",
          "fr" => "Pièces jointes",
          "ja" => "添付ファイル",
          "pt" => "Anexos",
          "zh" => "附件"
        } do
      test "the Organization plan lists Attachments translated under #{locale}", %{conn: conn} do
        items =
          conn
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
          |> get(~p"/pricing")
          |> html_response(200)
          |> LazyHTML.from_document()
          |> LazyHTML.query("#plan-organization li")
          |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

        assert unquote(expected) in items
        refute "Attachments" in items
      end
    end

    # Audit log streaming and signed audit exports are new msgids, so each
    # locale must render its own translation of both as items of their own.
    for {locale, {streaming, exports}} <- %{
          "de" => {"Audit-Protokoll-Streaming", "Signierte Audit-Exporte"},
          "es" =>
            {"Transmisión del registro de auditoría", "Exportaciones de auditoría firmadas"},
          "fr" => {"Diffusion du journal d'audit", "Exports d'audit signés"},
          "ja" => {"監査ログのストリーミング", "署名付き監査エクスポート"},
          "pt" => {"Streaming do log de auditoria", "Exportações de auditoria assinadas"},
          "zh" => {"审计日志流式传输", "签名审计导出"}
        } do
      test "the pricing page renders the new features in every locale: #{locale}",
           %{conn: conn} do
        items =
          conn
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
          |> get(~p"/pricing")
          |> html_response(200)
          |> LazyHTML.from_document()
          |> LazyHTML.query("#plan-organization li")
          |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

        assert unquote(streaming) in items
        assert unquote(exports) in items
        refute "Audit log streaming" in items
        refute "Signed audit exports" in items
      end
    end

    # Retention and legal hold is a new msgid, so each locale must render its
    # own translation as an item of its own, not fall back to English.
    for {locale, expected} <- %{
          "de" => "Aufbewahrungsfristen und rechtliche Aufbewahrung",
          "es" => "Conservación y retención legal",
          "fr" => "Durée de conservation et conservation légale",
          "ja" => "保持期間とリーガルホールド",
          "pt" => "Prazo de retenção e retenção legal",
          "zh" => "数据保留与法律保全"
        } do
      test "the pricing page renders Retention and legal hold translated in every locale: #{locale}",
           %{conn: conn} do
        items =
          conn
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
          |> get(~p"/pricing")
          |> html_response(200)
          |> LazyHTML.from_document()
          |> LazyHTML.query("#plan-organization li")
          |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

        assert unquote(expected) in items
        refute "Retention and legal hold" in items
      end
    end

    test "the Organization plan costs $12 CAD or $10 USD per user a month for up to 250 users",
         %{conn: conn} do
      document = conn |> get(~p"/pricing") |> html_response(200) |> LazyHTML.from_document()

      price =
        document |> LazyHTML.query("#plan-organization #organization-price") |> LazyHTML.text()

      limit =
        document
        |> LazyHTML.query("#plan-organization #organization-price-limit")
        |> LazyHTML.text()

      assert price =~ "$12 CAD"
      assert price =~ "$10 USD"
      assert price =~ "per user / month"

      # The "/" between the prices is hidden from screen readers, which hear "or".
      assert document
             |> LazyHTML.query("#organization-price [aria-hidden=true]")
             |> LazyHTML.text() ==
               "/"

      assert document |> LazyHTML.query("#organization-price .sr-only") |> LazyHTML.text() == "or"
      assert limit =~ "For up to 250 users. More than 250? Contact us for pricing."
      refute document |> LazyHTML.query("#plan-free") |> LazyHTML.text() =~ "$12"

      assert document |> LazyHTML.query("#contact") |> LazyHTML.text() =~
               "For more than 250 users, we will send you a price."
    end

    test "shows the Organization price in German", %{conn: conn} do
      body = conn |> get(~p"/pricing?locale=de") |> html_response(200)

      assert body =~ "12 CAD"
      assert body =~ "10 USD"
      assert body =~ "pro Benutzer / Monat"
      refute body =~ "per user / month"
    end

    test "has no trial, checkout or old plan wording", %{conn: conn} do
      body = conn |> get(~p"/pricing") |> html_response(200)

      refute body =~ "Start free trial"
      refute body =~ "Up to 25 users"
      refute body =~ "Team plan"
      refute body =~ "Most popular"
      refute body =~ "Enterprise"
      refute body =~ "Solo"
    end

    test "the FAQ explains who counts toward the free member limit", %{conn: conn} do
      body = conn |> get(~p"/pricing") |> html_response(200)

      assert body =~ "Frequently asked questions"
      assert body =~ "Who counts toward the 3-person limit on a free board?"
      assert body =~ "Only the human members of the board, including its owner."
    end

    test "has the #contact target the lock prompts and member cap link to", %{conn: conn} do
      document = conn |> get(~p"/pricing") |> html_response(200) |> LazyHTML.from_document()
      contact = LazyHTML.query(document, "#contact")

      assert Enum.count(contact) == 1
      assert LazyHTML.text(contact) =~ "Get Stride for your organization"

      assert contact
             |> LazyHTML.query("a[href='mailto:enterprise@letstango.ca']")
             |> LazyHTML.text() =~ "Talk to us"
    end

    test "renders the same two plans for a signed-in user", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})
      body = conn |> get(~p"/pricing") |> html_response(200)

      assert body =~ ~s(id="plan-free")
      assert body =~ ~s(id="plan-organization")
      assert body =~ ~s(id="contact")
      refute body =~ "Start free trial"
    end
  end

  # One screenshot per showcase slot, captured from demo data
  # (priv/static/images/marketing/README.md). marketing_images_test.exs checks
  # each file exists and declares its real size.
  @product_images ~w(
    product-hero.png
    product-boards.png
    product-board.png
    product-goal.png
    product-task-detail.png
    product-task-schema.png
    product-review-queue.png
    product-review-diff.png
    product-agent-activity.png
    product-my-work.png
    product-target.png
    product-notifications.png
    product-integrations.png
    product-board-metrics.png
    product-metrics.png
    product-compliance.png
    product-workspaces.png
    product-free-boards.png
    product-org-console.png
    product-audit-log.png
    product-security-policy.png
    product-sso.png
    product-scim.png
  )

  test "GET /product", %{conn: conn} do
    # Served by PageController :product to a visitor who is not signed in.
    body = conn |> get(~p"/product") |> html_response(200)

    # The hero, then the Plan, Build and Review themes in that order.
    assert body =~ "The board your people and your agents share."

    positions =
      for id <- ~w(plan build review) do
        assert body =~ ~s(id="#{id}"), "expected the #{id} theme"
        body |> :binary.match(~s(id="#{id}")) |> elem(0)
      end

    assert positions == Enum.sort(positions)
    assert body =~ "Plan at the level you think at"
    assert body =~ "Structured schema, not free-text"
    assert body =~ "Approve with the evidence in front of you"

    for image <- @product_images do
      assert body =~ "/images/marketing/#{image}", "expected #{image} on /product"
    end

    # No placeholder or old mockup is left on the page.
    refute body =~ "image-placeholder"

    refute body =~
             ~r{/images/(boards|kanban_board|task_detail|goal_view|review_queue|agent_activity|workspace_metrics)\.png}

    # Claims the code does not back are gone (W2457).
    refute body =~ "J/K navigates"
    refute body =~ "The columns are fixed"
    refute body =~ "split by agent vs human"
    refute body =~ "which test covers each acceptance criterion"
    refute body =~ "not-started, unclaimed tasks"

    # Secondary text uses ink tokens, never an opacity class (D214).
    main = body |> LazyHTML.from_document() |> LazyHTML.query("main") |> LazyHTML.to_html()
    refute main =~ ~r/text-base-content[^"]*opacity-\d/
  end

  # The Operate theme (W2458): each subsection's heading, its screenshot (or,
  # for MCP, the code snippet) and the Resources guide it links to, in page
  # order.
  @operate_sections [
    {"See what every agent is doing", "product-agent-activity.png", "watching-your-agents"},
    {"Everything assigned to you, on one page", "product-my-work.png", "your-work-across-boards"},
    {"Plan toward a date across boards", "product-target.png", "planning-with-targets"},
    {"Told when work needs you", "product-notifications.png",
     "staying-informed-with-notifications"},
    {"Send board events to Slack, Discord or your own service", "product-integrations.png",
     "connecting-webhooks-slack-and-discord"},
    {"Let agents work through MCP", nil, "connecting-an-mcp-client"}
  ]

  test "GET /product describes the Agents page's tiles, not its removed roster", %{conn: conn} do
    body = conn |> get(~p"/product") |> html_response(200)
    text = body |> LazyHTML.from_document() |> LazyHTML.query("#operate p") |> LazyHTML.text()

    assert text =~ "a tile for each task an agent holds"
    refute text =~ "success rate"
    refute text =~ "live feed"
  end

  test "GET /product shows the operate sections and links to their guides", %{conn: conn} do
    body = conn |> get(~p"/product") |> html_response(200)

    # Operate follows Review.
    [review_at, operate_at] =
      for id <- ~w(review operate), do: body |> :binary.match(~s(id="#{id}")) |> elem(0)

    assert review_at < operate_at
    assert body =~ "Keep work moving once it starts"

    operate = body |> LazyHTML.from_document() |> LazyHTML.query("main section#operate")

    headings = operate |> LazyHTML.query("h3") |> Enum.map(&LazyHTML.text/1)
    assert Enum.map(headings, &String.trim/1) == Enum.map(@operate_sections, &elem(&1, 0))

    srcs = operate |> LazyHTML.query("img") |> LazyHTML.attribute("src")
    expected_images = for {_, image, _} <- @operate_sections, image, do: image
    assert length(srcs) == length(expected_images)

    for {src, image} <- Enum.zip(srcs, expected_images) do
      assert src =~ "/images/marketing/#{image}", "expected #{image}, got #{src}"
    end

    # The MCP subsection shows a code block instead of a screenshot. It
    # scrolls sideways at 375px instead of widening the page, can be
    # scrolled with the keyboard, and carries only placeholders.
    [pre] = operate |> LazyHTML.query("pre") |> Enum.to_list()

    assert pre
           |> LazyHTML.attribute("class")
           |> hd()
           |> String.split()
           |> Enum.member?("overflow-x-auto")

    assert LazyHTML.attribute(pre, "tabindex") == ["0"]

    snippet = pre |> LazyHTML.query("code") |> LazyHTML.text()
    assert snippet == KanbanWeb.PageHTML.mcp_snippet()
    assert snippet =~ "claude mcp add --transport http stride"
    assert snippet =~ "/api/mcp"
    assert snippet =~ "Bearer ${STRIDE_API_TOKEN}"
    refute snippet =~ "stridelikeaboss"
    refute snippet =~ ~r/stride_(dev|test|prod|live)_/

    # One link per subsection, each to a Resources guide that exists.
    for {_heading, _image, guide_id} <- @operate_sections do
      href = "/resources/#{guide_id}"
      links = LazyHTML.query(operate, ~s(a[href="#{href}"]))
      assert Enum.count(links) == 1, "expected one link to #{href}"
      assert {:ok, _guide} = KanbanWeb.ResourcesLive.HowToData.get_how_to(guide_id)
      assert build_conn() |> get(href) |> html_response(200)
    end
  end

  test "PageHTML.mcp_snippet/0 adds the MCP server with a placeholder host and token" do
    lines = String.split(KanbanWeb.PageHTML.mcp_snippet(), "\n")

    assert lines == [
             ~s(export STRIDE_URL="https://your-stride-host"),
             ~s(export STRIDE_API_TOKEN="paste-your-token-here"),
             ~S(claude mcp add --transport http stride "${STRIDE_URL}/api/mcp" ) <> "\\",
             ~S(  --header "Authorization: Bearer ${STRIDE_API_TOKEN}")
           ]
  end

  # The Measure and Govern themes (W2459): per section, each subsection's
  # heading, its screenshot and the Resources guide it links to, in page order.
  # Two Measure subsections share a guide, so links are counted per subsection.
  @measure_govern_sections [
    {"measure",
     [
       {"Flow metrics for every board", "product-board-metrics.png", "metrics-dashboard"},
       {"Trends across all your boards", "product-metrics.png",
        "workspace-and-compliance-metrics"},
       {"See how agents follow your workflow", "product-compliance.png",
        "workspace-and-compliance-metrics"}
     ]},
    {"govern",
     [
       {"A workspace for each team", "product-workspaces.png", "working-in-a-workspace"},
       {"Free boards and paid boards", "product-free-boards.png", "free-and-paid-boards"},
       {"One console for org-admins", "product-org-console.png",
        "administering-your-organization"},
       {"An audit log of security events", "product-audit-log.png",
        "reading-the-organization-audit-log"},
       {"Require two-factor for every member", "product-security-policy.png",
        "organization-security-policy"},
       {"Single sign-on with your identity provider", "product-sso.png",
        "setting-up-single-sign-on"},
       {"Provision people with SCIM", "product-scim.png", "provisioning-users-with-scim"}
     ]}
  ]

  test "GET /product shows the measure and govern sections and links to their guides", %{
    conn: conn
  } do
    body = conn |> get(~p"/product") |> html_response(200)

    # Operate, then Measure, then Govern, then the closing call to action.
    positions =
      for marker <- [~s(id="operate"), ~s(id="measure"), ~s(id="govern"), "Ready to see it run?"] do
        body |> :binary.match(marker) |> elem(0)
      end

    assert positions == Enum.sort(positions)
    assert body =~ "Know where work waits"
    assert body =~ "Run Stride for your whole organization"

    document = LazyHTML.from_document(body)

    for {section_id, subsections} <- @measure_govern_sections do
      section = LazyHTML.query(document, "main section##{section_id}")
      items = section |> LazyHTML.query("[data-showcase-item]") |> Enum.to_list()
      assert length(items) == length(subsections), "#{section_id} has #{length(items)} items"

      for {item, {heading, image, guide_id}} <- Enum.zip(items, subsections) do
        assert item |> LazyHTML.query("h3") |> LazyHTML.text() |> String.trim() == heading

        assert [src] = item |> LazyHTML.query("img") |> LazyHTML.attribute("src")
        assert src =~ "/images/marketing/#{image}", "#{heading}: expected #{image}, got #{src}"

        # Exactly one link, to a /resources/<id> guide.
        assert [href] = item |> LazyHTML.query("a") |> LazyHTML.attribute("href")
        assert href == "/resources/#{guide_id}", "#{heading} links to #{href}"
      end
    end

    # Every guide the sections link to exists and opens.
    guide_ids =
      for {_section, subsections} <- @measure_govern_sections,
          {_heading, _image, guide_id} <- subsections,
          uniq: true,
          do: guide_id

    for guide_id <- guide_ids do
      assert {:ok, _guide} = KanbanWeb.ResourcesLive.HowToData.get_how_to(guide_id)
      assert build_conn() |> get("/resources/#{guide_id}") |> html_response(200)
    end

    # Claims the code does not back stay off the page: no agent-versus-human
    # chart, and single sign-on never replaces passwords.
    refute body =~ "split by agent vs human"
    refute body =~ ~r/SSO[- ]only/i
    assert body =~ "Members who have a password can still use it."

    # The plan limits are stated as applying only when plans are switched on,
    # which is off by default.
    assert body =~ "When a Stride has its plans switched on, a free board holds up to 3 people"
    assert body =~ "With plans switched off"
  end

  # Four phrases per locale: the hero headline, a Build heading, the Operate
  # heading and the Govern heading. Like the
  # /workflows test below, the locale is seeded into the session so the real
  # KanbanWeb.Plugs.Locale path sets it.
  @product_translations %{
    "de" => [
      "Das Board, das Ihre Leute und Ihre Agenten teilen.",
      "Alles, was ein Agent braucht, in einer Aufgabe",
      "Arbeit in Bewegung halten, sobald sie beginnt",
      "Stride für Ihre gesamte Organisation"
    ],
    "es" => [
      "El tablero que comparten tu equipo y tus agentes.",
      "Todo lo que un agente necesita, en una sola tarea",
      "Mantén el trabajo en marcha una vez que empieza",
      "Usa Stride en toda tu organización"
    ],
    "fr" => [
      "Le tableau que partagent vos équipes et vos agents.",
      "Tout ce dont un agent a besoin, dans une seule tâche",
      "Faites avancer le travail une fois lancé",
      "Stride pour toute votre organisation"
    ],
    "ja" => [
      "人とエージェントが共有するボード。",
      "エージェントに必要なすべてを、1つのタスクに",
      "始まった仕事を止めない",
      "組織全体で Stride を運用する"
    ],
    "pt" => [
      "O quadro que sua equipe e seus agentes compartilham.",
      "Tudo o que um agente precisa, em uma só tarefa",
      "Mantenha o trabalho andando depois que ele começa",
      "Use o Stride em toda a sua organização"
    ],
    "zh" => [
      "你的团队与智能体共享的看板。",
      "智能体所需的一切，尽在一个任务中",
      "工作一旦开始，就让它持续推进",
      "在整个组织中运行 Stride"
    ]
  }

  for {locale, expected} <- @product_translations do
    test "GET /product renders translated copy under #{locale}", %{conn: conn} do
      body =
        conn
        |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
        |> get(~p"/product")
        |> html_response(200)

      for phrase <- unquote(expected) do
        assert body =~ phrase,
               "expected #{unquote(locale)} translation #{inspect(phrase)} on /product"
      end

      refute body =~ "The board your people and your agents share."
      refute body =~ "Everything an agent needs, in one task"
      refute body =~ "Keep work moving once it starts"
      refute body =~ "Run Stride for your whole organization"
    end
  end

  # The 375px and long-heading edge cases: every screenshot scales down to the
  # viewport, and the hero and theme headings may break and hyphenate a long
  # German or French word instead of overflowing.
  for locale <- ~w(en de fr) do
    test "GET /product keeps screenshots and headings inside a narrow screen under #{locale}",
         %{conn: conn} do
      main =
        conn
        |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
        |> get(~p"/product")
        |> html_response(200)
        |> LazyHTML.from_document()
        |> LazyHTML.query("main")

      images = LazyHTML.query(main, "img")
      assert Enum.count(images) == length(@product_images)

      for img <- images do
        [class] = LazyHTML.attribute(img, "class")
        classes = String.split(class)
        assert "max-w-full" in classes and "h-auto" in classes, "#{class} can overflow"
      end

      headings = LazyHTML.query(main, "h1, h2[id$=\"-heading\"]")
      assert Enum.count(headings) == 7

      for heading <- headings do
        [style] = LazyHTML.attribute(heading, "style")
        assert style =~ "overflow-wrap: break-word", "#{LazyHTML.text(heading)} cannot wrap"
        assert style =~ "hyphens: auto", "#{LazyHTML.text(heading)} cannot hyphenate"
      end
    end
  end

  # One screenshot per stage of the lifecycle (W2460), in page order. The Review
  # step shows two: the reviewer's report and the behaviour test matrix.
  @workflows_images ~w(
    workflows-requirements.png
    workflows-ready.png
    workflows-needs-review.png
    workflows-claim.png
    workflows-explore.png
    workflows-implement.png
    workflows-review-report.png
    workflows-review-matrix.png
    workflows-validate.png
    workflows-flagged-for-review.png
    workflows-cleared-to-ship.png
  )

  @workflows_sections ~w(requirements getting-ready lifecycle human-review runtimes hooks quality-gates)

  test "GET /workflows", %{conn: conn} do
    conn = get(conn, ~p"/workflows")
    body = html_response(conn, 200)
    # Lifecycle column names
    assert body =~ "Backlog"
    assert body =~ "Ready"
    assert body =~ "Doing"
    assert body =~ "Review"
    assert body =~ "Done"
    # All four hook names render as code
    assert body =~ "before_doing"
    assert body =~ "after_doing"
    assert body =~ "before_review"
    assert body =~ "after_review"

    main = body |> LazyHTML.from_document() |> LazyHTML.query("main")
    images = LazyHTML.query(main, "img")

    # Every stage shows its screenshot, in page order, and nothing else.
    assert Enum.flat_map(images, &LazyHTML.attribute(&1, "src")) ==
             Enum.map(@workflows_images, &"/images/marketing/#{&1}")

    # Each one has alt text, loads lazily and scales down to a 375px screen.
    for img <- images do
      [alt] = LazyHTML.attribute(img, "alt")
      assert String.trim(alt) != ""
      assert LazyHTML.attribute(img, "loading") == ["lazy"]
      [class] = LazyHTML.attribute(img, "class")
      classes = String.split(class)
      assert "max-w-full" in classes and "h-auto" in classes, "#{class} can overflow"
    end

    # The five lifecycle steps are still disclosures, and their pictures sit
    # inside them (two for Review).
    assert main |> LazyHTML.query("details") |> Enum.count() == 5
    assert main |> LazyHTML.query("details > summary") |> Enum.count() == 5
    assert main |> LazyHTML.query("details img") |> Enum.count() == 6

    # Every content section (all but the closing call to action) carries a
    # stable id, in page order, labelled by its own heading (W2462): the home
    # feature grid and outside links point at them.
    positions =
      for id <- @workflows_sections do
        section = LazyHTML.query(main, ~s(section[id="#{id}"][aria-labelledby="#{id}-heading"]))
        assert Enum.count(section) == 1, "expected the #{id} section"
        assert section |> LazyHTML.query(~s(h2[id="#{id}-heading"])) |> Enum.count() == 1
        body |> :binary.match(~s(id="#{id}")) |> elem(0)
      end

    assert positions == Enum.sort(positions)

    # Copy that the code contradicted (W2460): new tasks land in the Backlog,
    # the claim itself moves the card to Doing, and the review queue offers
    # only Approve and Request changes.
    assert body =~ "The goal and its tasks land in the Backlog."
    refute body =~ "land in Ready"
    refute body =~ "prior to the task moving to the Doing column"
    refute body =~ "sends it back"
  end

  # Two edge cases from the W2462 polish pass, for both showcase pages: on a very
  # wide screen the copy stays in a bounded, centred column instead of running
  # edge to edge, and every light-theme screenshot keeps a --line frame and
  # rounded corners so it does not bleed into the dark theme's background.
  for path <- ~w(/product /workflows) do
    test "GET #{path} bounds its column on wide screens and frames every screenshot",
         %{conn: conn} do
      main =
        conn
        |> get(unquote(path))
        |> html_response(200)
        |> LazyHTML.from_document()
        |> LazyHTML.query("main")

      assert main |> LazyHTML.query("main > div.max-w-5xl.mx-auto") |> Enum.count() == 1

      images = LazyHTML.query(main, "img")
      refute Enum.empty?(images)

      for img <- images do
        [src] = LazyHTML.attribute(img, "src")
        [style] = LazyHTML.attribute(img, "style")
        [class] = LazyHTML.attribute(img, "class")
        assert style =~ "border: 1px solid var(--line)", "#{src} has no frame"
        assert "rounded-2xl" in String.split(class), "#{src} has square corners"
      end
    end
  end

  # The 320-375px edge case (W2462): "Der KI-Entwicklungslebenszyklus" overflowed
  # its heading box at 320px under German, so the page title and every section
  # heading may break and hyphenate a long word, as on /product.
  for locale <- ~w(en de ja) do
    test "GET /workflows keeps screenshots and headings inside a narrow screen under #{locale}",
         %{conn: conn} do
      main =
        conn
        |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
        |> get(~p"/workflows")
        |> html_response(200)
        |> LazyHTML.from_document()
        |> LazyHTML.query("main")

      for img <- LazyHTML.query(main, "img") do
        [class] = LazyHTML.attribute(img, "class")
        classes = String.split(class)
        assert "max-w-full" in classes and "h-auto" in classes, "#{class} can overflow"
      end

      headings = LazyHTML.query(main, "h1, h2[id$=\"-heading\"]")
      assert Enum.count(headings) == length(@workflows_sections) + 1

      for heading <- headings do
        [style] = LazyHTML.attribute(heading, "style")
        assert style =~ "overflow-wrap: break-word", "#{LazyHTML.text(heading)} cannot wrap"
        assert style =~ "hyphens: auto", "#{LazyHTML.text(heading)} cannot hyphenate"
      end
    end
  end

  # D210 was filed reporting empty msgstr entries for this page in all six
  # non-English locales. The premise did not hold — the reported counts came
  # from `grep -B 4 'msgstr ""'`, which false-positives on the multi-line
  # `msgstr ""` opening Gettext writes for every long string, so a fully
  # translated paragraph looks empty to that grep. Consult this test rather
  # than that grep for whether the page renders translated at all — but note
  # it samples two phrases per locale, not all 54 entries, so it guards
  # against the page falling back to English rather than proving every string
  # is translated. For that use `msgattrib --untranslated`, which is what
  # actually settled this defect.
  #
  # /workflows is a plain controller page whose locale comes from the session
  # via KanbanWeb.Plugs.Locale, so the locale is seeded into the session
  # rather than set with Gettext.put_locale/2 — that exercises the real
  # production path instead of bypassing the plug.
  @workflows_translations %{
    "de" => ["Anforderungen", "Menschliche Prüfung und Abschluss"],
    "es" => ["Requisitos", "Revisión humana y finalización"],
    "fr" => ["Exigences", "Revue humaine et complétion"],
    "ja" => ["要件", "人によるレビューと完了"],
    "pt" => ["Requisitos", "Revisão humana e conclusão"],
    "zh" => ["需求", "人工审查与完成"]
  }

  for {locale, expected} <- @workflows_translations do
    test "GET /workflows renders translated copy under #{locale}", %{conn: conn} do
      body =
        conn
        |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
        |> get(~p"/workflows")
        |> html_response(200)

      for phrase <- unquote(expected) do
        assert body =~ phrase,
               "expected #{unquote(locale)} translation #{inspect(phrase)} on /workflows"
      end

      # The English source of the second phrase must be gone, which is what
      # separates "translated" from "the catalog merely has an entry".
      refute body =~ "Human review and completion"

      # Every screenshot's alt text is translated too: none is left in English.
      english_alts = build_conn() |> get(~p"/workflows") |> html_response(200) |> image_alts()
      translated_alts = image_alts(body)

      assert length(translated_alts) == length(@workflows_images)
      english_set = MapSet.new(english_alts)
      assert translated_alts |> MapSet.new() |> MapSet.disjoint?(english_set)
    end
  end

  defp image_alts(html) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query("main img")
    |> Enum.flat_map(&LazyHTML.attribute(&1, "alt"))
  end

  # The setup sections (W2461): the runtimes with a published Stride plugin,
  # the .stride.md hook example and the quality gates. The runtime list is the
  # onboarding registry's, each checked against a public plugin repository.
  @workflows_runtimes [
    "Claude Code",
    "GitHub Copilot CLI",
    "Gemini CLI",
    "Codex CLI",
    "OpenCode",
    "Pi"
  ]
  @workflows_hooks ~w(before_doing after_doing before_review after_review after_goal)

  defp workflows_main(conn) do
    conn
    |> get(~p"/workflows")
    |> html_response(200)
    |> LazyHTML.from_document()
    |> LazyHTML.query("main")
  end

  defp texts(node, selector) do
    node |> LazyHTML.query(selector) |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  test "GET /workflows shows supported runtimes and the quality gates", %{conn: conn} do
    main = workflows_main(conn)

    # Exactly the six runtimes with a Stride plugin, each linking to its
    # public repository in a new tab, and no rule-file-only tool.
    assert texts(main, "#runtimes [data-runtime] h3 a") == @workflows_runtimes

    links = LazyHTML.query(main, "#runtimes [data-runtime] h3 a")

    assert Enum.flat_map(links, &LazyHTML.attribute(&1, "href")) ==
             Enum.map(KanbanWeb.OnboardingPlugins.agents(), & &1.workflow_url)

    for link <- links do
      [href] = LazyHTML.attribute(link, "href")
      assert String.starts_with?(href, "https://github.com/cheezy/")
      assert LazyHTML.attribute(link, "target") == ["_blank"]
      [rel] = LazyHTML.attribute(link, "rel")
      assert rel =~ "noopener"
    end

    runtimes_text = main |> LazyHTML.query("#runtimes") |> LazyHTML.text()

    for tool <- ["Cursor", "Windsurf", "Continue"] do
      refute runtimes_text =~ tool
    end

    # MCP is the route for any other client, with its guide.
    mcp = LazyHTML.query(main, ~s(#runtimes [data-runtime="mcp"]))
    assert LazyHTML.text(mcp) =~ "Any MCP client"
    assert LazyHTML.text(mcp) =~ "paid plans"

    assert mcp
           |> LazyHTML.query(~s(a[href="/resources/connecting-an-mcp-client"]))
           |> Enum.count() == 1

    # The gates are described in lifecycle order, then how work unblocks.
    gates = LazyHTML.query(main, "#quality-gates li[data-gate]")

    assert Enum.flat_map(gates, &LazyHTML.attribute(&1, "data-gate")) ==
             ~w(explore review security-review exploratory-testing dependencies)

    assert texts(main, "#quality-gates li[data-gate] h3 code") ==
             ~w(task-explorer planner task-reviewer stride-security-review stride-exploratory-testing after_goal)

    gates_text = main |> LazyHTML.query("#quality-gates [data-gate]") |> LazyHTML.text()

    positions =
      for term <-
            ~w(task-explorer task-reviewer stride-security-review stride-exploratory-testing after_goal) do
        {index, _length} = :binary.match(gates_text, term)
        index
      end

    assert positions == Enum.sort(positions)
    assert gates_text =~ "every task it depends on is Done"

    # The diagram draws the same order, from claim to Done.
    chain = texts(main, "#quality-gates > ol > li")
    assert List.first(chain) == "before_doing"
    assert List.last(chain) == "Done"

    assert Enum.filter(chain, &(&1 in ~w(task-explorer task-reviewer after_doing))) ==
             ~w(task-explorer task-reviewer after_doing)

    # The new sections add no disclosure and no screenshot.
    assert main |> LazyHTML.query("#runtimes img, #hooks img, #quality-gates img") |> Enum.count() ==
             0
  end

  test "GET /workflows lists all five hooks in the .stride.md example", %{conn: conn} do
    main = workflows_main(conn)

    [pre] = main |> LazyHTML.query("#hooks pre") |> Enum.to_list()

    # Long lines scroll inside the box on a 375px screen, and the box can take
    # keyboard focus to scroll.
    [class] = LazyHTML.attribute(pre, "class")
    assert "overflow-x-auto" in String.split(class)
    assert LazyHTML.attribute(pre, "tabindex") == ["0"]

    code = pre |> LazyHTML.query("code") |> LazyHTML.text()
    assert code == KanbanWeb.PageHTML.stride_md_snippet()

    # Every hook appears as its own section, once, in firing order — so a
    # dropped or renamed hook fails here.
    assert Regex.scan(~r/^## (\w+)$/m, code, capture: :all_but_first) |> List.flatten() ==
             @workflows_hooks

    # Each hook name renders as code beside what it is for.
    assert texts(main, "#hooks dt code") == @workflows_hooks
    assert main |> LazyHTML.query("#hooks dd") |> Enum.count() == 5

    for dd <- texts(main, "#hooks dd"), do: assert(dd != "")
  end

  test "GET /workflows renders translated copy under each locale" do
    setup_translations = %{
      "de" => ["Funktioniert mit deinem Agenten", "Die Qualitätsprüfungen rund um den Code"],
      "es" => ["Funciona con tu agente", "Los controles de calidad en torno al código"],
      "fr" => ["Fonctionne avec votre agent", "Les contrôles qualité autour du code"],
      "ja" => ["あなたのエージェントで動く", "コードを囲む品質ゲート"],
      "pt" => ["Funciona com o seu agente", "Os controles de qualidade em torno do código"],
      "zh" => ["适用于你的智能体", "围绕代码的质量关卡"]
    }

    for {locale, expected} <- setup_translations do
      body =
        build_conn()
        |> Plug.Test.init_test_session(%{"locale" => locale})
        |> get(~p"/workflows")
        |> html_response(200)

      for phrase <- expected do
        assert body =~ phrase, "expected #{locale} translation #{inspect(phrase)} on /workflows"
      end

      refute body =~ "Works with your agent"
      refute body =~ "The quality gates around the code"

      main = body |> LazyHTML.from_document() |> LazyHTML.query("main")

      # Product names and the .stride.md example are not translated.
      assert texts(main, "#runtimes [data-runtime] h3 a") == @workflows_runtimes
      assert texts(main, "#hooks dt code") == @workflows_hooks

      assert main |> LazyHTML.query("#hooks pre code") |> LazyHTML.text() ==
               KanbanWeb.PageHTML.stride_md_snippet()
    end
  end

  test "PageHTML.stride_md_snippet/0 is a generic example with no host or token" do
    snippet = KanbanWeb.PageHTML.stride_md_snippet()

    assert String.starts_with?(snippet, "# Stride Configuration\n")

    assert Regex.scan(~r/^## (\w+)$/m, snippet, capture: :all_but_first) |> List.flatten() ==
             @workflows_hooks

    # One bash block per hook.
    assert length(Regex.scan(~r/^```bash$/m, snippet)) == 5
    refute snippet =~ "://"
    refute snippet =~ ~r/stride_(dev|test|prod|live)_/
    refute snippet =~ "Bearer"
    refute snippet =~ "release"
  end

  test "PageHTML.workflow_runtimes/0 follows the onboarding registry" do
    runtimes = KanbanWeb.PageHTML.workflow_runtimes()

    assert Enum.map(runtimes, & &1.name) == @workflows_runtimes

    assert Enum.map(runtimes, &{&1.key, &1.url}) ==
             Enum.map(KanbanWeb.OnboardingPlugins.agents(), &{&1.key, &1.workflow_url})

    for runtime <- runtimes, do: assert(runtime.install =~ ~r/\S/)
  end

  test "PageHTML.workflow_gate_chain/0 marks only the last step as last" do
    chain = KanbanWeb.PageHTML.workflow_gate_chain()

    assert Enum.map(chain, &elem(&1, 2)) == List.duplicate(false, length(chain) - 1) ++ [true]

    assert Enum.map(chain, &elem(&1, 1)) |> Enum.uniq() |> Enum.sort() ==
             [:hook, :optional, :step, :subagent]

    assert [{"before_doing", :hook, false} | _] = chain
  end

  test "PageHTML.workflow_hooks/0 and workflow_quality_gates/0 cover every hook and gate" do
    assert Enum.map(KanbanWeb.PageHTML.workflow_hooks(), &elem(&1, 0)) == @workflows_hooks

    gates = KanbanWeb.PageHTML.workflow_quality_gates()

    assert Enum.map(gates, &elem(&1, 0)) ==
             ~w(explore review security-review exploratory-testing dependencies)

    # Only the two plugin-gated reviews are optional, and their pills say so.
    for {gate, pills, _title, optional?, _body} <- gates do
      assert optional? == gate in ~w(security-review exploratory-testing)
      assert optional? == Enum.any?(pills, &match?({_, :optional}, &1))
    end
  end

  test "PageHTML.workflow_pill/1 colours each kind of pill" do
    import Phoenix.Component, only: [sigil_H: 2]
    import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

    assigns = %{}

    hook =
      rendered_to_string(~H"""
      <KanbanWeb.PageHTML.workflow_pill kind={:hook}>after_goal</KanbanWeb.PageHTML.workflow_pill>
      """)

    assert hook =~ "var(--st-doing)"
    assert hook =~ "after_goal"
    refute hook =~ "border-dashed"

    optional =
      rendered_to_string(~H"""
      <KanbanWeb.PageHTML.workflow_pill kind={:optional}>
        stride-security-review
      </KanbanWeb.PageHTML.workflow_pill>
      """)

    assert optional =~ "border-dashed"
    assert optional =~ "var(--stride-violet-ink)"
  end

  describe "PageHTML.with_channel/1" do
    import Phoenix.Component, only: [sigil_H: 2]
    import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

    test "keeps the channel name on one line inside the sentence" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <KanbanWeb.PageHTML.with_channel
          text="Join our %{channel} channel today"
          channel="#stride-support"
        />
        """)

      assert html =~
               ~s(Join our <span class="whitespace-nowrap">#stride-support</span> channel today)
    end

    test "escapes both halves of the sentence and the channel name" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <KanbanWeb.PageHTML.with_channel text="<b>a</b> %{channel} <i>b</i>" channel="<x>" />
        """)

      assert html =~ "&lt;b&gt;a&lt;/b&gt;"
      assert html =~ "&lt;x&gt;"
      assert html =~ "&lt;i&gt;b&lt;/i&gt;"
      refute html =~ "<b>"
    end

    test "renders a sentence without the placeholder as written" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <KanbanWeb.PageHTML.with_channel text="No channel here" channel="#stride-support" />
        """)

      assert html =~ "No channel here"
      refute html =~ "#stride-support"
    end
  end

  test "GET /tango", %{conn: conn} do
    conn = get(conn, ~p"/tango")
    assert html_response(conn, 200)
  end

  test "GET /tango: gettext'd marketing copy is never raw'd onto the page", %{conn: conn} do
    # Asserts the template no longer ships `raw/1` on translator-controlled
    # strings. If a future change re-introduces raw/1 here, this test fails
    # before a malicious translator can land an inline <script>.
    template = File.read!("lib/kanban_web/controllers/page_html/tango.html.heex")
    refute template =~ "|> raw()"
    refute template =~ "raw("

    # Sanity: the page still renders and contains key copy fragments.
    conn = get(conn, ~p"/tango")
    body = html_response(conn, 200)
    assert body =~ "About Tango"
    assert body =~ "Our Mission"
    assert body =~ "Work With Us"
  end

  test "GET /changelog", %{conn: conn} do
    conn = get(conn, ~p"/changelog")
    assert html_response(conn, 200)
  end

  test "GET /changelog lists only release entries, newest first", %{conn: conn} do
    document = conn |> get(~p"/changelog") |> html_response(200) |> LazyHTML.from_document()

    headings =
      document
      |> LazyHTML.query("[data-changelog] section h2")
      |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

    assert headings != []
    assert Enum.all?(headings, &(&1 =~ ~r/^\[(\d+\.\d+\.\d+|Unreleased)\]/))

    versions =
      for heading <- headings,
          [_, version] <- [Regex.run(~r/^\[(\d+\.\d+\.\d+)\]/, heading)],
          do: Version.parse!(version)

    assert versions == Enum.sort(versions, {:desc, Version})
    assert document |> LazyHTML.query("[data-changelog-announcement]") |> Enum.count() == 0
  end

  test "CHANGELOG.md and the /changelog page each have at most one [Unreleased] section",
       %{conn: conn} do
    # New entries go under the existing [Unreleased] heading rather than a
    # second one, in CHANGELOG.md and in priv/changelog/body.html alike. A
    # release folds the section into its version, so there may be none.
    markdown = File.read!("CHANGELOG.md")
    body = conn |> get(~p"/changelog") |> html_response(200)

    assert length(Regex.scan(~r/^## \[Unreleased\]$/m, markdown)) <= 1
    assert length(Regex.scan(~r/\[Unreleased\]/, body)) <= 1
  end

  test "the changelog body carries the data-changelog anchor for responsive containment",
       %{conn: conn} do
    body = conn |> get(~p"/changelog") |> html_response(200)

    # W1386: the markdown-rendered changelog body (long inline <code> tokens,
    # wide tables) is kept from overflowing a 375px viewport by CSS scoped to
    # [data-changelog] in app.css (inline code breaks, tables scroll). Guard the
    # anchor so that containment can't be silently removed.
    assert body =~ "data-changelog"
  end

  test "every changelog link is underlined and coloured with the ink token", %{conn: conn} do
    # priv/changelog/body.html is not a Tailwind @source, so a utility class
    # that nothing under lib/ uses (text-primary was one) is never generated
    # and the link renders in the paragraph's colour. Underline (generated
    # because lib/ uses it) plus the inline ink token keep the links visible
    # in both themes.
    links =
      conn
      |> get(~p"/changelog")
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query("[data-changelog] section a[href]")
      |> Enum.to_list()

    assert links != []

    for link <- links do
      [href] = LazyHTML.attribute(link, "href")
      classes = link |> LazyHTML.attribute("class") |> Enum.join(" ") |> String.split()
      style = link |> LazyHTML.attribute("style") |> Enum.join(" ")

      assert "underline" in classes, "#{href} is not underlined"
      refute "text-primary" in classes, "#{href} uses text-primary, which is never generated"
      assert style =~ "color: var(--stride-orange-ink)", "#{href} has no ink colour"
    end
  end

  test "the /changelog page lists the newest release entries inside the data-changelog container",
       %{conn: conn} do
    # The entries live in hand-edited HTML, so a misplaced closing tag could
    # leave them outside the responsive containment above.
    # They belong to the newest section: [Unreleased] now, and the version a
    # release folds it into later, never an older release.
    newest =
      conn
      |> get(~p"/changelog")
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query("[data-changelog] section")
      |> Enum.at(0)

    assert newest, "the /changelog page has no sections"

    leads =
      newest
      |> LazyHTML.query("li > strong")
      |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))

    for lead <- [
          "Archived task retention.",
          "Legal holds.",
          "Exporting held data.",
          "A record when a custodian deletes their account."
        ] do
      assert lead in leads
    end

    # A held-data export is signed only on an instance with a signing key, so
    # the entry must say so rather than promise a signed archive.
    export =
      newest
      |> LazyHTML.query("li")
      |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))
      |> Enum.find(&String.starts_with?(&1, "Exporting held data."))

    assert export =~ "When the Stride instance has an audit signing key"
    assert export =~ "with no signing key the archive is unsigned"
  end

  test "the theme bootstrap resolves system preference and never strips data-theme", %{conn: conn} do
    body = conn |> get(~p"/") |> html_response(200)
    # Always resolves to a concrete data-theme so daisyUI AND the Stride
    # :where([data-theme=dark]) override (no prefers-color-scheme fallback)
    # engage together for system-dark users...
    assert body =~ ~s|matchMedia("(prefers-color-scheme: dark)")|
    assert body =~ ~s|setAttribute("data-theme"|
    # ...and tracks the user's choice separately for the 3-way toggle pill...
    assert body =~ "data-theme-choice"
    # ...and never removes data-theme (the old behavior that left a system-dark
    # user with a half-dark page).
    refute body =~ "removeAttribute"
  end

  test "all three layout theme bootstraps use the resolve-to-explicit mechanism and stay identical" do
    bootstraps =
      for layout <- ~w(root marketing app_chrome) do
        src = File.read!("lib/kanban_web/components/layouts/#{layout}.html.heex")

        assert src =~ ~s|matchMedia("(prefers-color-scheme: dark)")|,
               "#{layout} missing system resolution"

        assert src =~ "data-theme-choice", "#{layout} missing the choice attribute"
        refute src =~ "removeAttribute", "#{layout} still strips data-theme (the half-dark bug)"
        # Extract the bootstrap IIFE so the three can be compared exactly.
        [_, body] = String.split(src, "(() => {", parts: 2)
        [iife, _] = String.split(body, "})();", parts: 2)
        iife
      end

    # Stated pitfall: the three bootstraps must stay byte-identical (no drift).
    assert match?([_], Enum.uniq(bootstraps)),
           "the three layout theme bootstraps have drifted — keep them byte-identical"
  end

  describe "POST /locale/:locale" do
    test "sets locale and redirects to referer", %{conn: conn} do
      conn =
        conn
        |> put_req_header("referer", "http://localhost/boards")
        |> post(~p"/locale/en")

      assert redirected_to(conn) == "/boards"
    end

    test "redirects to root when no referer", %{conn: conn} do
      conn = post(conn, ~p"/locale/en")
      assert redirected_to(conn) == "/"
    end

    test "sets locale in session", %{conn: conn} do
      conn = post(conn, ~p"/locale/en")
      assert get_session(conn, :locale) == "en"
    end

    test "set_locale marks the choice so sign-in saves it", %{conn: conn} do
      user = Kanban.AccountsFixtures.user_fixture() |> Kanban.AccountsFixtures.set_password()
      {:ok, user} = Kanban.Accounts.update_user_locale(user, "pt")

      conn = post(conn, ~p"/locale/es")
      assert get_session(conn, :locale_choice) == "es"
      assert Kanban.Repo.reload!(user).locale == "pt"

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{
            "email" => user.email,
            "password" => Kanban.AccountsFixtures.valid_user_password()
          }
        })

      assert get_session(conn, :user_token)
      assert get_session(conn, :locale) == "es"
      refute get_session(conn, :locale_choice)
      assert Kanban.Repo.reload!(user).locale == "es"
    end

    test "a ?locale= link before sign-in is shown for the visit but not saved", %{conn: conn} do
      user = Kanban.AccountsFixtures.user_fixture() |> Kanban.AccountsFixtures.set_password()
      {:ok, user} = Kanban.Accounts.update_user_locale(user, "pt")

      conn = get(conn, ~p"/pricing?locale=es")
      assert get_session(conn, :locale) == "es"
      refute get_session(conn, :locale_choice)

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{
            "email" => user.email,
            "password" => Kanban.AccountsFixtures.valid_user_password()
          }
        })

      assert get_session(conn, :user_token)
      assert get_session(conn, :locale) == "es"
      assert Kanban.Repo.reload!(user).locale == "pt"
    end

    test "a signed-in choice leaves no mark for a later re-authentication to save",
         %{conn: conn} do
      user = Kanban.AccountsFixtures.user_fixture()

      conn = conn |> log_in_user(user) |> post(~p"/locale/fr")
      refute get_session(conn, :locale_choice)
      assert Kanban.Repo.reload!(user).locale == "fr"

      # Another device changes the saved language; re-authenticating with this
      # browser's session keeps it.
      {:ok, user} = user |> Kanban.Repo.reload!() |> Kanban.Accounts.update_user_locale("de")

      build_conn()
      |> Map.replace!(:secret_key_base, KanbanWeb.Endpoint.config(:secret_key_base))
      |> init_test_session(get_session(conn))
      |> Plug.Conn.assign(:current_scope, Kanban.Accounts.Scope.for_user(user))
      |> KanbanWeb.UserAuth.log_in_user(user)

      assert Kanban.Repo.reload!(user).locale == "de"
    end

    test "a choice made on a ?locale= page redirects without the link's language",
         %{conn: conn} do
      conn =
        conn
        |> put_req_header("referer", "http://localhost/pricing?locale=de&section=plans")
        |> post(~p"/locale/fr")

      assert redirected_to(conn) == "/pricing?section=plans"

      conn = conn |> recycle() |> get(~p"/pricing")
      assert get_session(conn, :locale) == "fr"

      bare =
        build_conn()
        |> put_req_header("referer", "http://localhost/pricing?locale=de")
        |> post(~p"/locale/fr")

      assert redirected_to(bare) == "/pricing"
    end

    test "an unsupported locale leaves no choice mark", %{conn: conn} do
      conn = post(conn, ~p"/locale/xx")
      refute get_session(conn, :locale_choice)
    end

    test "stores a signed-in user's choice on the account", %{conn: conn} do
      user = Kanban.AccountsFixtures.user_fixture()
      assert user.locale == nil

      conn = conn |> log_in_user(user) |> post(~p"/locale/fr")

      assert get_session(conn, :locale) == "fr"
      assert Kanban.Repo.get!(Kanban.Accounts.User, user.id).locale == "fr"
    end

    test "set_locale from an app page saves users.locale and redirects back", %{conn: conn} do
      user = Kanban.AccountsFixtures.user_fixture()
      conn = log_in_user(conn, user)

      # The signed-in app page renders the side nav's menu, posting to this route.
      html = conn |> get(~p"/boards") |> html_response(200)
      assert html =~ ~s(id="app-language-switcher")
      assert html =~ ~s(action="/locale/de")

      conn =
        conn
        |> put_req_header("referer", "http://localhost/boards")
        |> post(~p"/locale/de")

      assert redirected_to(conn) == "/boards"
      assert get_session(conn, :locale) == "de"
      assert Kanban.Repo.get!(Kanban.Accounts.User, user.id).locale == "de"

      # An unsupported code posted from the same page changes nothing.
      conn =
        build_conn()
        |> log_in_user(user)
        |> put_req_header("referer", "http://localhost/boards")
        |> post(~p"/locale/xx")

      assert redirected_to(conn) == "/boards"
      refute get_session(conn, :locale) == "xx"
      assert Kanban.Repo.get!(Kanban.Accounts.User, user.id).locale == "de"
    end

    test "returns to the page with its query string, so a Settings section is kept", %{conn: conn} do
      conn =
        conn
        |> put_req_header("referer", "http://localhost/users/settings?section=password")
        |> post(~p"/locale/fr")

      assert redirected_to(conn) == "/users/settings?section=password"
    end

    test "falls back to the home page for a referer path Phoenix would refuse", %{conn: conn} do
      for referer <- [
            "http://localhost:4000//anything",
            "http://localhost:4000//evil.example/boards?x=1",
            "http://localhost:4000/boards\\evil"
          ] do
        conn =
          conn
          |> recycle()
          |> put_req_header("referer", referer)
          |> post(~p"/locale/pt")

        assert redirected_to(conn) == "/", "#{referer} was not refused"
        assert get_session(conn, :locale) == "pt"
      end
    end

    test "ignores an unsupported locale for a signed-in user", %{conn: conn} do
      user = Kanban.AccountsFixtures.user_fixture()
      {:ok, _} = Kanban.Accounts.update_user_locale(user, "de")

      conn = conn |> log_in_user(user) |> post(~p"/locale/xx")

      assert redirected_to(conn) == "/"
      assert Kanban.Repo.get!(Kanban.Accounts.User, user.id).locale == "de"
    end
  end

  describe "SEO head" do
    defp head_attr(document, selector, attribute) do
      document |> LazyHTML.query("head " <> selector) |> LazyHTML.attribute(attribute)
    end

    # "/" and "/pricing" use the marketing layout, "/about" app_chrome and
    # "/users/log-in" the default root layout.
    for path <- ["/", "/pricing", "/about", "/users/log-in"] do
      test "GET #{path} carries exactly one description and one canonical tag", %{conn: conn} do
        path = unquote(path)
        document = conn |> get(path) |> html_response(200) |> LazyHTML.from_document()
        canonical = KanbanWeb.Endpoint.url() <> path

        assert [_description] = head_attr(document, ~s(meta[name="description"]), "content")
        assert head_attr(document, ~s(link[rel="canonical"]), "href") == [canonical]
        assert head_attr(document, ~s(meta[property="og:url"]), "content") == [canonical]
        assert [_title] = head_attr(document, ~s(meta[property="og:title"]), "content")

        assert head_attr(document, ~s(meta[name="twitter:card"]), "content") == [
                 "summary_large_image"
               ]

        assert length(head_attr(document, ~s(meta[name="theme-color"]), "content")) == 2
        assert head_attr(document, ~s(meta[name="robots"]), "content") == []
      end
    end

    test "GET /pricing?locale=fr&utm_source=x points the canonical at the bare path", %{
      conn: conn
    } do
      html = conn |> get("/pricing?locale=fr&utm_source=x") |> html_response(200)
      document = LazyHTML.from_document(html)
      canonical = KanbanWeb.Endpoint.url() <> "/pricing"

      assert head_attr(document, ~s(link[rel="canonical"]), "href") == [canonical]
      assert head_attr(document, ~s(meta[property="og:url"]), "content") == [canonical]
      assert head_attr(document, ~s(meta[property="og:locale"]), "content") == ["fr_FR"]

      # /pricing has its own description (W2889), in the visitor's locale.
      assert head_attr(document, ~s(meta[name="description"]), "content") == [
               "Comparez les offres Stride pour les particuliers, les petites équipes et " <>
                 "les grandes organisations, et ce que chacune inclut en membres, tableaux et support."
             ]

      refute document |> LazyHTML.query("head") |> LazyHTML.to_html() =~ "utm_source"
    end
  end

  # The privacy page describes Google Ads conversion measurement only while it
  # can run (W2948): Google Ads configured and the :google_ads_conversion flag
  # on. Otherwise the page keeps its Umami-only wording and date.
  describe "GET /privacy and Google Ads" do
    @google_ads_config [tag_id: "AW-123456789", signup_conversion_label: "AbC-12_xyz"]
    @no_advertising "We do not run advertising on Stride."
    @no_ad_cookies "We do not use third-party advertising or analytics cookies."
    @google_ads_dates %{
      "en" => "December 29, 2026",
      "de" => "29. Dezember 2026",
      "es" => "29 de diciembre de 2026",
      "fr" => "29 décembre 2026",
      "ja" => "2026年12月29日",
      "pt" => "29 de dezembro de 2026",
      "zh" => "2026年12月29日"
    }

    setup do
      saved = Application.fetch_env(:kanban, :google_ads)

      on_exit(fn ->
        case saved do
          {:ok, value} -> Application.put_env(:kanban, :google_ads, value)
          :error -> Application.delete_env(:kanban, :google_ads)
        end
      end)

      Application.put_env(:kanban, :google_ads, @google_ads_config)
      :ok
    end

    defp privacy_document(conn, locale \\ "en") do
      conn
      |> Plug.Test.init_test_session(%{"locale" => locale})
      |> get(~p"/privacy")
      |> html_response(200)
      |> LazyHTML.from_document()
    end

    defp squished(node), do: node |> LazyHTML.text() |> String.replace(~r/\s+/u, " ")

    test "with the flag off the privacy page keeps the current Umami-only wording",
         %{conn: conn} do
      :ok = Kanban.FeatureFlags.disable_for_everyone(:google_ads_conversion)
      document = privacy_document(conn)
      text = document |> LazyHTML.query("main") |> squished()

      assert text =~ @no_advertising
      assert text =~ @no_ad_cookies
      assert text =~ "Last updated: December 29, 2026"

      # Google is named only where it delivers the mobile app's notifications.
      blocks =
        document
        |> LazyHTML.query(
          "main section:not(#privacy-mobile-apps) h2, main section:not(#privacy-mobile-apps) p, main section:not(#privacy-mobile-apps) li:not(#privacy-sharing-notifications)"
        )
        |> Enum.map(&squished/1)

      assert length(blocks) > 20
      assert Enum.filter(blocks, &(&1 =~ "Google")) == []
      refute text =~ "_gcl"

      for id <-
            ~w(privacy-ad-measurement privacy-advertising privacy-sharing-google privacy-cookies) do
        assert document |> LazyHTML.query("##{id}") |> Enum.count() == 0, id
      end
    end

    test "with the flag on the privacy page shows the Google Ads section, names Google, and links the change-choice control",
         %{conn: conn} do
      :ok = Kanban.FeatureFlags.enable_for_everyone(:google_ads_conversion)
      document = privacy_document(conn)
      section = LazyHTML.query(document, "section#privacy-ad-measurement")
      text = squished(section)

      assert text =~ "home, pricing, resources, sign-up and sign-up confirmation pages"
      assert text =~ "until you accept"
      assert text =~ "_gcl_au"
      assert text =~ "up to 90 days"
      assert text =~ "without its query string or fragment"
      assert text =~ "Google LLC receives this data"
      assert text =~ "clear them in your browser"

      assert section
             |> LazyHTML.query("#privacy-google-privacy-policy")
             |> LazyHTML.attribute("href") ==
               ["https://policies.google.com/privacy"]

      assert section
             |> LazyHTML.query("#privacy-google-partner-sites")
             |> LazyHTML.attribute("href") ==
               ["https://policies.google.com/technologies/partner-sites"]

      assert section |> LazyHTML.query("#google-ads-consent-control") |> Enum.count() == 1

      sharing = document |> LazyHTML.query("li#privacy-sharing-google") |> squished()
      assert sharing =~ ~r/^\s*Google — if you accept ad measurement/u
      assert sharing =~ "Ad measurement never sends Google your email address"

      for id <- ~w(privacy-advertising privacy-cookies) do
        assert document
               |> LazyHTML.query("##{id} a[href='#privacy-ad-measurement']")
               |> Enum.count() == 1,
               id
      end

      # The tag id and conversion label never appear on the page.
      refute document |> LazyHTML.query("main") |> LazyHTML.to_html() =~ "AW-123456789"
      refute document |> LazyHTML.query("main") |> LazyHTML.to_html() =~ "AbC-12_xyz"
    end

    test "with the flag on the privacy page no longer says no advertising cookies are used",
         %{conn: conn} do
      :ok = Kanban.FeatureFlags.enable_for_everyone(:google_ads_conversion)
      text = conn |> privacy_document() |> LazyHTML.query("main") |> squished()

      refute text =~ @no_advertising
      refute text =~ @no_ad_cookies
      assert text =~ "We advertise Stride through Google Ads, but we show no ads in Stride."
      assert text =~ "Our analytics use no cookies."
      assert text =~ "Google Ads also sets advertising cookies"
      assert text =~ "Last updated: December 29, 2026"
    end

    test "docs/analytics.md still describes Umami as it runs" do
      doc = File.read!("docs/analytics.md")

      for fact <- [
            "## Configuration",
            "## Which pages load the tracker",
            "`UMAMI_SCRIPT_URL`",
            "`UMAMI_WEBSITE_ID`",
            "`UMAMI_HOST_URL`",
            "cookie-free",
            "| `signup` | none |",
            "data-umami-event",
            "[Google Ads Conversion Tracking](google-ads.md)"
          ] do
        assert doc =~ fact, "docs/analytics.md lost #{inspect(fact)}"
      end
    end

    test "no other surface still claims Stride uses no advertising cookies", %{conn: conn} do
      :ok = Kanban.FeatureFlags.enable_for_everyone(:google_ads_conversion)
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
    end

    for {locale, date} <- @google_ads_dates do
      test "with the flag on the Google Ads wording is translated under #{locale}", %{conn: conn} do
        :ok = Kanban.FeatureFlags.enable_for_everyone(:google_ads_conversion)
        document = privacy_document(conn, unquote(locale))
        text = document |> LazyHTML.query("main") |> squished()

        assert text =~ unquote(date)
        assert document |> LazyHTML.query("#privacy-ad-measurement ul a") |> Enum.count() == 2
        assert text =~ "_gcl_au"

        if unquote(locale) != "en" do
          for english <- [
                "Nothing is loaded from Google",
                "Google LLC receives this data",
                "We advertise Stride through Google Ads",
                "Our analytics use no cookies",
                "See Google Ads measurement above",
                "if you accept ad measurement",
                "December 9, 2026"
              ] do
            refute text =~ english, "#{unquote(locale)} shows #{inspect(english)}"
          end
        end
      end
    end
  end
end
