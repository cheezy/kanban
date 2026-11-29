defmodule KanbanWeb.BlogController do
  @moduledoc """
  Serves the blog experiment (W2951): `/blog` lists the posts and
  `/blog/:slug` renders one, under the marketing layout. The index pages five
  posts at a time through `?page=N` (W2956); a page that is not a positive
  integer, or is past the last one, answers 404 rather than redirecting.

  Both answer 404 unless the `:blog` feature flag is on for the visitor's
  current scope, so the experiment cannot be found by guessing the URL; a
  signed-out visitor follows the everyone gate. Every post comes from the
  compile-time catalog in `KanbanWeb.Blog`, so nothing is read from disk or
  the database per request, and a slug is only ever looked up with
  `KanbanWeb.Blog.fetch/1`.

  A post page is the one page whose Content Security Policy has a
  `frame-src` (W2953): it allows `https://www.youtube-nocookie.com`, so a
  click-to-load YouTube placeholder can become the player's iframe. The
  index, the 404 and every other page keep the default policy.
  """
  use KanbanWeb, :controller

  alias Kanban.FeatureFlags
  alias KanbanWeb.Blog
  alias KanbanWeb.Plugs.CspNonce

  @youtube_origin "https://www.youtube-nocookie.com"

  plug :require_blog_flag
  plug :put_root_layout, [html: {KanbanWeb.Layouts, :marketing}] when action in [:index, :show]

  def index(conn, params) do
    case index_page(params["page"]) do
      {:ok, pagination} ->
        render(conn, :index,
          posts: pagination.entries,
          pagination: pagination,
          page_title: index_title(pagination.page),
          meta_description:
            gettext(
              "Posts from the Stride team on AI coding agents, software delivery and what it costs to build with AI."
            )
        )

      :error ->
        not_found(conn)
    end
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
          meta_description: post.description
        )

      :error ->
        not_found(conn)
    end
  end

  # The requested page of the index, or :error for an invalid page or one past
  # the last.
  defp index_page(param) do
    with {:ok, number} <- parse_page(param),
         %{page: page, total_pages: total} = pagination when page <= total <-
           Blog.paginate(Blog.posts(), number) do
      {:ok, pagination}
    else
      _invalid_or_past_the_end -> :error
    end
  end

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

  # Page 2 and later name their page, so browser tabs can be told apart.
  defp index_title(1), do: gettext("Stride blog")
  defp index_title(page), do: gettext("Stride blog · Page %{page}", page: page)

  # Answers 404 rather than redirecting when the flag is off, so the URL
  # reveals nothing about the experiment.
  defp require_blog_flag(conn, _opts) do
    if FeatureFlags.enabled?(conn.assigns[:current_scope], :blog) do
      conn
    else
      conn |> not_found() |> halt()
    end
  end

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
