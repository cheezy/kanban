defmodule KanbanWeb.Blog.RendererTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.Blog.Renderer

  @path "priv/blog/posts/example.md"

  defp raises(markdown, message, opts \\ []) do
    error = assert_raise ArgumentError, fn -> Renderer.render!(markdown, @path, opts) end
    assert error.message =~ @path
    assert error.message =~ message
  end

  describe "options/0" do
    test "escapes raw HTML and never renders it unsafely" do
      assert Renderer.options()[:render] == [escape: true]
    end
  end

  describe "render!/3" do
    test "escapes raw HTML" do
      html = Renderer.render!("Hello <script>alert(1)</script> world\n", @path)

      refute html =~ "<script>"
      assert html =~ "&lt;script&gt;"
    end

    test "gives headings ids, including one inside a blockquote" do
      html =
        Renderer.render!("## The Current Landscape\n\n> ### Executive summary\n> Text\n", @path)

      assert html =~ ~s(<h2 id="the-current-landscape">)
      assert html =~ ~s(<h3 id="executive-summary">)
    end

    test "renders tables and strikethrough" do
      html = Renderer.render!("| A | B |\n|---|---|\n| 1 | ~~2~~ |\n", @path)

      assert html =~ "<table>"
      assert html =~ "<del>2</del>"
    end

    test "keeps http(s) and mailto links" do
      html =
        Renderer.render!(
          "[a](https://example.com/a) [b](http://example.com/b) [c](mailto:someone@example.com) https://example.com/auto\n",
          @path
        )

      assert html =~ ~s(href="https://example.com/a")
      assert html =~ ~s(href="http://example.com/b")
      assert html =~ ~s(href="mailto:someone@example.com")
      assert html =~ ~s(href="https://example.com/auto")
    end

    test "rewrites /post/name and /post/name/ to /blog/name, turning underscores into hyphens" do
      html =
        Renderer.render!("[a](/post/how-much) [b](/post/how-much/) [c](/post/a_b_c/)\n", @path)

      assert html =~ ~s(href="/blog/how-much">a<)
      assert html =~ ~s(href="/blog/how-much">b<)
      assert html =~ ~s(href="/blog/a-b-c">c<)
      refute html =~ "cheezyworld.ca"
    end

    test "keeps a link to a post on the temporary unmigrated list on cheezyworld.ca" do
      assert "adopting-ai-driven-development" in Renderer.unmigrated_posts()

      html = Renderer.render!("[previous post](/post/adopting-ai-driven-development/)\n", @path)

      assert html =~ ~s(href="https://cheezyworld.ca/post/adopting-ai-driven-development/")
    end

    test "raises on a javascript: link" do
      raises(
        "[x](javascript:alert(1))\n",
        ~s{link "javascript:alert(1)" is not http(s) or mailto}
      )
    end

    test "raises on a data: link, a relative path and a protocol-relative link" do
      raises("[x](data:text/html,hi)\n", "is not http(s) or mailto")
      raises("[x](../secrets)\n", "is not http(s) or mailto")
      raises("[x](//evil.example.com/)\n", "is not http(s) or mailto")
      raises("[x](/post/../../etc)\n", "is not http(s) or mailto")
    end
  end

  describe "render!/3 images" do
    @describetag :tmp_dir

    setup %{tmp_dir: tmp_dir} do
      tmp_dir |> Path.join("x.png") |> File.write!("png")
      %{opts: [image_root: tmp_dir]}
    end

    test "rewrites /img/x.png to /images/blog/x.png", %{opts: opts} do
      html = Renderer.render!("![A chart](/img/x.png)\n", @path, opts)

      assert html =~ ~s(<img loading="lazy" src="/images/blog/x.png" alt="A chart" />)
    end

    test "lazy-loads every image", %{opts: opts} do
      html = Renderer.render!("![One](/img/x.png)\n\n![Two](/img/x.png)\n", @path, opts)

      assert length(Regex.scan(~r/<img /, html)) == 2
      assert length(Regex.scan(~r/<img loading="lazy" /, html)) == 2
    end

    test "leaves a raw <img> in the body escaped, with no loading attribute", %{opts: opts} do
      html = Renderer.render!("<img src=\"x.png\">\n", @path, opts)

      assert html =~ "&lt;img"
      refute html =~ "<img "
      refute html =~ "loading="
    end

    test "reads alt text that wraps over a line break", %{opts: opts} do
      html = Renderer.render!("![Two\nlines](/img/x.png)\n", @path, opts)

      assert html =~ ~s(src="/images/blog/x.png")
      assert html =~ ~s(alt="Two)
    end

    test "raises on an external image", %{opts: opts} do
      raises("![A chart](https://example.com/x.png)\n", "is not a local /img/ image", opts)
    end

    test "raises on a data: image", %{opts: opts} do
      raises("![A chart](data:image/png;base64,AAAA)\n", "is not a local /img/ image", opts)
    end

    test "raises on an image path that tries to leave the image directory", %{opts: opts} do
      raises("![A chart](/img/../x.png)\n", "is not a local /img/ image", opts)
    end

    test "raises on a missing image file", %{opts: opts} do
      raises("![A chart](/img/missing.png)\n", "is missing from priv/static/images/blog/", opts)
    end

    test "raises on an image without alt text", %{opts: opts} do
      raises("![](/img/x.png)\n", "has no alt text", opts)
      raises("![   ](/img/x.png)\n", "has no alt text", opts)
    end

    test "checks images against priv/static/images/blog by default" do
      html = Renderer.render!("![Cost for one developer](/img/one-developer-cost.png)\n", @path)

      assert html =~ ~s(src="/images/blog/one-developer-cost.png")
    end
  end

  describe "render!/3 youtube shortcode" do
    test "renders a local placeholder carrying the id and no youtube URL in an src attribute" do
      html = Renderer.render!("Intro.\n\n{{< youtube abc_DEF-123 >}}\n\nAfter.\n", @path)

      assert html =~ ~s(<div class="stride-blog-youtube" data-blog-youtube="abc_DEF-123")

      assert html =~
               ~s(<button type="button" class="stride-blog-youtube-play" data-blog-youtube-play)

      assert html =~ "<stride-t:play-video>"
      assert html =~ "<stride-t:youtube-note>"
      refute html =~ ~r/src="[^"]*youtube/i
      refute html =~ "<iframe"
      refute html =~ "<img"
      refute html =~ "{{"
      assert html =~ "<p>Intro.</p>"
      assert html =~ "<p>After.</p>"
    end

    test "keeps underscores that markdown would read as emphasis" do
      html = Renderer.render!("{{< youtube _abcdefghi_ >}}\n", @path)

      assert html =~ ~s(data-blog-youtube="_abcdefghi_")
    end

    test "renders two placeholders, each with its own id" do
      html = Renderer.render!("{{< youtube aaaaaaaaaaa >}}\n\n{{<youtube bbbbbbbbbbb>}}\n", @path)

      assert html =~ ~s(data-blog-youtube="aaaaaaaaaaa")
      assert html =~ ~s(data-blog-youtube="bbbbbbbbbbb")
    end

    test "an invalid youtube id raises naming the file and line" do
      raises("Intro.\n\n{{< youtube short >}}\n", "#{@path}:3: youtube id \"short\" is not")
      raises(~s({{< youtube "abc" onload="x" >}}\n), "is not an 11-character YouTube id")
      raises("{{< youtube abcdefghijkl >}}\n", "is not an 11-character YouTube id")
    end

    test "adds the line offset to the line it names" do
      raises("{{< youtube short >}}\n", "#{@path}:8:", line_offset: 7)
    end

    test "raises on a youtube shortcode that is not alone on its own line" do
      raises("Watch {{< youtube abc_DEF-123 >}} now.\n", "#{@path}:1: unsupported Hugo shortcode")
      raises("- {{< youtube abc_DEF-123 >}}\n", "#{@path}:1: unsupported Hugo shortcode")
      raises("> {{< youtube abc_DEF-123 >}}\n", "unsupported Hugo shortcode")
    end

    test "a youtube shortcode inside a fenced code block or inline code stays code" do
      html =
        Renderer.render!(
          "```markdown\n{{< youtube abc_DEF-123 >}}\n```\n\nUse `{{< x >}}`.\n",
          @path
        )

      assert html =~ "{{&lt; youtube abc_DEF-123 &gt;}}"
      assert html =~ "<code>{{&lt; x &gt;}}</code>"
      refute html =~ "data-blog-youtube"
    end

    test "raises on a post containing the reserved placeholder text" do
      raises("STRIDE-BLOG-EMBED-0\n", "contains the reserved text")
    end
  end

  describe "render!/3 video shortcode" do
    @describetag :tmp_dir

    setup %{tmp_dir: tmp_dir} do
      tmp_dir |> Path.join("x.mp4") |> File.write!("mp4")
      %{opts: [video_root: tmp_dir]}
    end

    test "renders a video tag from /videos/blog/ with a fallback link", %{opts: opts} do
      html = Renderer.render!(~s({{< video "/img/x.mp4" >}}\n), @path, opts)

      assert html =~
               ~s(<video class="stride-blog-video" controls preload="metadata" src="/videos/blog/x.mp4">)

      assert html =~
               ~s(<a href="/videos/blog/x.mp4" lang="<stride-t:locale>"><stride-t:video-fallback></a>)

      refute html =~ "{{"
    end

    test "a missing file raises naming the file and line", %{opts: opts} do
      raises(~s(Intro.\n\n{{< video "/img/missing.mp4" >}}\n), "#{@path}:3: video", opts)

      raises(
        ~s({{< video "/img/missing.mp4" >}}\n),
        "is missing from priv/static/videos/blog/",
        opts
      )
    end

    test "raises on a path outside the video directory or not an mp4", %{opts: opts} do
      raises(~s({{< video "/img/../x.mp4" >}}\n), "is not a double-quoted local", opts)

      raises(
        ~s({{< video "https://example.com/x.mp4" >}}\n),
        "is not a double-quoted local",
        opts
      )

      raises(~s({{< video "/img/x.webm" >}}\n), "is not a double-quoted local", opts)
      raises(~s({{< video /img/x.mp4 >}}\n), "is not a double-quoted local", opts)
    end

    test "checks videos against priv/static/videos/blog by default" do
      raises(~s({{< video "/img/x.mp4" >}}\n), "is missing from priv/static/videos/blog/")
    end
  end

  describe "render!/3 code fences and other shortcodes" do
    test "a fence with {linenos=inline hl_lines=[8]} renders as a plain language code block" do
      html = Renderer.render!("```elixir {linenos=inline hl_lines=[8]}\nx = 1\n```\n", @path)

      assert html =~ ~s(<pre><code class="language-elixir">x = 1)
      refute html =~ "linenos"
      refute html =~ "hl_lines"
    end

    test "a fence with only attributes renders as a code block with no language" do
      html = Renderer.render!("```{linenos=true}\nx = 1\n```\n", @path)

      assert html =~ "<pre><code>x = 1"
      refute html =~ "linenos"
    end

    test "an unknown shortcode raises naming the file and line" do
      raises("Intro.\n\n{{% note %}}\n", "#{@path}:3: unsupported Hugo shortcode")
      raises(~s(Intro.\n\nSee {{< ref "other" >}}.\n), "#{@path}:3: unsupported Hugo shortcode")
      raises("{{<x>}}\n", "#{@path}:1: unsupported Hugo shortcode")
      raises("## Title {{< x >}}\n", "#{@path}:1: unsupported Hugo shortcode")
      raises("| A |\n|---|\n| {{% x %}} |\n", "#{@path}:3: unsupported Hugo shortcode")
      raises("Line one\nline two {{% x %}}\n", "#{@path}:2: unsupported Hugo shortcode")
    end
  end
end
