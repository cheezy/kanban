defmodule KanbanWeb.BlogTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.Blog
  alias KanbanWeb.Blog.Authors
  alias KanbanWeb.Blog.Loader
  alias KanbanWeb.Blog.Search

  @images_dir Path.expand("../../priv/static/images/blog", __DIR__)
  @videos_dir Path.expand("../../priv/static/videos/blog", __DIR__)

  defp write_post(dir, name, lines, body \\ "Body.\n") do
    dir
    |> Path.join(name)
    |> File.write!("---\n" <> Enum.join(lines, "\n") <> "\n---\n\n" <> body)
  end

  defp front_matter(slug, date, extra \\ []) do
    [
      "date: '#{date}'",
      "title: 'Post #{slug}'",
      "author: cheezy",
      "slug: '#{slug}'",
      ~s(description: "About #{slug}.")
    ] ++ extra
  end

  # The catalog grows as posts are copied over, so these tests check what must
  # hold for every post, plus a pinned count and a small pinned sample, rather
  # than an exact list. docs/blog.md says what to change when adding a post.
  @post_count 75

  @sample [
    {"why-the-stride-workflow-works", "Why the Stride Workflow works so well",
     ~U[2026-11-22 16:11:00Z]},
    {"tw-retreat-response", "The future of software engineering: My Thoughts - Part 1",
     ~U[2026-03-18 17:47:00Z]},
    {"how-much", "How Much Should I Spend?", ~U[2026-02-05 12:39:01Z]},
    {"getting-started-with-stride", "Getting Started with Stride", ~U[2026-01-05 14:03:25Z]},
    {"ai-kanban-part16", "Building a LiveView app using AI - Part 16", ~U[2025-12-17 13:23:02Z]},
    {"ai-kanban-part1", "Building a LiveView app using AI - Part 1", ~U[2025-09-28 13:52:02Z]},
    {"hello-world-again", "Hello world (again eh)!", ~U[2025-09-26 11:43:32Z]}
  ]

  describe "posts/0" do
    test "every post has a 150 to 160 character description, a known author, a DateTime date and a unique slug" do
      posts = Blog.posts()

      for post <- posts do
        assert %DateTime{} = post.date
        assert String.length(post.description) in 150..160, post.slug
        assert {:ok, _author} = Blog.author(post.author)
        assert post.slug =~ ~r/\A[a-z0-9]+(-[a-z0-9]+)*\z/
        assert post.html =~ "<p>"
        refute Map.has_key?(post, :draft)
      end

      slugs = Enum.map(posts, & &1.slug)
      assert Enum.uniq(slugs) == slugs
      assert length(posts) == @post_count
    end

    test "posts are newest first and the pinned sample's titles and dates match" do
      posts = Blog.posts()
      dates = Enum.map(posts, & &1.date)

      assert Enum.sort(dates, {:desc, DateTime}) == dates
      assert hd(posts).slug == "stride-hierarchy"
      assert List.last(posts).slug == "hello-world-again"

      for {slug, title, date} <- @sample do
        assert {:ok, post} = Blog.fetch(slug)
        assert post.title == title
        assert post.date == date
        assert post.author == "cheezy"
      end

      assert {:ok, %{tags: ["AI", "Elixir", "Phoenix", "LiveView"]}} =
               Blog.fetch("ai-kanban-part1")
    end

    test "every /images/blog/ src in every post exists on disk" do
      srcs =
        for post <- Blog.posts(),
            [file] <-
              Regex.scan(~r/src="\/images\/blog\/([^"]+)"/, post.html, capture: :all_but_first),
            do: file

      # how-much's two images, the twenty in the AI Kanban series and nine in
      # the other migrated posts, so the check cannot pass by finding nothing.
      assert length(srcs) >= 31

      for file <- srcs do
        assert @images_dir |> Path.join(file) |> File.regular?(), file
      end
    end

    test "renders how-much's two images with alt text from /images/blog/" do
      {:ok, post} = Blog.fetch("how-much")

      assert post.html =~
               ~s(<img loading="lazy" src="/images/blog/one-developer-cost.png" alt="Cost for one developer" />)

      assert post.html =~
               ~s(<img loading="lazy" src="/images/blog/one-developer-with-ai.png" alt="Cost increase for one developer with AI" />)

      assert @images_dir |> Path.join("one-developer-cost.png") |> File.regular?()
      assert @images_dir |> Path.join("one-developer-with-ai.png") |> File.regular?()
    end

    # Besides the post's own links, the only hrefs are the "#id" anchors the
    # renderer adds to each heading, each pointing at a heading id, links to
    # other posts, each naming a post that exists, and a video's fallback
    # link to its own file under /videos/blog/.
    test "contains only http(s), mailto and existing-post links and no raw HTML" do
      for post <- Blog.posts() do
        ids =
          for [id] <- Regex.scan(~r/<h\d id="([^"]*)"/, post.html, capture: :all_but_first),
              do: id

        for [href] <- Regex.scan(~r/href="([^"]*)"/, post.html, capture: :all_but_first) do
          case href do
            "#" <> id -> assert id in ids
            "/blog/" <> slug -> assert {:ok, _post} = Blog.fetch(slug)
            "/videos/blog/" <> file -> assert @videos_dir |> Path.join(file) |> File.regular?()
            _ -> assert href =~ ~r/\A(https?|mailto):/
          end
        end

        refute post.html =~ "<script"
      end
    end

    # Every Hugo post is here now, so no post may still send a reader to a
    # post on cheezyworld.ca.
    test "no post links to cheezyworld.ca/post/" do
      for post <- Blog.posts() do
        refute post.html =~ "cheezyworld.ca/post/", post.slug
      end
    end

    # The migration converted every raw <video> and <a> to a shortcode or a
    # markdown link, so none is left to show as escaped text. Code blocks may
    # show HTML on purpose, so they are left out of the check.
    test "no post's html contains an escaped <video>, <source> or <a> tag outside a code block" do
      for post <- Blog.posts() do
        prose = Regex.replace(~r{<pre\b.*?</pre>|<code>.*?</code>}s, post.html, "")
        refute prose =~ ~r/&lt;\/?(video|source|a)[\s&]/, post.slug
      end
    end
  end

  describe "sitemap_paths/0" do
    test "lists /blog, then every published post, then every author page, once each" do
      paths = Blog.sitemap_paths()

      assert paths ==
               ["/blog"] ++
                 Enum.map(Blog.posts(), &("/blog/" <> &1.slug)) ++
                 Enum.map(Authors.all(), &("/blog/authors/" <> &1.id))

      assert Enum.uniq(paths) == paths
      assert length(paths) == 1 + length(Blog.posts()) + length(Authors.all())
    end

    test "every post path names a slug fetch/1 finds and every author path an author/1 finds" do
      for "/blog/" <> rest <- Blog.sitemap_paths() do
        case rest do
          "authors/" <> id -> assert {:ok, _author} = Blog.author(id)
          slug -> assert {:ok, _post} = Blog.fetch(slug)
        end
      end
    end

    test "names no feed and no query string" do
      for path <- Blog.sitemap_paths() do
        refute path =~ "?"
        refute path == "/blog/feed.xml"
      end
    end
  end

  describe "fetch/1" do
    test "returns every post by its slug" do
      for post <- Blog.posts() do
        assert Blog.fetch(post.slug) == {:ok, post}
      end
    end

    test "returns the posts whose Hugo file names have underscores by their hyphenated slugs" do
      for {slug, file_name} <- [
            {"getting-started-with-stride", "getting_started_with_stride"},
            {"my-dev-environment", "my_dev_environment"},
            {"stride-workflow", "stride_workflow"}
          ] do
        assert {:ok, %{slug: ^slug}} = Blog.fetch(slug)
        assert Blog.fetch(file_name) == :error
      end
    end

    test "returns :error for an unknown slug and for a path" do
      assert Blog.fetch("nope") == :error
      assert Blog.fetch("../x") == :error
      assert Blog.fetch("priv/blog/posts/how-much.md") == :error
    end
  end

  describe "posts_by_tag/1" do
    test "compares tags case-insensitively" do
      # Every post but upgrade-elixir-and-fly is tagged AI.
      assert Blog.posts_by_tag("ai") ==
               Enum.reject(Blog.posts(), &(&1.slug == "upgrade-elixir-and-fly"))

      assert "AGILE" |> Blog.posts_by_tag() |> Enum.map(& &1.slug) |> Enum.sort() ==
               Enum.sort(~w(
                 adopting-ai-driven-development agile-and-ai ai-tensions
                 does-programming-language-matter getting-started-with-stride how-much
                 metrics monorepo-for-agents my-dev-environment new-skills scaling-the-new-team
                 stride-active-guidence
                 stride-enhanced-workflow stride-has-skills stride-hierarchy stride-next stride-workflow
                 the-new-team using-stride-to-enhance-stride what-is-a-task what-is-stride
                 why-the-stride-workflow-works
               ))

      assert "elixir" |> Blog.posts_by_tag() |> Enum.map(& &1.slug) |> Enum.sort() ==
               Enum.sort(
                 ~w(hello-world-again my-dev-environment upgrade-elixir-and-fly) ++
                   for(n <- 16..1//-1, do: "ai-kanban-part#{n}")
               )

      assert "fly.io" |> Blog.posts_by_tag() |> Enum.map(& &1.slug) == ["upgrade-elixir-and-fly"]

      assert Blog.posts_by_tag("Ruby") == []
    end
  end

  describe "tags/0" do
    test "lists each tag once with its post count, case-insensitively, sorted by name" do
      tags = Blog.tags()
      names = Enum.map(tags, & &1.name)

      # Once each, whatever the case.
      assert length(Enum.uniq_by(names, &String.downcase/1)) == length(names)
      assert names == Enum.sort_by(names, &{String.downcase(&1), &1})

      # Every tag on a post is listed, and every listed tag counts its posts.
      on_posts = Blog.posts() |> Enum.flat_map(& &1.tags) |> Enum.map(&String.downcase/1)
      listed = names |> Enum.map(&String.downcase/1) |> Enum.sort()
      assert on_posts |> Enum.uniq() |> Enum.sort() == listed

      for %{name: name, count: count} <- tags do
        assert count == length(Blog.posts_by_tag(name))
        assert count > 0
      end

      assert %{name: "Continuous Delivery"} = Enum.find(tags, &(&1.name == "Continuous Delivery"))
      assert Enum.find(tags, &(&1.name == "Fly.io")).count == 1
    end
  end

  describe "fetch_tag/1" do
    test "finds a compiled tag case-insensitively and rejects anything else" do
      assert {:ok, %{name: "AI"} = ai} = Blog.fetch_tag("AI")
      assert Blog.fetch_tag("ai") == {:ok, ai}
      assert {:ok, %{name: "Continuous Delivery"}} = Blog.fetch_tag("continuous delivery")

      for value <- ["Ruby", "", " AI", "AI ", "<script>", ["AI"], %{"a" => "AI"}, nil] do
        assert Blog.fetch_tag(value) == :error
      end
    end
  end

  describe "paginate/3" do
    test "a list of exactly five entries has one page" do
      assert %{entries: [1, 2, 3, 4, 5], total_pages: 1} =
               1..5 |> Enum.to_list() |> Blog.paginate(1)
    end

    test "returns the right entries, page and total_pages for first, middle and last pages" do
      list = Enum.to_list(1..12)

      assert Blog.paginate(list, 1) == %{
               entries: [1, 2, 3, 4, 5],
               page: 1,
               total_pages: 3,
               total_entries: 12
             }

      assert Blog.paginate(list, 2).entries == [6, 7, 8, 9, 10]
      assert %{entries: [11, 12], page: 3, total_pages: 3} = Blog.paginate(list, 3)
    end

    test "of an empty list has one page with no entries" do
      assert Blog.paginate([], 1) ==
               %{entries: [], page: 1, total_pages: 1, total_entries: 0}
    end

    test "an exact multiple has no trailing empty page and a page past the end is empty" do
      list = Enum.to_list(1..10)

      assert Blog.paginate(list, 2) ==
               %{entries: [6, 7, 8, 9, 10], page: 2, total_pages: 2, total_entries: 10}

      assert %{entries: [], page: 3, total_pages: 2} = Blog.paginate(list, 3)
    end

    test "takes a per_page and pages any list, such as a tag's posts" do
      assert %{entries: [3, 4], total_pages: 3} = Blog.paginate([1, 2, 3, 4, 5], 2, 2)

      posts = Blog.posts_by_tag("AI")
      first = Blog.paginate(posts, 1)
      assert first.entries == Enum.take(posts, 5)
      assert first.total_entries == length(posts)
    end

    test "every post appears once across the pages of the index, in order" do
      posts = Blog.posts()
      %{total_pages: total} = Blog.paginate(posts, 1)

      assert Enum.flat_map(1..total, &Blog.paginate(posts, &1).entries) == posts
      assert total == div(length(posts) + 4, 5)
    end

    test "rejects a page or per_page that is not a positive integer" do
      for {page, per_page} <- [{0, 5}, {-1, 5}, {1, 0}, {"2", 5}] do
        assert_raise FunctionClauseError, fn -> Blog.paginate([1], page, per_page) end
      end
    end
  end

  describe "posts_by_author/1" do
    test "returns the author's posts newest first" do
      posts = Blog.posts_by_author("cheezy")

      assert posts != []
      assert posts == Enum.filter(Blog.posts(), &(&1.author == "cheezy"))
      assert posts == Enum.sort_by(posts, & &1.date, {:desc, DateTime})
    end

    test "an unknown author has no posts" do
      assert Blog.posts_by_author("nobody") == []
    end
  end

  describe "author/1" do
    test "resolves cheezy with public profile details only" do
      assert {:ok, author} = Blog.author("cheezy")
      assert author.name == "Jeff \"Cheezy\" Morgan"
      assert author.avatar == "/images/blog/authors/cheezy.jpg"
      assert Enum.map(author.links, & &1.label) == ["LinkedIn", "GitHub"]
      refute inspect(author) =~ "@"

      assert @images_dir |> Path.join("authors/cheezy.jpg") |> File.regular?()
    end

    test "returns :error for an unknown author" do
      assert Blog.author("nobody") == :error
      assert Authors.all() |> Enum.map(& &1.id) == ["cheezy"]
    end
  end

  describe "__mix_recompile__?/0" do
    test "is false while the posts and images on disk are unchanged" do
      refute Blog.__mix_recompile__?()
    end
  end

  describe "search/1" do
    # Hand-built posts, newest first as the index keeps them, so each rule
    # is checked against text the test controls.
    defp entry(slug, fields) do
      Map.merge(%{slug: slug, title: "", description: "", tags: [], text: ""}, Map.new(fields))
    end

    defp run(posts, query), do: posts |> Search.index() |> Search.run(query)

    test "a query of combining marks alone has no words and keeps every post in order" do
      # "́" survives search_query/1 but normalises to nothing.
      assert Blog.search_query("́") == "́"
      assert run(fixtures(), "́") == Enum.map(fixtures(), & &1.slug)
    end

    defp fixtures do
      [
        entry("body-new", title: "Newest", text: "phoenix liveview body"),
        entry("title", title: "LiveView in Phoenix", text: "nothing here"),
        entry("meta", title: "Other", description: "All about LiveView", text: "phoenix"),
        entry("tagged", title: "Tagged", tags: ["Phoenix"], text: "liveview"),
        entry("body-old", title: "Oldest", text: "liveview and phoenix again"),
        entry("half", title: "Half", text: "only phoenix")
      ]
    end

    test "search/1 matches every word across title, description, tags and body" do
      assert run(fixtures(), "phoenix liveview") |> Enum.sort() ==
               Enum.sort(~w(body-new title meta tagged body-old))

      # A missing word excludes the post, wherever the others matched.
      assert run(fixtures(), "phoenix nowhere") == []

      assert run(fixtures(), "liveview") |> Enum.sort() ==
               Enum.sort(~w(body-new title meta tagged body-old))
    end

    test "search/1 ranks a title match above a body-only match" do
      # Title first, then description or tags (newest first), then body-only
      # (newest first).
      assert run(fixtures(), "liveview phoenix") == ~w(title meta tagged body-new body-old)
    end

    test "search/1 ignores case and accents" do
      posts = [
        entry("cafe", title: "Café Society", text: "naïve résumé"),
        entry("plain", title: "Plain", text: "CAFE RESUME")
      ]

      assert run(posts, "CAFE") == ~w(cafe plain)
      assert run(posts, "café") == ~w(cafe plain)
      assert run(posts, "Resume") |> Enum.sort() == ~w(cafe plain)
      assert run(posts, "naive") == ~w(cafe)
      # NFD also folds Japanese voiced kana onto the unvoiced ones.
      assert run([entry("kana", text: "ガイド")], "カイド") == ~w(kana)
    end

    test "search/1 truncates a query over 100 characters or 10 words" do
      words = Enum.map_join(1..12, " ", &"w#{&1}")
      assert Blog.search_query(words) == Enum.map_join(1..10, " ", &"w#{&1}")

      long = String.duplicate("a", 150)
      assert Blog.search_query(long) == String.duplicate("a", 100)
      assert ("x " <> long) |> Blog.search_query() |> String.length() <= 100

      # The eleventh word is dropped, so it cannot exclude a post.
      assert [_ | _] = Blog.search(Enum.map_join(1..10, " ", fn _ -> "the" end) <> " xyzzyq")
      assert [] = Blog.search(String.duplicate("the ", 9) <> "xyzzyq")
    end

    test "search/1 treats regex metacharacters such as .* and ( as literal text" do
      posts = [entry("abz", text: "abz"), entry("literal", text: "call f( a.*z [x] here")]

      assert run(posts, "a.*z") == ~w(literal)
      assert run(posts, "f(") == ~w(literal)
      assert run(posts, "[x]") == ~w(literal)
      assert run(posts, "(") == ~w(literal)
      assert run(posts, ".*") == ~w(literal)
      assert Blog.search("(((((((((a*)*)*)*)*)*)*)*)*)") == []
    end

    test "a query of only spaces, or one that is not a string, is the normal list" do
      assert Blog.search("   ") == Blog.posts()
      assert Blog.search(nil) == Blog.posts()
      assert Blog.search(["AI"]) == Blog.posts()
      assert Blog.search_query("  \t\n ") == nil
      assert Blog.search_query(<<0xFF>>) == nil
      assert Blog.search_query(%{"a" => "b"}) == nil
      assert Blog.search_query("  two   words ") == "two words"
    end

    test "a tag limits the search to that tag's posts" do
      ai = "AI" |> Blog.posts_by_tag() |> MapSet.new(& &1.slug)
      results = Blog.search("the", "ai")

      assert results != []
      assert Enum.all?(results, &MapSet.member?(ai, &1.slug))
      assert Blog.search(" ", "AI") == Blog.posts_by_tag("AI")
    end

    test "against the real posts, a title word puts that post first" do
      assert [%{slug: "how-much"} | _] = Blog.search("spend")
      assert Blog.search("xyzzyq") == []

      for post <- Blog.search("LiveView") do
        haystack =
          [post.title, post.description, post.text | post.tags]
          |> Enum.join(" ")
          |> Search.normalize()

        assert haystack =~ "liveview"
      end
    end
  end

  describe "Search.plain_text/1" do
    test "drops tags and label markers, decodes entities once and collapses whitespace" do
      html =
        ~s(<p>Hello <strong>world</strong> &amp; &lt;script&gt; &amp;lt; &quot;x&quot; &#39;y&#x27;</p>\n) <>
          ~s(<div data-title="<stride-t:youtube-title>"><span><stride-t:play-video></span></div>) <>
          ~s(<p>a&nbsp;b &bogus; &#0; &#xD800;</p>)

      assert Search.plain_text(html) ==
               ~s(Hello world & <script> &lt; "x" 'y' a b &bogus; &#0; &#xD800;)
    end
  end

  describe "Loader" do
    @describetag :tmp_dir

    test "empty directory gives no posts", %{tmp_dir: dir} do
      assert Loader.load_posts(dir) == []
      assert dir |> Path.join("missing") |> Loader.load_posts() == []
    end

    test "skips drafts and sorts newest first", %{tmp_dir: dir} do
      write_post(dir, "a.md", front_matter("older", "2026-01-01T00:00:00-05:00"))
      write_post(dir, "b.md", front_matter("newer", "2026-02-01T00:00:00-05:00"))

      write_post(
        dir,
        "c.md",
        front_matter("hidden", "2026-03-01T00:00:00-05:00", ["draft: true"])
      )

      assert dir |> Loader.load_posts() |> Enum.map(& &1.slug) == ["newer", "older"]
    end

    test "raises naming the file on an unknown author", %{tmp_dir: dir} do
      lines = front_matter("x", "2026-01-01T00:00:00Z") |> List.replace_at(2, "author: nobody")
      write_post(dir, "bad.md", lines)

      error = assert_raise ArgumentError, fn -> Loader.load_posts(dir) end
      assert error.message =~ "bad.md: unknown author \"nobody\""
    end

    test "raises naming the file on an unsafe body", %{tmp_dir: dir} do
      write_post(
        dir,
        "bad.md",
        front_matter("x", "2026-01-01T00:00:00Z"),
        "[x](javascript:alert(1))\n"
      )

      error = assert_raise ArgumentError, fn -> Loader.load_posts(dir) end
      assert error.message =~ "bad.md: link"
    end

    test "raises on two posts with the same slug, naming both files", %{tmp_dir: dir} do
      write_post(dir, "a.md", front_matter("same", "2026-01-01T00:00:00Z"))
      write_post(dir, "b.md", front_matter("same", "2026-02-01T00:00:00Z"))

      error = assert_raise ArgumentError, fn -> Loader.load_posts(dir) end
      assert error.message =~ ~s(two posts share the slug "same": )
      assert error.message =~ ~r/a\.md, .*b\.md\z/
    end

    test "raises when a draft shares its slug with a published post", %{tmp_dir: dir} do
      write_post(dir, "live.md", front_matter("same", "2026-01-01T00:00:00Z"))

      write_post(
        dir,
        "draft.md",
        front_matter("same", "2026-02-01T00:00:00Z", ["draft: true"])
      )

      error = assert_raise ArgumentError, fn -> Loader.load_posts(dir) end
      assert error.message =~ ~s(two posts share the slug "same")
      assert error.message =~ "draft.md"
      assert error.message =~ "live.md"
    end

    test "raises when two drafts share a slug", %{tmp_dir: dir} do
      write_post(dir, "a.md", front_matter("same", "2026-01-01T00:00:00Z", ["draft: true"]))
      write_post(dir, "b.md", front_matter("same", "2026-02-01T00:00:00Z", ["draft: true"]))

      assert_raise ArgumentError, ~r/two posts share the slug "same"/, fn ->
        Loader.load_posts(dir)
      end
    end

    test "a post's :text is its body as plain text, code blocks included", %{tmp_dir: dir} do
      write_post(
        dir,
        "a.md",
        front_matter("a", "2026-01-01T00:00:00Z"),
        "Some *emphasis* & <b>escaped</b>.\n\n```elixir\nzyxwvut_only_in_code = 1\n```\n"
      )

      [post] = Loader.load_posts(dir)

      assert post.text =~ "Some emphasis & <b>escaped</b>."
      assert post.text =~ "zyxwvut_only_in_code = 1"
      refute post.text =~ "<p>"
      refute post.text =~ "<code"
      assert [_] = [post] |> Search.index() |> Search.run("ZYXWVUT_ONLY_IN_CODE")
    end

    test "loaded posts carry no internal :path or :draft key", %{tmp_dir: dir} do
      write_post(dir, "a.md", front_matter("a", "2026-01-01T00:00:00Z"))

      assert [post] = Loader.load_posts(dir)
      refute Map.has_key?(post, :path)
      refute Map.has_key?(post, :draft)
    end

    test "listing_hash/3 changes when a post is added", %{tmp_dir: dir} do
      videos = Path.join(dir, "videos")
      before = Loader.listing_hash(dir, @images_dir, videos)
      write_post(dir, "a.md", front_matter("a", "2026-01-01T00:00:00Z"))

      refute Loader.listing_hash(dir, @images_dir, videos) == before
    end

    test "listing_hash/3 changes when a video is added", %{tmp_dir: dir} do
      videos = Path.join(dir, "videos")
      File.mkdir_p!(videos)
      before = Loader.listing_hash(dir, @images_dir, videos)
      videos |> Path.join("x.mp4") |> File.write!("mp4")

      refute Loader.listing_hash(dir, @images_dir, videos) == before
    end

    test "a link to a slug no loaded post has raises naming the file", %{tmp_dir: dir} do
      write_post(
        dir,
        "a.md",
        front_matter("a", "2026-01-01T00:00:00Z"),
        "[b](/post/no_such_post/)\n"
      )

      error = assert_raise ArgumentError, fn -> Loader.load_posts(dir) end
      assert error.message =~ "a.md: links to /blog/no-such-post but no post has that slug"
    end

    test "a link to another post, published or draft, rewrites to /blog/<slug>", %{tmp_dir: dir} do
      write_post(
        dir,
        "a.md",
        front_matter("a", "2026-01-01T00:00:00Z"),
        "[b](/post/b_post/) [c](/post/c)\n"
      )

      write_post(dir, "b.md", front_matter("b-post", "2026-02-01T00:00:00Z"))
      write_post(dir, "c.md", front_matter("c", "2026-03-01T00:00:00Z", ["draft: true"]))

      assert [_b, a] = Loader.load_posts(dir)
      assert a.html =~ ~s(href="/blog/b-post")
      assert a.html =~ ~s(href="/blog/c")
    end

    test "errors name the line in the file, counting the front matter", %{tmp_dir: dir} do
      write_post(
        dir,
        "a.md",
        front_matter("a", "2026-01-01T00:00:00Z"),
        "Intro.\n\n{{% note %}}\n"
      )

      # Front matter: the --- line, five fields, ---, then a blank line.
      error = assert_raise ArgumentError, fn -> Loader.load_posts(dir) end
      assert error.message =~ ~r/a\.md:11: unsupported Hugo shortcode/
    end
  end

  defp count_of(text, pattern), do: text |> :binary.matches(pattern) |> length()

  describe "every surface" do
    test "no post description or title carries a shortcode, a placeholder or a label marker" do
      for post <- Blog.posts(), text <- [post.description, post.title] do
        refute text =~ "{{"
        refute text =~ "data-blog-youtube"
        refute text =~ "stride-t:"
      end
    end

    test "every post's searchable text carries no markup, marker or placeholder" do
      for post <- Blog.posts() do
        assert is_binary(post.text) and post.text != ""
        refute post.text =~ "stride-t:"
        refute post.text =~ "data-blog-youtube"
        assert post.text == Search.plain_text(post.html)
        # Every "<" left in the text was an escaped one in the HTML (code that
        # shows markup), never a tag the renderer wrote.
        assert count_of(post.text, "<") == count_of(post.html, "&lt;")
      end
    end
  end
end
