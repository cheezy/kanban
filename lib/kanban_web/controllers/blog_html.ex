defmodule KanbanWeb.BlogHTML do
  @moduledoc """
  Templates for `KanbanWeb.BlogController` (W2951). See the `blog_html`
  directory.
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
