defmodule KanbanWeb.Blog do
  @moduledoc """
  The blog's posts, compiled in from `priv/blog/posts/` (W2950).

  Every markdown file in that directory is read when this module compiles
  (see `KanbanWeb.Blog.Loader`), so a malformed post, an unknown author, an
  unsafe link, a missing image or video, a link to a post that does not
  exist or an unsupported Hugo shortcode fails the build rather than reaching a page.
  Each file is an `@external_resource`, and `__mix_recompile__?/0` notices a
  post, image or video being added or removed, so the catalog never goes stale.

  `fetch/1` looks a slug up in a compile-time map and never turns its input
  into a file path. The blog is public, and `sitemap_paths/0` lists its pages
  in `/sitemap.xml`.
  """

  alias KanbanWeb.Blog.Authors
  alias KanbanWeb.Blog.Loader
  alias KanbanWeb.Blog.Search

  @type post :: Loader.post()

  @posts_dir Path.expand("../../priv/blog/posts", __DIR__)
  @images_dir Path.expand("../../priv/static/images/blog", __DIR__)
  @videos_dir Path.expand("../../priv/static/videos/blog", __DIR__)

  for file <- Loader.post_files(@posts_dir) do
    @external_resource file
  end

  @listing_hash Loader.listing_hash(@posts_dir, @images_dir, @videos_dir)
  @posts Loader.load_posts(@posts_dir)
  @by_slug Map.new(@posts, &{&1.slug, &1})
  @search_index Search.index(@posts)

  # Each tag once, keyed by its lowercased spelling: the spelling of the newest
  # post that carries it is shown, and posts spelling it differently count
  # towards the same tag (W2957).
  @tags @posts
        |> Enum.flat_map(fn post -> Enum.uniq_by(post.tags, &String.downcase/1) end)
        |> Enum.group_by(&String.downcase/1)
        |> Enum.map(fn {_key, [name | _] = spellings} ->
          %{name: name, count: length(spellings)}
        end)
        |> Enum.sort_by(&{String.downcase(&1.name), &1.name})
  @tags_by_key Map.new(@tags, &{String.downcase(&1.name), &1})

  @doc false
  def __mix_recompile__?,
    do: Loader.listing_hash(@posts_dir, @images_dir, @videos_dir) != @listing_hash

  @doc """
  Every published post, newest first. Drafts are left out.
  """
  @spec posts() :: [post()]
  def posts, do: @posts

  @doc """
  The paths `/sitemap.xml` lists for the blog: the `/blog` index, then every
  published post, then every author page. Drafts are never in `posts/0`, so
  no draft can reach the sitemap.
  """
  @spec sitemap_paths() :: [String.t()]
  def sitemap_paths do
    ["/blog" | Enum.map(@posts, &("/blog/" <> &1.slug))] ++
      Enum.map(Authors.all(), &("/blog/authors/" <> &1.id))
  end

  @doc """
  Looks a post up by slug. Any other value, including a path, is `:error`.
  """
  @spec fetch(String.t()) :: {:ok, post()} | :error
  def fetch(slug), do: Map.fetch(@by_slug, slug)

  @doc """
  The published posts carrying `tag`, compared case-insensitively, newest
  first.
  """
  @spec posts_by_tag(String.t()) :: [post()]
  def posts_by_tag(tag) do
    wanted = String.downcase(tag)
    Enum.filter(@posts, &tagged?(&1, wanted))
  end

  @doc """
  The published posts written by the author with `id` (W2960), newest first.
  An id no post names, or no author has, is `[]`.
  """
  @spec posts_by_author(String.t()) :: [post()]
  def posts_by_author(id) when is_binary(id), do: Enum.filter(@posts, &(&1.author == id))

  defp tagged?(post, wanted), do: Enum.any?(post.tags, &(String.downcase(&1) == wanted))

  @doc """
  The published posts containing every word of `query` in their title,
  description, tags or text (W2958), title matches first, then description
  or tag matches, then body-only matches, newest first within each. Case and
  accents are ignored, and the query is cut to 100 characters and 10 words
  (`search_query/1`). With `tag`, only the posts carrying it are searched. A
  blank query, or a value that is not a string, returns the posts unsearched.
  """
  @spec search(term(), String.t() | nil) :: [post()]
  def search(query, tag \\ nil) do
    entries = search_entries(tag)

    slugs =
      case search_query(query) do
        nil -> Enum.map(entries, &elem(&1, 0))
        query -> Search.run(entries, query)
      end

    Enum.map(slugs, &Map.fetch!(@by_slug, &1))
  end

  defp search_entries(nil), do: @search_index

  defp search_entries(tag) do
    wanted = String.downcase(tag)

    Enum.filter(@search_index, fn {slug, _fields} ->
      tagged?(Map.fetch!(@by_slug, slug), wanted)
    end)
  end

  @doc """
  The search query a request asked for, at most 100 characters and 10 words
  with its whitespace collapsed, or `nil` for a blank query or a value that
  is not a string. See `KanbanWeb.Blog.Search.query/1`.
  """
  @spec search_query(term()) :: String.t() | nil
  defdelegate search_query(query), to: Search, as: :query

  @typedoc "A tag and the number of published posts carrying it."
  @type tag :: %{name: String.t(), count: pos_integer()}

  @doc """
  Every tag on a published post, once each with its post count, sorted by
  name. Tags are compared case-insensitively, so `AI` and `ai` are one tag,
  shown with the spelling of the newest post that carries it. Computed at
  compile time.
  """
  @spec tags() :: [tag()]
  def tags, do: @tags

  @doc """
  Looks a tag up by name, case-insensitively, among `tags/0`. Anything else,
  including a tag no published post carries or a value that is not a string,
  is `:error`, so a request can only ever select a compiled tag.
  """
  @spec fetch_tag(term()) :: {:ok, tag()} | :error
  def fetch_tag(name) when is_binary(name), do: Map.fetch(@tags_by_key, String.downcase(name))
  def fetch_tag(_name), do: :error

  @typedoc "One page of a list, as returned by `paginate/3`."
  @type page(entry) :: %{
          entries: [entry],
          page: pos_integer(),
          total_pages: pos_integer(),
          total_entries: non_neg_integer()
        }

  @doc """
  Page `page` of `entries`, `per_page` at a time (five by default, as on
  cheezyworld.ca). Pages count from 1, and an empty list still has one page,
  with no entries, so `total_pages` is never 0.

  A page past the last one returns no entries; the caller decides whether that
  is an error by comparing `page` with `total_pages`. It is a pure function over
  any list, so a filtered list (a tag, a search) pages the same way.
  """
  @spec paginate([entry], pos_integer(), pos_integer()) :: page(entry) when entry: var
  def paginate(entries, page, per_page \\ 5)
      when is_list(entries) and is_integer(page) and page > 0 and is_integer(per_page) and
             per_page > 0 do
    total_entries = length(entries)

    %{
      entries: Enum.slice(entries, (page - 1) * per_page, per_page),
      page: page,
      total_pages: max(1, div(total_entries + per_page - 1, per_page)),
      total_entries: total_entries
    }
  end

  @doc """
  Looks an author up by id (see `KanbanWeb.Blog.Authors`).
  """
  @spec author(String.t()) :: {:ok, Authors.author()} | :error
  def author(id), do: Authors.fetch(id)
end
