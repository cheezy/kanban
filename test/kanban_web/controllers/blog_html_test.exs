defmodule KanbanWeb.BlogHTMLTest do
  @moduledoc """
  The blog page helpers (W2951): each post's author and its schema.org
  `BlogPosting` structured data.
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.Blog
  alias KanbanWeb.BlogHTML
  alias KanbanWeb.SeoComponents

  test "post_author/1 returns the post's author" do
    for post <- Blog.posts() do
      assert {:ok, author} = Blog.author(post.author)
      assert BlogHTML.post_author(post) == author
    end
  end

  test "BlogPosting structured data has headline, ISO 8601 datePublished, author and url" do
    for post <- Blog.posts() do
      author = BlogHTML.post_author(post)
      data = BlogHTML.post_structured_data(post, author)

      assert data["@context"] == "https://schema.org"
      assert data["@type"] == "BlogPosting"
      assert data["headline"] == post.title
      assert data["description"] == post.description
      assert data["datePublished"] == DateTime.to_iso8601(post.date)
      assert data["datePublished"] =~ ~r/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}/
      assert {:ok, published, 0} = DateTime.from_iso8601(data["datePublished"])
      assert DateTime.compare(published, post.date) == :eq
      assert data["author"] == %{"@type" => "Person", "name" => author.name}
      assert data["url"] == SeoComponents.canonical_url("/blog/" <> post.slug)
      assert data["inLanguage"] == "en"
    end
  end

  test "the structured data encodes to JSON-LD" do
    [post | _] = Blog.posts()
    data = BlogHTML.post_structured_data(post, BlogHTML.post_author(post))

    assert data |> SeoComponents.encode_json_ld() |> Jason.decode!() == data
  end

  describe "author pages (W2960)" do
    setup do
      {:ok, author} = Blog.author("cheezy")
      %{author: author}
    end

    test "the Person structured data has name, image, sameAs and url", %{author: author} do
      data = BlogHTML.author_structured_data(author)

      assert data == %{
               "@context" => "https://schema.org",
               "@type" => "Person",
               "name" => author.name,
               "description" => author.bio,
               "image" => SeoComponents.canonical_url(author.avatar),
               "sameAs" => Enum.map(author.links, & &1.url),
               "url" => SeoComponents.canonical_url("/blog/authors/cheezy")
             }

      assert data["image"] =~ ~r{\Ahttps?://[^/]+/images/blog/authors/cheezy\.jpg\z}
      assert data |> SeoComponents.encode_json_ld() |> Jason.decode!() == data
    end

    test "author_path/1 and author_page_path/2", %{author: author} do
      assert BlogHTML.author_path(author) == "/blog/authors/cheezy"
      assert BlogHTML.author_page_path(author, 1) == "/blog/authors/cheezy"
      assert BlogHTML.author_page_path(author, 3) == "/blog/authors/cheezy?page=3"
    end

    test "author_about/1 renders the compiled about HTML", %{author: author} do
      assert author |> BlogHTML.author_about() |> Phoenix.HTML.safe_to_string() ==
               author.about_html
    end

    test "an author with no about text and no posts shows only the bio and an empty state",
         %{author: author} do
      author = %{author | id: "nobody", about: nil, about_html: nil}

      html =
        Phoenix.Template.render_to_string(BlogHTML, "author", "html",
          author: author,
          posts: [],
          pagination: Blog.paginate([], 1)
        )

      assert html =~ "data-blog-author-bio"
      assert html =~ "data-blog-author-no-posts"
      refute html =~ "data-blog-author-about"
      refute html =~ "data-blog-pagination"
    end
  end

  describe "index_page_path/2" do
    test "page 1 is plain /blog and later pages carry ?page=N" do
      assert BlogHTML.index_page_path(1) == "/blog"
      assert BlogHTML.index_page_path(2) == "/blog?page=2"
      assert BlogHTML.index_page_path(9) == "/blog?page=9"
    end

    test "carries further query parameters, encoded" do
      assert BlogHTML.index_page_path(1, tag: "AI & ML") == "/blog?tag=AI+%26+ML"
      assert BlogHTML.index_page_path(3, q: "elixir") == "/blog?q=elixir&page=3"
    end
  end

  describe "post_body/1" do
    defp body(html), do: %{html: html} |> BlogHTML.post_body() |> Phoenix.HTML.safe_to_string()

    defp youtube_post do
      KanbanWeb.Blog.Renderer.render!("{{< youtube abc_DEF-123 >}}\n", "post.md")
    end

    test "fills the placeholder labels in English and leaves no marker" do
      html = body(youtube_post())

      assert html =~ ~s(<span class="stride-blog-youtube-label">Play video</span>)
      assert html =~ "Loads from YouTube when you press play"
      assert html =~ ~s(data-blog-youtube-title="YouTube video player")
      assert html =~ ~s(lang="en")
      refute html =~ "stride-t:"
    end

    for {locale, play, note} <- [
          {"ja", "動画を再生", "再生するとYouTubeから読み込まれます"},
          {"zh", "播放视频", "播放时将从 YouTube 加载"}
        ] do
      test "fills the placeholder labels in #{locale}" do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, unquote(locale), fn -> body(youtube_post()) end)

        assert html =~ unquote(play)
        assert html =~ unquote(note)
        assert html =~ ~s(lang="#{unquote(locale)}")
        refute html =~ "stride-t:"
      end
    end

    test "every label key a snippet can carry has a translated label" do
      for locale <- ~w(de en es fr ja pt zh), key <- KanbanWeb.Blog.Shortcodes.label_keys() do
        label = Gettext.with_locale(KanbanWeb.Gettext, locale, fn -> BlogHTML.label(key) end)
        assert is_binary(label) and label != ""
      end

      Gettext.with_locale(KanbanWeb.Gettext, "fr", fn ->
        assert BlogHTML.label("video-fallback") == "Télécharger la vidéo"
      end)
    end

    test "escapes a label and leaves the rest of the body untouched" do
      assert body("<p>a &amp; b</p>") == "<p>a &amp; b</p>"
    end

    test "fills every published post with no marker left" do
      for post <- Blog.posts() do
        refute post |> BlogHTML.post_body() |> Phoenix.HTML.safe_to_string() =~ "stride-t:"
      end
    end
  end
end
