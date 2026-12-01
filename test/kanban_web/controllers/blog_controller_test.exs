defmodule KanbanWeb.BlogControllerTest do
  @moduledoc """
  The flag-gated blog experiment at /blog and /blog/:slug (W2951).

  Feature flags are stored through the sandboxed repo with the cache off in
  test, so toggling `:blog` here never leaks into another test.
  """
  use KanbanWeb.ConnCase, async: true

  import Kanban.AccountsFixtures

  alias Kanban.FeatureFlags
  alias KanbanWeb.Blog

  # A pinned sample in index order (newest, how-much, then the AI Kanban
  # series' newest and oldest parts) for the per-path checks; the tests that
  # must cover every post loop over Blog.posts() instead.
  @sample_slugs ~w(why-the-stride-workflow-works tw-retreat-response how-much ai-kanban-part16 ai-kanban-part1)
  @paths ["/blog", "/blog/authors/cheezy" | Enum.map(@sample_slugs, &("/blog/" <> &1))]
  @noindex ["noindex, nofollow"]

  defp document(html), do: LazyHTML.from_document(html)

  defp query(html, selector), do: html |> document() |> LazyHTML.query(selector)

  defp attributes(html, selector, name),
    do: html |> query(selector) |> LazyHTML.attribute(name)

  defp text(html, selector), do: html |> query(selector) |> LazyHTML.text()

  defp count(html, selector), do: html |> query(selector) |> Enum.count()

  defp none?(html, selector), do: html |> query(selector) |> Enum.empty?()

  defp escaped(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  defp assert_not_found(conn, path) do
    conn = get(conn, path)
    html = html_response(conn, 404)

    # Like every other public 404: no x-robots-tag that would tell the hidden
    # experiment apart from a URL that does not exist.
    assert get_resp_header(conn, "x-robots-tag") == []

    # The normal 404 page, not the marketing layout or a blog page.
    assert html =~ "Page not found" or html =~ "404"
    assert none?(html, ".stride-marketing")
    assert none?(html, "[data-blog-index], [data-blog-post], [data-blog-author-page]")
    html
  end

  describe "with :blog off" do
    test "the index and the sample posts answer 404 to a signed-out visitor", %{conn: conn} do
      for path <- @paths, do: assert_not_found(conn, path)
    end

    test "the index and the sample posts answer 404 to a signed-in visitor", %{conn: conn} do
      conn = log_in_user(conn, user_fixture())

      for path <- @paths, do: assert_not_found(conn, path)
    end

    test "POST /blog answers 404 rather than crashing" do
      assert build_conn() |> post("/blog") |> response(404)
    end
  end

  describe "with :blog on for one user" do
    test "that user sees the index and the sample posts and other visitors get 404", %{conn: conn} do
      previewer = user_fixture()
      other = user_fixture()
      :ok = FeatureFlags.enable_for_user(:blog, previewer)

      previewer_conn = log_in_user(build_conn(), previewer)

      for path <- @paths do
        assert previewer_conn |> get(path) |> html_response(200)
      end

      other_conn = log_in_user(build_conn(), other)

      for path <- @paths do
        assert_not_found(other_conn, path)
        assert_not_found(conn, path)
      end
    end
  end

  describe "with :blog on for everyone" do
    setup do
      :ok = FeatureFlags.enable_for_everyone(:blog)
      :ok
    end

    test "the index pages list every post once, newest first, with title, date, author, avatar, tags and description",
         %{conn: conn} do
      posts = Blog.posts()
      total = div(length(posts) + 4, 5)
      pages = for n <- 1..total, do: conn |> get("/blog?page=#{n}") |> html_response(200)
      slugs = Enum.map(posts, & &1.slug)

      for page <- pages do
        assert count(page, ".stride-marketing main[data-blog-index]") == 1
        assert count(page, "[data-blog-link]") in 1..5
      end

      assert Enum.flat_map(pages, &attributes(&1, "[data-blog-link]", "data-blog-link")) == slugs

      assert Enum.flat_map(pages, &attributes(&1, "[data-blog-link]", "href")) ==
               Enum.map(slugs, &("/blog/" <> &1))

      sample = Enum.filter(slugs, &(&1 in @sample_slugs))
      assert sample == @sample_slugs

      for post <- posts do
        html = Enum.find(pages, &(&1 =~ ~s(data-blog-link="#{post.slug}")))
        card = html |> document() |> LazyHTML.query(~s([data-blog-card="#{post.slug}"]))
        card_html = LazyHTML.to_html(card)
        author = KanbanWeb.BlogHTML.post_author(post)

        assert card_html =~ escaped(post.title)
        assert card_html =~ escaped(author.name)
        assert card_html =~ ~s(src="#{author.avatar}")

        assert card_html =~
                 escaped(post.description)

        assert card |> LazyHTML.query("time[datetime]") |> LazyHTML.attribute("datetime") ==
                 [DateTime.to_iso8601(post.date)]

        for tag <- post.tags, do: assert(card_html =~ tag)
      end
    end

    test "every post page answers 200 with its title, byline with avatar and bio, date, tags, body and a back link",
         %{conn: conn} do
      for post <- Blog.posts() do
        {:ok, author} = Blog.author(post.author)
        html = conn |> get(~p"/blog/#{post.slug}") |> html_response(200)

        assert count(html, ".stride-marketing main[data-blog-post]") == 1
        assert text(html, "article h1") =~ post.title
        assert html |> text("[data-blog-author]") |> String.trim() == author.name
        assert text(html, "article footer") =~ author.bio
        assert attributes(html, "article footer img", "src") == [author.avatar]
        assert attributes(html, "article footer img", "alt") == [author.name]

        assert attributes(html, "article header time", "datetime") ==
                 [DateTime.to_iso8601(post.date)]

        for tag <- post.tags, do: assert(text(html, "article header") =~ tag)

        assert attributes(html, "article", "lang") == ["en"]
        refute none?(html, "[data-blog-body].stride-docs-prose p")
        assert attributes(html, "[data-blog-back]", "href") == ["/blog"]
      end
    end

    test "/blog/how-much shows both images, lazy-loaded, from /images/blog/", %{conn: conn} do
      html = conn |> get(~p"/blog/how-much") |> html_response(200)
      images = query(html, ~s([data-blog-body] img))

      srcs = LazyHTML.attribute(images, "src")
      assert length(srcs) == 2
      assert Enum.all?(srcs, &String.starts_with?(&1, "/images/blog/"))
      assert images |> LazyHTML.attribute("alt") |> Enum.all?(&(String.trim(&1) != ""))
      assert LazyHTML.attribute(images, "loading") == ["lazy", "lazy"]

      for src <- srcs do
        assert build_conn() |> get(src) |> response(200)
      end
    end

    # The post's second video, iPhoneClaudeRemoteControl.mp4, is 18 MB, over
    # the 10 MB a committed video may be, so it is held back until a human
    # decides how to ship it; the post plays the terminal video only.
    test "/blog/claude-remote-control renders its video from /videos/blog/ and the src answers 200",
         %{conn: conn} do
      html = conn |> get(~p"/blog/claude-remote-control") |> html_response(200)
      srcs = attributes(html, "[data-blog-body] video", "src")

      assert srcs == ["/videos/blog/iTermClaudeRemoteControl.mp4"]

      for src <- srcs do
        assert build_conn() |> get(src) |> response(200)
      end
    end

    test "ai-kanban-part1 links to /blog/ai-kanban-part2 and the target answers 200",
         %{conn: conn} do
      # The series links forward only: part N ends with a link to part N + 1.
      for n <- 1..15 do
        html = conn |> get("/blog/ai-kanban-part#{n}") |> html_response(200)
        next = "/blog/ai-kanban-part#{n + 1}"

        assert next in attributes(html, "[data-blog-body] a", "href")
        assert build_conn() |> get(next) |> response(200)
      end
    end

    test "the series' YouTube videos show the click-to-load placeholder", %{conn: conn} do
      html = conn |> get(~p"/blog/ai-kanban-part4") |> html_response(200)

      assert count(html, "[data-blog-body] [data-blog-youtube] button[data-blog-youtube-play]") ==
               3

      assert none?(html, "iframe")
    end

    test "an unknown slug answers 404", %{conn: conn} do
      assert_not_found(conn, "/blog/unknown")
      assert_not_found(conn, "/blog/..%2Fposts")
    end

    test "the index and the sample posts send noindex and none is in the sitemap", %{conn: conn} do
      for path <- @paths do
        conn = get(conn, path)
        html = html_response(conn, 200)

        assert attributes(html, ~s(head meta[name="robots"]), "content") == @noindex
        assert get_resp_header(conn, "x-robots-tag") == @noindex
      end

      sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)
      refute sitemap =~ "/blog"
    end

    test "the index has a translated title and description", %{conn: conn} do
      html = conn |> get(~p"/blog") |> html_response(200)

      assert html =~ ~r/<title[^>]*>\s*Stride blog/
      assert html =~ ~s(<meta name="description" content="Posts from the Stride team)

      fr =
        build_conn()
        |> Plug.Test.init_test_session(%{"locale" => "fr"})
        |> get(~p"/blog")
        |> html_response(200)

      refute fr =~ "The posts are written in English."
      refute fr =~ ~r/<title[^>]*>\s*Stride blog/
    end

    test "a post's title, description and BlogPosting structured data come from the post",
         %{conn: conn} do
      {:ok, post} = Blog.fetch("how-much")
      html = conn |> get(~p"/blog/how-much") |> html_response(200)

      escaped_title = escaped(post.title)
      assert html =~ ~r/<title[^>]*>\s*#{Regex.escape(escaped_title)}/

      assert attributes(html, ~s(meta[name="description"]), "content") == [post.description]

      [script] =
        html |> query(~s(script[type="application/ld+json"])) |> Enum.to_list()

      assert [_nonce] = LazyHTML.attribute(script, "nonce")
      data = script |> LazyHTML.text() |> Jason.decode!()

      assert data["@type"] == "BlogPosting"
      assert data["headline"] == post.title
      assert data["author"]["name"] == "Jeff \"Cheezy\" Morgan"
      assert data["url"] =~ "/blog/how-much"
    end

    for locale <- ~w(ja zh) do
      test "the #{locale} chrome is translated while the post body stays English", %{conn: conn} do
        html =
          conn
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
          |> get(~p"/blog/how-much")
          |> html_response(200)

        refute text(html, "[data-blog-back]") =~ "All posts"
        refute text(html, "article footer") =~ "Written by"
        assert attributes(html, "article", "lang") == ["en"]
        assert text(html, "[data-blog-body]") =~ "developer"
      end
    end

    test "the post page response carries frame-src https://www.youtube-nocookie.com and /blog and /docs responses do not",
         %{conn: conn} do
      for slug <- @sample_slugs do
        [policy] = conn |> get("/blog/" <> slug) |> get_resp_header("content-security-policy")
        assert policy =~ "frame-src 'self' https://www.youtube-nocookie.com; "
      end

      for path <- ["/blog", "/docs", "/", "/blog/no-such-post"] do
        [policy] = conn |> get(path) |> get_resp_header("content-security-policy")
        refute policy =~ "frame-src"
        refute policy =~ "youtube"
      end

      index = get(conn, "/blog")
      [policy] = get_resp_header(index, "content-security-policy")
      assert policy == KanbanWeb.Plugs.CspNonce.policy(index.assigns.csp_nonce)
    end

    test "no post page renders a label marker", %{conn: conn} do
      for post <- Blog.posts() do
        refute conn |> get("/blog/" <> post.slug) |> html_response(200) =~ "stride-t:"
      end
    end

    test "turning the flag off answers 404 on the next request", %{conn: conn} do
      assert conn |> get(~p"/blog/how-much") |> html_response(200)

      :ok = FeatureFlags.disable_for_everyone(:blog)

      assert_not_found(build_conn(), "/blog/how-much")
    end
  end

  describe "index pagination" do
    setup do
      :ok = FeatureFlags.enable_for_everyone(:blog)
      %{total: div(length(Blog.posts()) + 4, 5)}
    end

    defp slugs(html), do: attributes(html, "[data-blog-link]", "data-blog-link")

    test "/blog and /blog?page=1 list the same five newest posts", %{conn: conn} do
      newest = Blog.posts() |> Enum.take(5) |> Enum.map(& &1.slug)
      plain = conn |> get(~p"/blog") |> html_response(200)
      first = conn |> get(~p"/blog?page=1") |> html_response(200)

      assert slugs(plain) == newest
      assert slugs(first) == newest

      second = conn |> get(~p"/blog?page=2") |> html_response(200)
      assert slugs(second) == Blog.posts() |> Enum.slice(5, 5) |> Enum.map(& &1.slug)
    end

    test "page 1 has an Older link and no Newer link", %{conn: conn, total: total} do
      html = conn |> get(~p"/blog") |> html_response(200)

      assert none?(html, "[data-blog-newer]")
      assert attributes(html, "[data-blog-older]", "href") == ["/blog?page=2"]
      assert attributes(html, "[data-blog-older]", "rel") == ["next"]
      assert text(html, "[data-blog-page-indicator]") =~ "Page 1 of #{total}"
      assert html =~ ~r/<title[^>]*>\s*Stride blog\s/
      refute text(html, "title") =~ "Page"
    end

    test "a middle page links both ways and names its page in the title", %{
      conn: conn,
      total: total
    } do
      html = conn |> get(~p"/blog?page=2") |> html_response(200)

      assert attributes(html, "[data-blog-newer]", "href") == ["/blog"]
      assert attributes(html, "[data-blog-newer]", "rel") == ["prev"]
      assert attributes(html, "[data-blog-older]", "href") == ["/blog?page=3"]
      assert text(html, "[data-blog-page-indicator]") =~ "Page 2 of #{total}"
      assert html =~ ~r/<title[^>]*>\s*Stride blog · Page 2/

      third = conn |> get(~p"/blog?page=3") |> html_response(200)
      assert attributes(third, "[data-blog-newer]", "href") == ["/blog?page=2"]
    end

    test "the last page lists the remainder and has no Older link", %{conn: conn, total: total} do
      html = conn |> get("/blog?page=#{total}") |> html_response(200)
      remainder = Blog.posts() |> Enum.drop((total - 1) * 5) |> Enum.map(& &1.slug)

      assert slugs(html) == remainder
      assert none?(html, "[data-blog-older]")
      assert attributes(html, "[data-blog-newer]", "href") == ["/blog?page=#{total - 1}"]
      assert text(html, "[data-blog-page-indicator]") =~ "Page #{total} of #{total}"
    end

    test "invalid and out-of-range pages answer 404", %{conn: conn, total: total} do
      for page <- [
            "0",
            "-1",
            "abc",
            "2x",
            "",
            "%202",
            "1.5",
            "#{total + 1}",
            "99999999999999999999"
          ] do
        assert_not_found(conn, "/blog?page=" <> page)
      end

      assert_not_found(conn, "/blog?page[]=2")
      assert_not_found(conn, "/blog?page[a]=2")
    end

    test "POST /blog?page=2 is not routed", %{conn: conn} do
      assert conn |> post("/blog?page=2") |> html_response(404)
    end

    test "the flag turned off between pages answers 404 on the next page", %{conn: conn} do
      assert conn |> get(~p"/blog?page=1") |> html_response(200)

      :ok = FeatureFlags.disable_for_everyone(:blog)

      assert_not_found(build_conn(), "/blog?page=2")
    end

    test "every page sends noindex", %{conn: conn, total: total} do
      for n <- 1..total do
        conn = get(conn, "/blog?page=#{n}")
        assert get_resp_header(conn, "x-robots-tag") == @noindex
      end
    end

    # The page and total keep their places in each language's word order.
    for {locale, indicator} <- [{"ja", "9 ページ中 2 ページ目"}, {"zh", "第 2 页，共 9 页"}] do
      test "the #{locale} indicator puts the page and total in #{locale} word order",
           %{conn: conn, total: total} do
        html =
          conn
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
          |> get(~p"/blog?page=2")
          |> html_response(200)

        expected = String.replace(unquote(indicator), "9", Integer.to_string(total))
        assert html |> text("[data-blog-page-indicator]") |> String.trim() == expected
      end
    end

    for locale <- ~w(de es fr ja pt zh) do
      test "the #{locale} page controls and title are translated", %{conn: conn} do
        html =
          conn
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
          |> get(~p"/blog?page=2")
          |> html_response(200)

        refute text(html, "[data-blog-page-indicator]") =~ "Page 2 of"
        refute text(html, "[data-blog-newer]") =~ "Newer posts"
        refute text(html, "[data-blog-older]") =~ "Older posts"
        refute attributes(html, "[data-blog-pagination]", "aria-label") == ["Blog pages"]
        refute html =~ "Stride blog · Page 2"
        assert text(html, "[data-blog-page-indicator]") =~ "2"
      end
    end
  end

  describe "tag filter" do
    setup do
      :ok = FeatureFlags.enable_for_everyone(:blog)
      :ok
    end

    defp tag_slugs(html), do: attributes(html, "[data-blog-link]", "data-blog-link")

    test "?tag=AI lists only AI posts and ?tag=ai lists the same", %{conn: conn} do
      ai = Blog.posts_by_tag("AI") |> Enum.map(& &1.slug)
      upper = conn |> get(~p"/blog?tag=AI") |> html_response(200)
      lower = conn |> get(~p"/blog?tag=ai") |> html_response(200)

      assert tag_slugs(upper) == Enum.take(ai, 5)
      assert tag_slugs(lower) == tag_slugs(upper)
      refute "upgrade-elixir-and-fly" in tag_slugs(upper)

      # The heading uses the compiled spelling, not the request's.
      assert text(lower, "[data-blog-active-tag] h2") =~ "Showing posts tagged AI"
      assert attributes(lower, "[data-blog-show-all]", "href") == ["/blog"]
      assert attributes(lower, ~s([data-blog-tag-filter="AI"]), "aria-current") == ["page"]
      assert count(lower, "[data-blog-tags] [aria-current]") == 1
      assert lower =~ ~r/<title[^>]*>\s*Stride blog · Posts tagged AI\s/

      assert attributes(lower, ~s(meta[name="description"]), "content") ==
               ["Posts from the Stride team tagged AI."]
    end

    test "every tag's pages list exactly its posts, five per page", %{conn: conn} do
      for %{name: name, count: count} <- Blog.tags() do
        wanted = name |> Blog.posts_by_tag() |> Enum.map(& &1.slug)
        total = div(count + 4, 5)

        listed =
          Enum.flat_map(1..total, fn n ->
            html = conn |> get(~p"/blog?#{[tag: name, page: n]}") |> html_response(200)
            assert count(html, "[data-blog-link]") in 1..5
            tag_slugs(html)
          end)

        assert listed == wanted
        assert_not_found(conn, ~p"/blog?#{[tag: name, page: total + 1]}")
      end
    end

    test "page 2 of a tag keeps the tag in its Newer and Older links", %{conn: conn} do
      html = conn |> get(~p"/blog?tag=AI&page=2") |> html_response(200)

      assert attributes(html, "[data-blog-newer]", "href") == ["/blog?tag=AI"]
      assert attributes(html, "[data-blog-older]", "href") == ["/blog?tag=AI&page=3"]
      assert html =~ ~r/<title[^>]*>\s*Stride blog · Posts tagged AI · Page 2/

      first = conn |> get(~p"/blog?tag=AI") |> html_response(200)
      assert none?(first, "[data-blog-newer]")
      assert attributes(first, "[data-blog-older]", "href") == ["/blog?tag=AI&page=2"]
    end

    test "a multi-word tag round-trips through the URL", %{conn: conn} do
      html = conn |> get(~p"/blog") |> html_response(200)
      [href] = attributes(html, ~s([data-blog-tag-filter="Continuous Delivery"]), "href")
      assert href == ~p"/blog?#{[tag: "Continuous Delivery"]}"
      refute href =~ " "

      filtered = conn |> get(href) |> html_response(200)
      wanted = "Continuous Delivery" |> Blog.posts_by_tag() |> Enum.take(5) |> Enum.map(& &1.slug)
      assert tag_slugs(filtered) == wanted
      [older] = attributes(filtered, "[data-blog-older]", "href")

      assert conn |> get(older) |> html_response(200) |> tag_slugs() ==
               "Continuous Delivery"
               |> Blog.posts_by_tag()
               |> Enum.slice(5, 5)
               |> Enum.map(& &1.slug)
    end

    test "a tag with one post has one page and no paging links", %{conn: conn} do
      html = conn |> get(~p"/blog?tag=Fly.io") |> html_response(200)

      assert tag_slugs(html) == ["upgrade-elixir-and-fly"]
      assert none?(html, "[data-blog-newer]")
      assert none?(html, "[data-blog-older]")
      assert text(html, "[data-blog-page-indicator]") =~ "Page 1 of 1"
    end

    test "/blog lists every tag with its post count as a filter link and marks none", %{
      conn: conn
    } do
      html = conn |> get(~p"/blog") |> html_response(200)

      assert attributes(html, "[data-blog-tag-filter]", "data-blog-tag-filter") ==
               Enum.map(Blog.tags(), & &1.name)

      for %{name: name, count: count} <- Blog.tags() do
        link = ~s([data-blog-tag-filter="#{name}"])
        assert attributes(html, link, "href") == [~p"/blog?#{[tag: name]}"]
        assert text(html, link <> " .stride-blog-tag-count") == Integer.to_string(count)
      end

      assert none?(html, "[data-blog-tags] [aria-current]")
      assert none?(html, "[data-blog-active-tag]")
    end

    test "an empty ?tag= is no filter", %{conn: conn} do
      html = conn |> get("/blog?tag=") |> html_response(200)
      assert tag_slugs(html) == Blog.posts() |> Enum.take(5) |> Enum.map(& &1.slug)
      assert none?(html, "[data-blog-active-tag]")
    end

    test "an unknown tag answers 404", %{conn: conn} do
      for path <- [
            "/blog?tag=Ruby",
            "/blog?tag=%3Cscript%3Ealert(1)%3C%2Fscript%3E",
            "/blog?tag=AI%20",
            "/blog?tag[]=AI",
            "/blog?tag[a]=AI",
            "/blog?tag=AI&page=0",
            "/blog?tag=AI&page=x"
          ] do
        html = assert_not_found(conn, path)
        refute html =~ "<script>alert"
      end
    end

    test "the flag gate runs before the filter", %{conn: conn} do
      :ok = FeatureFlags.disable_for_everyone(:blog)

      assert_not_found(build_conn(), "/blog?tag=AI")
      assert_not_found(conn, "/blog?tag=Ruby")
    end

    test "every tag page sends noindex", %{conn: conn} do
      conn = get(conn, ~p"/blog?tag=AI&page=2")
      assert get_resp_header(conn, "x-robots-tag") == @noindex
    end

    test "tag labels on the index cards link to their filter", %{conn: conn} do
      html = conn |> get(~p"/blog") |> html_response(200)

      for post <- Blog.posts() |> Enum.take(5) do
        card = ~s([data-blog-card="#{post.slug}"] [data-blog-tag-link])
        assert attributes(html, card, "href") == Enum.map(post.tags, &~p"/blog?#{[tag: &1]}")
      end

      # No link inside a link: the tag links are siblings of the title link.
      assert none?(html, "a a")
    end

    test "a post page's tag labels link to /blog?tag=", %{conn: conn} do
      for post <- Blog.posts() do
        html = conn |> get(~p"/blog/#{post.slug}") |> html_response(200)
        links = "article header [data-blog-tag-link]"

        assert attributes(html, links, "href") == Enum.map(post.tags, &~p"/blog?#{[tag: &1]}")
        assert attributes(html, links, "data-blog-tag-link") == post.tags
      end

      html = conn |> get(~p"/blog/how-much") |> html_response(200)
      [href | _] = attributes(html, "article header [data-blog-tag-link]", "href")
      assert conn |> get(href) |> html_response(200) =~ "data-blog-active-tag"
    end

    for {locale, heading} <- [{"ja", "AI"}, {"zh", "AI"}] do
      test "the #{locale} filtered heading is translated", %{conn: conn} do
        html =
          conn
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
          |> get(~p"/blog?tag=AI")
          |> html_response(200)

        heading = text(html, "[data-blog-active-tag] h2")
        assert heading =~ unquote(heading)
        refute heading =~ "Showing posts tagged"
        refute text(html, "[data-blog-show-all]") =~ "Show all posts"
      end
    end

    for locale <- ~w(de es fr pt) do
      test "the #{locale} filter text is translated", %{conn: conn} do
        html =
          conn
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
          |> get(~p"/blog?tag=AI&page=2")
          |> html_response(200)

        refute text(html, "[data-blog-active-tag] h2") =~ "Showing posts tagged"
        refute text(html, "[data-blog-show-all]") =~ "Show all posts"
        refute attributes(html, "[data-blog-tags]", "aria-label") == ["Filter posts by tag"]
        refute html =~ "Posts tagged AI · Page 2"
        refute text(html, "[data-blog-tags]") =~ "posts)"
      end
    end
  end

  describe "search" do
    setup do
      :ok = FeatureFlags.enable_for_everyone(:blog)
      :ok
    end

    defp result_slugs(html), do: attributes(html, "[data-blog-link]", "data-blog-link")

    test "the index has a labelled GET search form with an empty box", %{conn: conn} do
      html = conn |> get(~p"/blog") |> html_response(200)

      assert attributes(html, "form[data-blog-search]", "method") == ["get"]
      assert attributes(html, "form[data-blog-search]", "action") == ["/blog"]
      assert attributes(html, "form[data-blog-search]", "role") == ["search"]
      assert attributes(html, ~s(form[data-blog-search] input[type="search"]), "name") == ["q"]
      assert text(html, "form[data-blog-search] label") =~ "Search posts"
      assert none?(html, ~s(form[data-blog-search] input[name="_csrf_token"]))
      assert none?(html, "form[data-blog-search] [data-blog-search-tag]")
      assert attributes(html, ~s(input[name="q"]), "value") in [[], [nil], [""]]
      assert none?(html, "[data-blog-search-results]")
    end

    test "?q= finds a known post and the input keeps the query", %{conn: conn} do
      html = conn |> get(~p"/blog?q=Spend") |> html_response(200)

      assert [first | _] = result_slugs(html)
      assert first == "how-much"
      assert result_slugs(html) == "spend" |> Blog.search() |> Enum.take(5) |> Enum.map(& &1.slug)
      assert attributes(html, ~s(input[name="q"]), "value") == ["Spend"]
      assert text(html, "[data-blog-search-results] h2") =~ ~r/\d+ posts match “Spend”/
      assert attributes(html, "[data-blog-clear-search]", "href") == ["/blog"]
      assert html =~ ~r/<title[^>]*>\s*Search: Spend · Stride blog\s/
      assert none?(html, "[data-blog-no-results]")
    end

    test "?q= with no match answers 200 with the empty message", %{conn: conn} do
      html = conn |> get(~p"/blog?q=xyzzyq") |> html_response(200)

      assert text(html, "[data-blog-no-results]") =~ "No posts match “xyzzyq”."
      assert attributes(html, "[data-blog-no-results-show-all]", "href") == ["/blog"]
      assert text(html, "[data-blog-search-results] h2") =~ "0 posts match “xyzzyq”"
      assert result_slugs(html) == []
      assert none?(html, "[data-blog-pagination]")
      assert html =~ ~r/<title[^>]*>\s*Search: xyzzyq · Stride blog\s/

      # There is only one page of no results.
      assert_not_found(conn, ~p"/blog?q=xyzzyq&page=2")
    end

    test "a blank, spaces-only or malformed query is the normal index", %{conn: conn} do
      normal = conn |> get(~p"/blog") |> html_response(200)

      for path <- ["/blog?q=", "/blog?q=%20%20%20", "/blog?q[]=AI", "/blog?q[a]=b"] do
        html = conn |> get(path) |> html_response(200)

        assert result_slugs(html) == result_slugs(normal), path
        assert none?(html, "[data-blog-search-results]"), path
        assert html =~ ~r/<title[^>]*>\s*Stride blog\s/, path
      end
    end

    test "?q= with ?tag= searches within the tag and paging keeps both", %{conn: conn} do
      expected = "the" |> Blog.search("AI") |> Enum.map(& &1.slug)
      assert length(expected) > 5
      ai = "AI" |> Blog.posts_by_tag() |> MapSet.new(& &1.slug)
      assert Enum.all?(expected, &MapSet.member?(ai, &1))

      html = conn |> get(~p"/blog?tag=AI&q=the") |> html_response(200)

      assert result_slugs(html) == Enum.take(expected, 5)
      assert text(html, "[data-blog-active-tag] h2") =~ "Showing posts tagged AI"
      assert attributes(html, "[data-blog-search-tag]", "value") == ["AI"]
      assert attributes(html, "[data-blog-search-tag]", "name") == ["tag"]
      assert attributes(html, "[data-blog-clear-search]", "href") == ["/blog?tag=AI"]
      assert [older] = attributes(html, "[data-blog-older]", "href")
      assert older == "/blog?tag=AI&q=the&page=2"
      assert html =~ ~r/<title[^>]*>\s*Search: the · Stride blog · Posts tagged AI\s/

      page2 = conn |> get(older) |> html_response(200)
      assert result_slugs(page2) == expected |> Enum.drop(5) |> Enum.take(5)
      assert attributes(page2, "[data-blog-newer]", "href") == ["/blog?tag=AI&q=the"]
      assert page2 =~ ~r/<title[^>]*>\s*Search: the · Stride blog · Posts tagged AI · Page 2\s/

      # Without a tag, paging keeps the query alone.
      untagged = conn |> get(~p"/blog?q=the") |> html_response(200)
      assert attributes(untagged, "[data-blog-older]", "href") == ["/blog?q=the&page=2"]
    end

    test "a query containing <script> is shown escaped", %{conn: conn} do
      query = ~s{<script>alert("x")</script>}
      html = conn |> get(~p"/blog?#{[q: query]}") |> html_response(200)

      refute html =~ "<script>alert"
      assert html =~ escaped(query)
      assert attributes(html, ~s(input[name="q"]), "value") == [query]
      assert text(html, "[data-blog-no-results]") =~ query
    end

    test "an over-long query is truncated, not rejected", %{conn: conn} do
      long = String.duplicate("spend ", 30)
      html = conn |> get(~p"/blog?#{[q: long]}") |> html_response(200)

      assert [value] = attributes(html, ~s(input[name="q"]), "value")
      assert value == "spend" |> List.duplicate(10) |> Enum.join(" ")
      assert [_ | _] = result_slugs(html)
    end

    test "the flag gate still runs before search", %{conn: conn} do
      :ok = FeatureFlags.disable_for_everyone(:blog)
      assert_not_found(conn, ~p"/blog?q=spend")
    end

    for locale <- ~w(ja zh) do
      test "a #{locale} query against English posts answers 200 translated", %{conn: conn} do
        html =
          conn
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
          |> get(~p"/blog?#{[q: "検索"]}")
          |> html_response(200)

        assert text(html, "[data-blog-no-results]") =~ "検索"
        refute text(html, "[data-blog-no-results]") =~ "No posts match"
        refute text(html, "form[data-blog-search] label") =~ "Search posts"
        refute html =~ "Search: 検索"
      end
    end

    for locale <- ~w(de es fr pt) do
      test "the #{locale} search text is translated", %{conn: conn} do
        html =
          conn
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
          |> get(~p"/blog?q=spend")
          |> html_response(200)

        refute text(html, "form[data-blog-search] label") =~ "Search posts"
        refute text(html, "[data-blog-search-results] h2") =~ "posts match"
        refute html =~ "Search: spend"
      end
    end
  end

  describe "the RSS feed (W2959)" do
    test "answers a bare 404, not a feed, while the flag is off", %{conn: conn} do
      conn = get(conn, "/blog/feed.xml")

      assert response(conn, 404) == "Not Found"
      assert response_content_type(conn, :text) =~ "text/plain"
      assert get_resp_header(conn, "x-robots-tag") == []
    end

    test "answers 200 as application/rss+xml with every post, newest first, when the flag is on",
         %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(:blog)
      conn = get(conn, "/blog/feed.xml")

      assert response(conn, 200)
      assert response_content_type(conn, :xml) =~ "application/rss+xml"
      assert get_resp_header(conn, "x-robots-tag") == @noindex

      links =
        Regex.scan(~r{<link>[^<]*/blog/([^<]+)</link>}, conn.resp_body, capture: :all_but_first)

      assert List.flatten(links) == Enum.map(Blog.posts(), & &1.slug)
    end

    test "is served to a feed reader whose Accept names only RSS", %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(:blog)

      conn =
        conn
        |> put_req_header("accept", "application/rss+xml")
        |> get("/blog/feed.xml")

      assert response(conn, 200) =~ "<rss"
    end

    test "answers 200 to HEAD", %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(:blog)

      assert conn |> head("/blog/feed.xml") |> response(200)
    end

    test "follows the flag for a signed-in previewer like the pages", %{conn: conn} do
      previewer = user_fixture()
      :ok = FeatureFlags.enable_for_user(:blog, previewer)

      assert build_conn() |> log_in_user(previewer) |> get("/blog/feed.xml") |> response(200)
      assert conn |> get("/blog/feed.xml") |> response(404) == "Not Found"
    end

    test "answers 404 again once the flag is turned off", %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(:blog)
      assert conn |> get("/blog/feed.xml") |> response(200)

      :ok = FeatureFlags.disable_for_everyone(:blog)
      assert build_conn() |> get("/blog/feed.xml") |> response(404) == "Not Found"
    end

    test "is not swallowed by /blog/:slug" do
      assert %{plug_opts: :feed} =
               Phoenix.Router.route_info(KanbanWeb.Router, "GET", "/blog/feed.xml", "")
    end

    test "the index head has the rel=alternate feed link and the index a translated RSS link",
         %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(:blog)
      html = conn |> get("/blog") |> html_response(200)
      feed_url = KanbanWeb.Endpoint.url() <> "/blog/feed.xml"

      assert attributes(html, ~s(link[rel="alternate"][type="application/rss+xml"]), "href") ==
               [feed_url]

      assert none?(html, ~s(link[rel="alternate"][type="application/atom+xml"]))
      assert attributes(html, "a[data-blog-rss]", "href") == ["/blog/feed.xml"]
      assert text(html, "a[data-blog-rss]") =~ "Subscribe with RSS"
    end

    test "a post page advertises the feed too", %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(:blog)
      html = conn |> get("/blog/how-much") |> html_response(200)

      assert count(html, ~s(link[rel="alternate"][type="application/rss+xml"])) == 1
    end

    test "every post page still answers 200 with the feed route in place", %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(:blog)

      for post <- Blog.posts() do
        assert conn |> get("/blog/" <> post.slug) |> html_response(200)
      end
    end
  end

  describe "the author page (W2960)" do
    setup do
      {:ok, author} = Blog.author("cheezy")
      posts = Blog.posts_by_author("cheezy")
      %{author: author, posts: posts, total: div(length(posts) + 4, 5)}
    end

    defp author_slugs(html), do: attributes(html, "[data-blog-link]", "data-blog-link")

    defp author_page(conn, path) do
      :ok = FeatureFlags.enable_for_user(:blog, user = user_fixture())
      conn |> log_in_user(user) |> get(path)
    end

    test "/blog/authors/cheezy shows photo, bio, about text, links and posts with the flag on",
         %{conn: conn, author: author, posts: posts} do
      conn = author_page(conn, "/blog/authors/cheezy")
      html = html_response(conn, 200)

      assert count(html, ".stride-marketing main[data-blog-author-page=cheezy]") == 1
      assert attributes(html, "[data-blog-author-photo]", "src") == [author.avatar]
      assert [alt] = attributes(html, "[data-blog-author-photo]", "alt")
      assert alt =~ author.name
      assert html |> text("h1[data-blog-author-name]") |> String.trim() == author.name
      assert html |> text("[data-blog-author-bio]") |> String.trim() == author.bio

      assert text(html, "[data-blog-author-about]") =~ "Cheezy is a nickname"
      assert attributes(html, "[data-blog-author-about]", "lang") == ["en"]

      assert attributes(html, "[data-blog-author-profile]", "href") ==
               Enum.map(author.links, & &1.url)

      assert attributes(html, "[data-blog-author-profile]", "rel") == [
               "me noopener",
               "me noopener"
             ]

      assert attributes(html, "[data-blog-author-profile]", "target") == ["_blank", "_blank"]

      for label <- attributes(html, "[data-blog-author-profile]", "aria-label") do
        assert label =~ author.name
        assert label =~ "opens in a new tab"
      end

      assert author_slugs(html) == posts |> Enum.take(5) |> Enum.map(& &1.slug)

      assert html =~ ~r/<title[^>]*>\s*#{Regex.escape(escaped(author.name))} · Stride blog/
      assert attributes(html, ~s(head meta[name="description"]), "content") == [author.bio]
      assert attributes(html, ~s(head meta[name="robots"]), "content") == @noindex
      assert get_resp_header(conn, "x-robots-tag") == @noindex

      [json] = html |> query(~s(script[type="application/ld+json"])) |> Enum.map(&LazyHTML.text/1)
      assert %{"@type" => "Person", "name" => name} = Jason.decode!(json)
      assert name == author.name
    end

    test "the author page paginates the author's posts", %{conn: conn, posts: posts, total: total} do
      assert total > 2
      :ok = FeatureFlags.enable_for_everyone(:blog)

      first = conn |> get("/blog/authors/cheezy") |> html_response(200)
      assert none?(first, "[data-blog-newer]")
      assert attributes(first, "[data-blog-older]", "href") == ["/blog/authors/cheezy?page=2"]
      assert text(first, "[data-blog-page-indicator]") =~ "Page 1 of #{total}"

      second = conn |> get("/blog/authors/cheezy?page=2") |> html_response(200)
      assert author_slugs(second) == posts |> Enum.slice(5, 5) |> Enum.map(& &1.slug)
      assert attributes(second, "[data-blog-newer]", "href") == ["/blog/authors/cheezy"]
      assert attributes(second, "[data-blog-older]", "href") == ["/blog/authors/cheezy?page=3"]
      assert text(second, "title") =~ "Page 2"

      last = conn |> get("/blog/authors/cheezy?page=#{total}") |> html_response(200)
      assert none?(last, "[data-blog-older]")
      assert author_slugs(last) == posts |> Enum.slice((total - 1) * 5, 5) |> Enum.map(& &1.slug)

      for page <- ["#{total + 1}", "0", "-1", "abc", "2x"] do
        assert_not_found(conn, "/blog/authors/cheezy?page=#{page}")
      end

      assert_not_found(conn, "/blog/authors/cheezy?page[]=2")
    end

    test "an unknown id and the flag off both answer 404", %{conn: conn} do
      assert_not_found(conn, "/blog/authors/cheezy")
      assert_not_found(log_in_user(build_conn(), user_fixture()), "/blog/authors/cheezy")

      :ok = FeatureFlags.enable_for_everyone(:blog)

      for path <- ["/blog/authors/nobody", "/blog/authors/Cheezy", "/blog/authors/..%2Fcheezy"] do
        assert_not_found(conn, path)
      end
    end

    test "the post byline and index card link to /blog/authors/cheezy", %{conn: conn} do
      :ok = FeatureFlags.enable_for_everyone(:blog)

      index = conn |> get("/blog") |> html_response(200)
      cards = attributes(index, "[data-blog-card] [data-blog-author-link]", "href")
      assert length(cards) == count(index, "[data-blog-card]")
      assert Enum.uniq(cards) == ["/blog/authors/cheezy"]

      feed = conn |> get("/blog/feed.xml") |> response(200)

      for post <- Blog.posts() do
        author = KanbanWeb.BlogHTML.post_author(post)
        html = conn |> get("/blog/" <> post.slug) |> html_response(200)

        assert attributes(html, "article [data-blog-author-link]", "href") ==
                 ["/blog/authors/#{author.id}", "/blog/authors/#{author.id}"]

        for name <- html |> query("article [data-blog-author-link]") |> Enum.map(&LazyHTML.text/1) do
          assert String.trim(name) == author.name
        end

        assert feed =~ "<dc:creator>#{escaped(author.name)}</dc:creator>"
      end
    end

    for locale <- ~w(ja zh) do
      test "the #{locale} chrome is translated while the about text stays English", %{conn: conn} do
        :ok = FeatureFlags.enable_for_everyone(:blog)

        html =
          conn
          |> Plug.Test.init_test_session(%{"locale" => unquote(locale)})
          |> get("/blog/authors/cheezy")
          |> html_response(200)

        refute text(html, "#blog-author-posts") =~ "Posts by"
        refute text(html, "[data-blog-older]") =~ "Older posts"
        assert text(html, "[data-blog-author-about]") =~ "Cheezy is a nickname"
        assert attributes(html, "[data-blog-author-about]", "lang") == ["en"]
      end
    end
  end
end
