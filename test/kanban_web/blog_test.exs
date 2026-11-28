defmodule KanbanWeb.BlogTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.Blog
  alias KanbanWeb.Blog.Authors
  alias KanbanWeb.Blog.Loader

  @images_dir Path.expand("../../priv/static/images/blog", __DIR__)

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
  @post_count 18

  @sample [
    {"tw-retreat-response", "The future of software engineering: My Thoughts - Part 1",
     ~U[2026-03-18 17:47:00Z]},
    {"how-much", "How Much Should I Spend?", ~U[2026-02-05 12:39:01Z]},
    {"ai-kanban-part16", "Building a LiveView app using AI - Part 16", ~U[2025-12-17 13:23:02Z]},
    {"ai-kanban-part1", "Building a LiveView app using AI - Part 1", ~U[2025-09-28 13:52:02Z]}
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
      assert hd(posts).slug == "tw-retreat-response"
      assert List.last(posts).slug == "ai-kanban-part1"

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

      # how-much's two images plus the twenty in the AI Kanban series, so the
      # check cannot pass by finding nothing.
      assert length(srcs) >= 22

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
    # renderer adds to each heading, each pointing at a heading id, and links
    # to other posts, each naming a post that exists.
    test "contains only http(s), mailto and existing-post links and no raw HTML" do
      for post <- Blog.posts() do
        ids =
          for [id] <- Regex.scan(~r/<h\d id="([^"]*)"/, post.html, capture: :all_but_first),
              do: id

        for [href] <- Regex.scan(~r/href="([^"]*)"/, post.html, capture: :all_but_first) do
          case href do
            "#" <> id -> assert id in ids
            "/blog/" <> slug -> assert {:ok, _post} = Blog.fetch(slug)
            _ -> assert href =~ ~r/\A(https?|mailto):/
          end
        end

        refute post.html =~ "<script"
      end
    end
  end

  describe "fetch/1" do
    test "returns every post by its slug" do
      for post <- Blog.posts() do
        assert Blog.fetch(post.slug) == {:ok, post}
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
      # Every post so far is tagged AI.
      assert Blog.posts_by_tag("ai") == Blog.posts()

      assert "AGILE" |> Blog.posts_by_tag() |> Enum.map(& &1.slug) == ["how-much"]

      assert "elixir" |> Blog.posts_by_tag() |> Enum.map(& &1.slug) ==
               for(n <- 16..1//-1, do: "ai-kanban-part#{n}")

      assert Blog.posts_by_tag("Ruby") == []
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

    test "raises once a post on the temporary unmigrated list is loaded", %{tmp_dir: dir} do
      [slug | _] = KanbanWeb.Blog.Renderer.unmigrated_posts()
      write_post(dir, "a.md", front_matter(slug, "2026-01-01T00:00:00Z"))

      error = assert_raise ArgumentError, fn -> Loader.load_posts(dir) end
      assert error.message =~ ~s(the post "#{slug}" is migrated now)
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

  describe "every surface" do
    test "no post description or title carries a shortcode, a placeholder or a label marker" do
      for post <- Blog.posts(), text <- [post.description, post.title] do
        refute text =~ "{{"
        refute text =~ "data-blog-youtube"
        refute text =~ "stride-t:"
      end
    end
  end
end
