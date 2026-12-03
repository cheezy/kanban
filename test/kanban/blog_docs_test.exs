defmodule Kanban.BlogDocsTest do
  @moduledoc """
  Keeps the front matter table in `docs/blog.md` in step with
  `KanbanWeb.Blog.FrontMatter` (W2952), so a key added to or removed from
  the parser fails here until the guide says so.
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.Blog.FrontMatter

  @doc_path "docs/blog.md"

  setup_all do
    %{rows: @doc_path |> File.read!() |> key_rows()}
  end

  # Rows of the key table look like "| `title` | Yes | ... |".
  defp key_rows(doc) do
    for [key, required] <-
          Regex.scan(~r/^\| `([a-z_]+)` \| (Yes|No)\b/m, doc, capture: :all_but_first),
        do: {key, required == "Yes"}
  end

  test "the key table lists exactly the keys FrontMatter accepts", %{rows: rows} do
    assert rows |> Enum.map(&elem(&1, 0)) |> Enum.sort() == FrontMatter.keys()
  end

  test "the key table marks exactly the required keys as required", %{rows: rows} do
    required = for {key, true} <- rows, do: key
    assert Enum.sort(required) == FrontMatter.required_keys()
  end

  test "the example front matter block parses" do
    [example] =
      Regex.run(~r/^```markdown\n(---\n.*?\n---\n.*?)```$/ms, File.read!(@doc_path),
        capture: :all_but_first
      )

    {fields, _body} = FrontMatter.parse!(example, @doc_path)

    assert fields |> Map.keys() |> Enum.map(&Atom.to_string/1) |> Enum.sort() ==
             FrontMatter.keys()
  end

  defp section(heading) do
    [body] =
      Regex.run(~r/^## #{heading}\n(.*?)(?=^## )/ms, File.read!(@doc_path),
        capture: :all_but_first
      )

    body
  end

  test "the guide documents both shortcodes and the YouTube CSP exception (W2953)" do
    videos = section("Videos, code fences and links to other posts")

    assert videos =~ "{{< youtube "
    assert videos =~ ~s({{< video "/img/)
    assert videos =~ "priv/static/videos/blog/"
    assert videos =~ "`/blog/<slug>`"

    assert section("The YouTube CSP exception") =~
             "frame-src 'self' https://www.youtube-nocookie.com"
  end

  # Each value the blog tests still pin, and the file that pins it.
  @pinned [
    {"@post_count", "test/kanban_web/blog_test.exs"},
    {"@sample", "test/kanban_web/blog_test.exs"},
    {"Authors.all()", "test/kanban_web/blog_test.exs"},
    {"@sample_slugs", "test/kanban_web/controllers/blog_controller_test.exs"}
  ]

  test "Updating the tests names every value the blog tests still pin (W2954)" do
    updating = section("Updating the tests")

    for {name, file} <- @pinned do
      assert updating =~ "`#{name}`", "docs/blog.md does not mention #{name}"
      assert updating =~ "`#{file}`", "docs/blog.md does not name #{file}"
      assert File.read!(file) =~ name, "#{file} no longer has #{name}"
    end

    # The tests no longer pin an exact list of posts or a @slugs attribute.
    refute updating =~ "exact list of posts"
    refute updating =~ "`@slugs`"

    refute "test/kanban_web/controllers/blog_controller_test.exs" |> File.read!() =~
             ~r/@slugs\b/
  end

  test "Where posts live says the index pages five posts at a time (W2956)" do
    where = section("Where posts live")

    assert where =~ "five posts per page"
    assert where =~ "`/blog?page=2`"
    assert where =~ "answers 404"
    assert where =~ "`KanbanWeb.Blog.paginate/3`"
    assert {:module, KanbanWeb.Blog} = Code.ensure_loaded(KanbanWeb.Blog)
    assert function_exported?(KanbanWeb.Blog, :paginate, 3)
  end

  test "Where posts live describes search, and Not supported yet no longer lists it (W2958)" do
    where = section("Where posts live")

    assert where =~ "`/blog?q=liveview+hooks`"
    assert where =~ "every word"
    assert where =~ "100 characters"
    assert where =~ "10 words"
    assert where =~ "`/blog?tag=AI&q=agents&page=2`"
    assert where =~ "`KanbanWeb.Blog.search/2`"
    assert where =~ "`String.contains?/2`"
    assert {:module, KanbanWeb.Blog} = Code.ensure_loaded(KanbanWeb.Blog)
    assert function_exported?(KanbanWeb.Blog, :search, 2)

    [covered, missing] = "Not supported yet" |> section() |> String.split("It does not have:")
    assert covered =~ "search"
    refute missing =~ ~r/search/i
  end

  test "Not supported yet no longer lists YouTube or videos (W2953)" do
    [_covered, missing] = "Not supported yet" |> section() |> String.split("It does not have:")

    assert missing =~ "- raw HTML"
    refute missing =~ ~r/youtube|embeds|video/i
  end

  test "The feed documents /blog/feed.xml, and Not supported yet no longer lists a feed (W2959)" do
    feed = section("The feed")

    assert feed =~ "`/blog/feed.xml`"
    assert feed =~ "RSS 2.0"
    assert feed =~ "`KanbanWeb.BlogFeedXML`"
    assert feed =~ "before `/blog/:slug`"
    assert feed =~ "`:seo`"
    refute feed =~ "flag"
    refute feed =~ "`:put_noindex`"
    assert {:module, KanbanWeb.BlogFeedXML} = Code.ensure_loaded(KanbanWeb.BlogFeedXML)

    [covered, missing] = "Not supported yet" |> section() |> String.split("It does not have:")
    assert covered =~ "an RSS feed"
    refute missing =~ ~r/feed/i
  end

  test "Adding an author documents the about field, the author page and the https rule (W2960)" do
    authors = section("Adding an author")

    assert authors =~ "`about`"
    assert authors =~ "`/blog/authors/<id>`"
    assert authors =~ "`https://`"
    assert authors =~ "`javascript:`"
    assert authors =~ "`priv/static/images/blog/authors/`"
    assert authors =~ "`rel=\"me noopener\"`"
    assert authors =~ "sends no noindex"
    assert authors =~ "listed in the sitemap"
    assert authors =~ "Never add an email address"

    assert {:module, KanbanWeb.Blog.Authors.Check} =
             Code.ensure_loaded(KanbanWeb.Blog.Authors.Check)

    assert authors =~ "`KanbanWeb.Blog.Authors.Check`"
  end
end
