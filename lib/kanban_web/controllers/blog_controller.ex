defmodule KanbanWeb.BlogController do
  @moduledoc """
  Serves the blog experiment (W2951): `/blog` lists the posts and
  `/blog/:slug` renders one, under the marketing layout. The index pages five
  posts at a time through `?page=N` (W2956); a page that is not a positive
  integer, or is past the last one, answers 404 rather than redirecting.
  `?tag=NAME` (W2957) lists only the posts carrying that tag, compared
  case-insensitively and paged the same way; a tag no published post carries
  answers 404, so the value only ever selects from `KanbanWeb.Blog.tags/0`.
  `?q=WORDS` (W2958) lists only the posts containing every word, through
  `KanbanWeb.Blog.search/2`, within the tag when there is one and paged the
  same way. A blank or malformed query is the normal index, an over-long one
  is truncated, and a query nothing matches still answers 200.

  `/blog/authors/:id` (W2960) is an author's page: their photo, bio, about
  text and profile links, and their posts newest first, paged like the index.
  An id is only ever looked up with `KanbanWeb.Blog.author/1`, and an unknown
  one answers 404.

  Every page answers 404 unless the `:blog` feature flag is on for the visitor's
  current scope, so the experiment cannot be found by guessing the URL; a
  signed-out visitor follows the everyone gate. Every post comes from the
  compile-time catalog in `KanbanWeb.Blog`, so nothing is read from disk or
  the database per request, and a slug is only ever looked up with
  `KanbanWeb.Blog.fetch/1`.

  A post page is the one page whose Content Security Policy has a
  `frame-src` (W2953): it allows `https://www.youtube-nocookie.com`, so a
  click-to-load YouTube placeholder can become the player's iframe. The
  index, the 404 and every other page keep the default policy.

  `/blog/feed.xml` (W2959) is the RSS 2.0 feed of every published post, built
  by `KanbanWeb.BlogFeedXML`, behind the same flag. It is routed outside the
  `:browser` pipeline, whose `accepts ["html"]` would refuse a feed reader's
  `Accept: application/rss+xml`, but it still fetches the session and the
  current scope, so the flag is checked for the same visitor as the pages.
  The index and post pages advertise it with a `rel="alternate"` link.
  """
  use KanbanWeb, :controller

  alias Kanban.FeatureFlags
  alias KanbanWeb.Blog
  alias KanbanWeb.BlogFeedXML
  alias KanbanWeb.Plugs.CspNonce

  @youtube_origin "https://www.youtube-nocookie.com"

  plug :require_blog_flag

  plug :put_root_layout,
       [html: {KanbanWeb.Layouts, :marketing}] when action in [:index, :show, :author]

  def index(conn, params) do
    query = Blog.search_query(params["q"])

    with {:ok, tag} <- index_tag(params["tag"]),
         {:ok, pagination} <- index_page(params["page"], tag, query) do
      render_index(conn, pagination, tag, query)
    else
      :error -> not_found(conn)
    end
  end

  @doc """
  The RSS 2.0 feed of every published post, newest first.
  """
  @spec feed(Plug.Conn.t(), map()) :: Plug.Conn.t()
  # The body is XML built by BlogFeedXML, which escapes every value.
  # sobelow_skip ["XSS.SendResp"]
  def feed(conn, _params) do
    conn
    |> put_resp_content_type("application/rss+xml")
    |> send_resp(:ok, BlogFeedXML.rss(Blog.posts()))
  end

  def show(conn, %{"slug" => slug}) do
    case Blog.fetch(slug) do
      {:ok, post} ->
        {:ok, author} = Blog.author(post.author)

        conn
        |> CspNonce.put_policy(frame_src: [@youtube_origin])
        |> render(:show,
          post: post,
          author: author,
          page_title: post.title,
          meta_description: post.description,
          feed_path: ~p"/blog/feed.xml",
          feed_type: "application/rss+xml",
          feed_title: gettext("Stride blog")
        )

      :error ->
        not_found(conn)
    end
  end

  def author(conn, %{"id" => id} = params) do
    with {:ok, author} <- Blog.author(id),
         {:ok, pagination} <- author.id |> Blog.posts_by_author() |> page_of(params["page"]) do
      render_author(conn, author, pagination)
    else
      :error -> not_found(conn)
    end
  end

  defp render_author(conn, author, pagination) do
    render(conn, :author,
      author: author,
      posts: pagination.entries,
      pagination: pagination,
      page_title: author_title(author, pagination.page),
      meta_description: author.bio,
      feed_path: ~p"/blog/feed.xml",
      feed_type: "application/rss+xml",
      feed_title: gettext("Stride blog")
    )
  end

  # The index's ?tag (W2957): absent or empty is no filter; otherwise it must
  # name a compiled tag, case-insensitively, so an unknown tag or a list such
  # as ?tag[]=AI is :error and the value is never used beyond the lookup.
  defp index_tag(nil), do: {:ok, nil}
  defp index_tag(""), do: {:ok, nil}
  defp index_tag(name), do: Blog.fetch_tag(name)

  # The requested page of the index, of one tag's posts, or of a search's
  # results, or :error for an invalid page or one past the last.
  defp index_page(param, tag, query), do: tag |> index_posts(query) |> page_of(param)

  # The page of `posts` that ?page names, or :error for an invalid page or
  # one past the last.
  defp page_of(posts, param) do
    with {:ok, number} <- parse_page(param),
         %{page: page, total_pages: total} = pagination when page <= total <-
           Blog.paginate(posts, number) do
      {:ok, pagination}
    else
      _invalid_or_past_the_end -> :error
    end
  end

  defp render_index(conn, pagination, tag, query) do
    render(conn, :index,
      posts: pagination.entries,
      pagination: pagination,
      tag: tag,
      tags: Blog.tags(),
      query: query,
      search_form: Phoenix.Component.to_form(%{"q" => query}),
      page_title: index_title(pagination.page, tag, query),
      meta_description: index_description(tag),
      feed_path: ~p"/blog/feed.xml",
      feed_type: "application/rss+xml",
      feed_title: gettext("Stride blog")
    )
  end

  defp index_posts(nil, nil), do: Blog.posts()
  defp index_posts(%{name: name}, nil), do: Blog.posts_by_tag(name)
  defp index_posts(tag, query), do: Blog.search(query, tag && tag.name)

  # The index's ?page: absent is page 1; otherwise the whole value must be a
  # positive integer. "0", "-1", "abc", "2x", " 2" and a list such as
  # ?page[]=2 are all :error, so a crafted value can never raise.
  defp parse_page(nil), do: {:ok, 1}

  defp parse_page(value) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} when number > 0 -> {:ok, number}
      _other -> :error
    end
  end

  defp parse_page(_value), do: :error

  # Page 2 and later name their page, a tag's pages name the tag and a
  # search names its query, so browser tabs can be told apart.
  defp index_title(page, tag, nil), do: index_title(page, tag)

  defp index_title(page, tag, query),
    do: gettext("Search: %{query} · %{title}", query: query, title: index_title(page, tag))

  defp index_title(1, nil), do: gettext("Stride blog")
  defp index_title(page, nil), do: gettext("Stride blog · Page %{page}", page: page)

  defp index_title(1, %{name: name}),
    do: gettext("Stride blog · Posts tagged %{tag}", tag: name)

  defp index_title(page, %{name: name}),
    do: gettext("Stride blog · Posts tagged %{tag} · Page %{page}", tag: name, page: page)

  defp author_title(%{name: name}, 1), do: gettext("%{name} · Stride blog", name: name)

  defp author_title(%{name: name}, page),
    do: gettext("%{name} · Stride blog · Page %{page}", name: name, page: page)

  defp index_description(nil),
    do:
      gettext(
        "Posts from the Stride team on AI coding agents, software delivery and what it costs to build with AI."
      )

  defp index_description(%{name: name}),
    do: gettext("Posts from the Stride team tagged %{tag}.", tag: name)

  # Answers 404 rather than redirecting when the flag is off, so the URL
  # reveals nothing about the experiment.
  defp require_blog_flag(conn, _opts) do
    if FeatureFlags.enabled?(conn.assigns[:current_scope], :blog) do
      conn
    else
      conn |> flag_off_not_found(action_name(conn)) |> halt()
    end
  end

  # The feed's pipeline is :seo, whose CSP blocks the ErrorHTML page's
  # stylesheet and scripts, so the feed answers a bare 404 instead.
  defp flag_off_not_found(conn, :feed) do
    conn
    |> delete_resp_header("x-robots-tag")
    |> put_resp_content_type("text/plain")
    |> send_resp(:not_found, "Not Found")
  end

  defp flag_off_not_found(conn, _action), do: not_found(conn)

  # ErrorHTML renders a whole document, so the marketing root layout is
  # switched off for it. The scope's :put_noindex header is dropped so the
  # 404 matches every other public 404 and does not reveal the hidden blog.
  defp not_found(conn) do
    conn
    |> delete_resp_header("x-robots-tag")
    |> put_status(:not_found)
    |> put_root_layout(false)
    |> put_view(html: KanbanWeb.ErrorHTML)
    |> render(:"404")
  end
end
