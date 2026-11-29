defmodule KanbanWeb.BlogFeedXML do
  @moduledoc """
  Builds the RSS 2.0 feed of the blog experiment at `/blog/feed.xml` (W2959),
  which `KanbanWeb.BlogController` serves behind the `:blog` flag.

  The channel links to `/blog` and has one item per published post, newest
  first, from `KanbanWeb.Blog.posts/0`. Each item carries the post's title,
  its absolute `/blog/<slug>` URL as both `link` and a permalink `guid`, an
  RFC 822 `pubDate` in UTC, the post's front-matter description (never its
  HTML body, so the feed never carries the click-to-load video markup), one
  `category` per tag and a `dc:creator` with the author's name.

  Every value is XML-escaped, so no title, description, tag or author name can
  add markup to the feed. Every URL is absolute, built by
  `KanbanWeb.SeoComponents.canonical_url/1` from the endpoint URL, never from
  the request's Host header.

  The channel's title and description are English, not translated: the posts
  are written in English and the channel says `language` `en`, whatever the
  language of the visitor who fetched it.
  """

  alias KanbanWeb.Blog
  alias KanbanWeb.SeoComponents

  # RSS 2.0 dates are RFC 822, whose day and month names are English whatever
  # the visitor's language, so they are spelled out here rather than formatted
  # through a locale-aware formatter.
  @days ~w(Mon Tue Wed Thu Fri Sat Sun)
  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)

  # An empty channel still needs a lastBuildDate; a fixed one keeps it the
  # same on every request.
  @empty_build_date ~U[1970-01-01 00:00:00Z]

  @doc """
  Renders the feed for `posts`, as `KanbanWeb.Blog.posts/0` returns them,
  newest first.
  """
  @spec rss([Blog.post()]) :: String.t()
  def rss(posts) when is_list(posts) do
    IO.iodata_to_binary([
      ~s(<?xml version="1.0" encoding="UTF-8"?>\n),
      ~s(<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" ),
      ~s(xmlns:dc="http://purl.org/dc/elements/1.1/">\n),
      "  <channel>\n",
      channel_head(posts),
      Enum.map(posts, &item/1),
      "  </channel>\n",
      "</rss>\n"
    ])
  end

  @doc """
  Formats `datetime` as an RFC 822 date in UTC, as RSS 2.0 requires, for
  example `Thu, 05 Feb 2026 12:39:01 +0000`.
  """
  @spec rfc822(DateTime.t()) :: String.t()
  def rfc822(%DateTime{} = datetime) do
    utc = DateTime.shift_zone!(datetime, "Etc/UTC")
    day = Enum.at(@days, Date.day_of_week(utc) - 1)
    month = Enum.at(@months, utc.month - 1)

    "#{day}, #{pad(utc.day)} #{month} #{utc.year} " <>
      "#{pad(utc.hour)}:#{pad(utc.minute)}:#{pad(utc.second)} +0000"
  end

  defp channel_head(posts) do
    [
      element("title", "Stride blog", "    "),
      element("link", SeoComponents.canonical_url("/blog"), "    "),
      element(
        "description",
        "Posts from the Stride team on AI coding agents, software delivery and what it costs to build with AI.",
        "    "
      ),
      element("language", "en", "    "),
      element("lastBuildDate", rfc822(build_date(posts)), "    "),
      ~s(    <atom:link href="),
      escape(SeoComponents.canonical_url("/blog/feed.xml")),
      ~s(" rel="self" type="application/rss+xml"/>\n)
    ]
  end

  defp item(post) do
    url = SeoComponents.canonical_url("/blog/" <> post.slug)

    [
      "    <item>\n",
      element("title", post.title),
      element("link", url),
      ~s(      <guid isPermaLink="true">),
      escape(url),
      "</guid>\n",
      element("pubDate", rfc822(post.date)),
      element("description", post.description),
      Enum.map(post.tags, &element("category", &1)),
      element("dc:creator", author_name(post.author)),
      "    </item>\n"
    ]
  end

  defp build_date([]), do: @empty_build_date
  defp build_date([newest | _older]), do: newest.date

  # Every post's author is checked at compile time, so the lookup only falls
  # back to the id for a post built outside the catalog.
  defp author_name(id) do
    case Blog.author(id) do
      {:ok, author} -> author.name
      :error -> id
    end
  end

  defp pad(number), do: number |> Integer.to_string() |> String.pad_leading(2, "0")

  defp element(name, value, indent \\ "      "),
    do: [indent, "<", name, ">", escape(value), "</", name, ">\n"]

  # Plug.HTML escapes & < > " and ', which covers every character XML
  # reserves in text and attribute values.
  defp escape(value), do: Plug.HTML.html_escape(value)
end
