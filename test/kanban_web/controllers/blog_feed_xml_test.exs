defmodule KanbanWeb.BlogFeedXMLTest do
  @moduledoc """
  The RSS 2.0 builder behind /blog/feed.xml (W2959).
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.Blog
  alias KanbanWeb.BlogFeedXML

  @base KanbanWeb.Endpoint.url()

  defp post(overrides) do
    Map.merge(
      %{
        slug: "a-post",
        title: "A post",
        date: ~U[2026-02-05 12:39:01Z],
        tags: ["AI"],
        author: hd(Blog.posts()).author,
        description: "A description.",
        html: "<p>Body <button data-youtube>play</button></p>",
        text: "Body"
      },
      Map.new(overrides)
    )
  end

  defp parse(xml) do
    {doc, _rest} = xml |> String.to_charlist() |> :xmerl_scan.string(quiet: true)
    doc
  end

  defp xpath_text(doc, path) do
    for {:xmlText, _, _, _, value, _} <- path |> String.to_charlist() |> :xmerl_xpath.string(doc),
        do: to_string(value)
  end

  describe "rss/1 over the catalog" do
    setup do
      xml = BlogFeedXML.rss(Blog.posts())
      %{xml: xml, doc: parse(xml)}
    end

    test "the output parses with :xmerl_scan as an RSS 2.0 document", %{xml: xml, doc: doc} do
      assert xml =~ ~s(<rss version="2.0")
      assert xpath_text(doc, "/rss/channel/title/text()") == ["Stride blog"]
      assert xpath_text(doc, "/rss/channel/link/text()") == [@base <> "/blog"]
      assert xpath_text(doc, "/rss/channel/language/text()") == ["en"]

      assert xpath_text(doc, "/rss/channel/lastBuildDate/text()") ==
               [BlogFeedXML.rfc822(hd(Blog.posts()).date)]

      assert xml =~
               ~s(<atom:link href="#{@base}/blog/feed.xml" rel="self" type="application/rss+xml"/>)
    end

    test "the feed has one item per post with absolute link, guid, RFC 822 pubDate and categories",
         %{doc: doc} do
      posts = Blog.posts()
      urls = Enum.map(posts, &(@base <> "/blog/" <> &1.slug))

      assert xpath_text(doc, "/rss/channel/item/link/text()") == urls
      assert xpath_text(doc, "/rss/channel/item/guid/text()") == urls

      assert length(:xmerl_xpath.string(~c"/rss/channel/item/guid[@isPermaLink='true']", doc)) ==
               length(posts)

      assert xpath_text(doc, "/rss/channel/item/pubDate/text()") ==
               Enum.map(posts, &BlogFeedXML.rfc822(&1.date))

      assert xpath_text(doc, "/rss/channel/item/description/text()") ==
               Enum.map(posts, & &1.description)

      assert xpath_text(doc, "/rss/channel/item/category/text()") ==
               Enum.flat_map(posts, & &1.tags)

      assert xpath_text(doc, "/rss/channel/item/dc:creator/text()") ==
               Enum.map(posts, fn post ->
                 {:ok, author} = Blog.author(post.author)
                 author.name
               end)
    end

    test "never carries a post's HTML body", %{xml: xml} do
      refute xml =~ "data-youtube"
      refute xml =~ "&lt;p&gt;"
    end
  end

  describe "rss/1 edge cases" do
    test "a title containing & and < is escaped" do
      xml =
        BlogFeedXML.rss([
          post(title: "Fish & <chips>", description: ~s(Say "hi" & 'bye'), tags: ["A&B"])
        ])

      assert xml =~ "<title>Fish &amp; &lt;chips&gt;</title>"
      refute xml =~ "<chips>"
      doc = parse(xml)
      assert xpath_text(doc, "/rss/channel/item/title/text()") == ["Fish & <chips>"]
      assert xpath_text(doc, "/rss/channel/item/category/text()") == ["A&B"]
    end

    test "a post with no tags has no category elements" do
      xml = BlogFeedXML.rss([post(tags: [])])
      refute xml =~ "<category>"
    end

    test "an unknown author falls back to the id" do
      xml = BlogFeedXML.rss([post(author: "nobody-here")])
      assert xml =~ "<dc:creator>nobody-here</dc:creator>"
    end

    test "an empty list is still a well-formed channel with a fixed build date" do
      doc = BlogFeedXML.rss([]) |> parse()

      assert xpath_text(doc, "/rss/channel/lastBuildDate/text()") ==
               ["Thu, 01 Jan 1970 00:00:00 +0000"]
    end
  end

  describe "rfc822/1" do
    test "formats in UTC with English day and month names" do
      assert BlogFeedXML.rfc822(~U[2026-02-05 12:39:01Z]) == "Thu, 05 Feb 2026 12:39:01 +0000"
      assert BlogFeedXML.rfc822(~U[2025-12-28 03:04:05Z]) == "Sun, 28 Dec 2025 03:04:05 +0000"
    end

    test "shifts an offset date to UTC" do
      # 2026-02-05 07:39:01 at -05:00, held in its own offset rather than
      # normalised to UTC, so the formatter must do the shift itself.
      eastern = %DateTime{
        year: 2026,
        month: 2,
        day: 5,
        hour: 7,
        minute: 39,
        second: 1,
        microsecond: {0, 0},
        time_zone: "Etc/GMT+5",
        zone_abbr: "-05",
        utc_offset: -18_000,
        std_offset: 0
      }

      assert BlogFeedXML.rfc822(eastern) == "Thu, 05 Feb 2026 12:39:01 +0000"
    end
  end
end
