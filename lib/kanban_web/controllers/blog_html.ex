defmodule KanbanWeb.BlogHTML do
  @moduledoc """
  Templates for `KanbanWeb.BlogController` (W2951): the index, a post and an
  author's page (W2960). See the `blog_html` directory.
  """
  use KanbanWeb, :html

  import KanbanWeb.SeoComponents, only: [structured_data: 1]

  alias KanbanWeb.Blog
  alias KanbanWeb.SeoComponents

  embed_templates "blog_html/*"

  @doc """
  The author of `post`. `KanbanWeb.Blog` fails the build on a post whose
  author is unknown, so every published post has one.
  """
  @spec post_author(Blog.post()) :: KanbanWeb.Blog.Authors.author()
  def post_author(post) do
    {:ok, author} = Blog.author(post.author)
    author
  end

  @doc """
  The path of `author`'s page, `/blog/authors/ID` (W2960).
  """
  @spec author_path(KanbanWeb.Blog.Authors.author()) :: String.t()
  def author_path(%{id: id}), do: ~p"/blog/authors/#{id}"

  @doc """
  The path of page `page` of `author`'s posts: the plain author path for the
  first page and `?page=N` after it.
  """
  @spec author_page_path(KanbanWeb.Blog.Authors.author(), pos_integer()) :: String.t()
  def author_page_path(author, 1), do: author_path(author)
  def author_page_path(%{id: id}, page), do: ~p"/blog/authors/#{id}?#{[page: page]}"

  @doc """
  The rendered `about` text of `author`, safe to output. It was rendered at
  compile time from committed markdown by `KanbanWeb.Blog.Renderer`, with raw
  HTML escaped and every link and image checked, so it is rendered raw.
  """
  @spec author_about(KanbanWeb.Blog.Authors.author()) :: Phoenix.HTML.safe()
  def author_about(%{about_html: html}) when is_binary(html), do: Phoenix.HTML.raw(html)

  @doc """
  The schema.org `Person` an author's page renders as JSON-LD: the name, the
  bio, the photo's absolute URL, the profile links as `sameAs` and the page's
  canonical URL. Every value comes from the compile-time author list.
  """
  @spec author_structured_data(KanbanWeb.Blog.Authors.author()) :: map()
  def author_structured_data(author) do
    %{
      "@context" => "https://schema.org",
      "@type" => "Person",
      "name" => author.name,
      "description" => author.bio,
      "image" => SeoComponents.canonical_url(author.avatar),
      "sameAs" => Enum.map(author.links, & &1.url),
      "url" => author |> author_path() |> SeoComponents.canonical_url()
    }
  end

  @doc """
  The path of index page `page`: plain `/blog` for the first page and
  `/blog?page=N` after it. `params` are further query parameters to carry
  along as a keyword list (a tag or a search, say); the page is added to them,
  and `~p` encodes every value.
  """
  @spec index_page_path(pos_integer(), keyword()) :: String.t()
  def index_page_path(page, params \\ [])
  def index_page_path(1, []), do: ~p"/blog"
  def index_page_path(1, params), do: ~p"/blog?#{params}"
  def index_page_path(page, params), do: ~p"/blog?#{params ++ [page: page]}"

  @doc """
  The query parameters that keep the index's active tag (W2957) on the links
  between its pages: none without a tag, else `[tag: name]`.
  """
  @spec tag_params(Blog.tag() | nil) :: keyword()
  def tag_params(nil), do: []
  def tag_params(%{name: name}), do: [tag: name]

  @doc """
  The query parameters that keep the index's active tag and search (W2958) on
  the links between its pages: the tag's, then `[q: query]` when searching.
  """
  @spec index_params(Blog.tag() | nil, String.t() | nil) :: keyword()
  def index_params(tag, nil), do: tag_params(tag)
  def index_params(tag, query), do: tag_params(tag) ++ [q: query]

  @doc """
  The path of the first index page for tag `name`, `/blog?tag=NAME`, with the
  name encoded by `~p`.
  """
  @spec tag_path(String.t()) :: String.t()
  def tag_path(name), do: index_page_path(1, tag: name)

  @doc """
  Whether `name` is the index's active tag, compared case-insensitively.
  """
  @spec active_tag?(Blog.tag() | nil, String.t()) :: boolean()
  def active_tag?(nil, _name), do: false
  def active_tag?(%{name: active}, name), do: String.downcase(active) == String.downcase(name)

  @doc """
  The rendered body of `post`, safe to output, with the label markers of its
  YouTube and video snippets (see `KanbanWeb.Blog.Shortcodes`) filled with
  text translated into the current locale. The post HTML was rendered at
  compile time from committed markdown with raw HTML escaped, every link and
  image checked, so it is rendered raw; each label is HTML-escaped.
  """
  @spec post_body(Blog.post()) :: Phoenix.HTML.safe()
  def post_body(post) do
    ~r/<stride-t:([a-z-]+)>/
    |> Regex.replace(post.html, fn _marker, key -> key |> label() |> escape() end)
    |> Phoenix.HTML.raw()
  end

  @doc """
  The translated text for a label marker key.
  """
  @spec label(String.t()) :: String.t()
  def label("locale"), do: Gettext.get_locale(KanbanWeb.Gettext)
  def label("play-video"), do: gettext("Play video")
  def label("youtube-note"), do: gettext("Loads from YouTube when you press play")
  def label("youtube-title"), do: gettext("YouTube video player")
  def label("video-fallback"), do: gettext("Download the video")

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  @doc """
  The schema.org `BlogPosting` a post page renders as JSON-LD: the headline,
  the description, the ISO 8601 publication date, the author's name and the
  post's canonical URL. Every value comes from the compile-time post catalog,
  never from request data.
  """
  @spec post_structured_data(Blog.post(), KanbanWeb.Blog.Authors.author()) :: map()
  def post_structured_data(post, author) do
    %{
      "@context" => "https://schema.org",
      "@type" => "BlogPosting",
      "headline" => post.title,
      "description" => post.description,
      "datePublished" => DateTime.to_iso8601(post.date),
      "author" => %{"@type" => "Person", "name" => author.name},
      "url" => SeoComponents.canonical_url("/blog/" <> post.slug),
      "inLanguage" => "en"
    }
  end
end
