defmodule KanbanWeb.Blog.Loader do
  @moduledoc """
  Loads the blog posts from a directory of markdown files (W2950).

  `KanbanWeb.Blog` calls `load_posts/2` at compile time; it lives in its own
  module because a module cannot call its own functions while it is being
  compiled, and so that tests can load a temporary directory.

  Each file is parsed with `KanbanWeb.Blog.FrontMatter`, its author is looked
  up in `KanbanWeb.Blog.Authors`, and its body is rendered with
  `KanbanWeb.Blog.Renderer`. Slugs must be unique across every file,
  drafts included, and every `/post/` link the renderer rewrote to
  `/blog/<slug>` must name one of them (W2953): the renderer sees one post
  at a time, so this check runs here once every post is loaded. Drafts are
  then left out and the rest are sorted newest first. Every problem raises
  `ArgumentError` naming the file.
  """

  alias KanbanWeb.Blog.Authors
  alias KanbanWeb.Blog.FrontMatter
  alias KanbanWeb.Blog.Renderer

  @type post :: %{
          slug: String.t(),
          title: String.t(),
          date: DateTime.t(),
          tags: [String.t()],
          author: String.t(),
          description: String.t(),
          html: String.t()
        }

  @doc """
  The markdown files in `dir`, sorted by name. A missing directory has none.
  """
  @spec post_files(Path.t()) :: [Path.t()]
  def post_files(dir), do: dir |> Path.join("*.md") |> Path.wildcard() |> Enum.sort()

  @doc """
  Loads every post in `dir`, leaving out drafts, newest first.

  `opts` is passed on to `KanbanWeb.Blog.Renderer.render!/3`.
  """
  @spec load_posts(Path.t(), keyword()) :: [post()]
  def load_posts(dir, opts \\ []) do
    dir
    |> post_files()
    |> Enum.map(&load_post!(&1, opts))
    |> check_unique_slugs!()
    |> check_internal_links!()
    |> Enum.reject(& &1.draft)
    |> Enum.map(&Map.drop(&1, [:draft, :path]))
    |> Enum.sort_by(& &1.date, {:desc, DateTime})
  end

  @doc """
  A fingerprint of the post files, images and videos on disk, so
  `KanbanWeb.Blog` recompiles when one is added or removed.
  """
  @spec listing_hash(Path.t(), Path.t(), Path.t()) :: integer()
  def listing_hash(posts_dir, images_dir, videos_dir) do
    :erlang.phash2({post_files(posts_dir), listing(images_dir), listing(videos_dir)})
  end

  defp listing(dir), do: dir |> Path.join("**") |> Path.wildcard() |> Enum.sort()

  # The path comes from a listing of the posts directory, never a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp load_post!(file, opts) do
    path = Path.relative_to_cwd(file)

    contents = File.read!(file)
    {fields, body} = FrontMatter.parse!(contents, path)
    # The body is the end of the file, so this many lines precede it.
    line_offset = newlines(contents) - newlines(body)

    if Authors.fetch(fields.author) == :error do
      raise ArgumentError, "#{path}: unknown author \"#{fields.author}\""
    end

    fields
    |> Map.put(:html, Renderer.render!(body, path, Keyword.put(opts, :line_offset, line_offset)))
    |> Map.put(:path, path)
  end

  # Drafts are checked too, so publishing a draft can never collide with a
  # live post's URL. The error names every file that uses the slug.
  defp check_unique_slugs!(posts) do
    posts
    |> Enum.group_by(& &1.slug, & &1.path)
    |> Enum.sort()
    |> Enum.find(fn {_slug, paths} -> length(paths) > 1 end)
    |> case do
      nil ->
        posts

      {slug, paths} ->
        raise ArgumentError,
              "two posts share the slug \"#{slug}\": #{Enum.join(Enum.sort(paths), ", ")}"
    end
  end

  # Only the renderer's /post/ rewrite produces an href="/blog/<slug>": a
  # relative link in a post body raises, and raw HTML is escaped. Drafts
  # count as targets, so a link to a post due soon still builds.
  defp check_internal_links!(posts) do
    slugs = MapSet.new(posts, & &1.slug)
    Enum.each(posts, &check_post_links!(&1, slugs))
    check_unmigrated!(slugs)
    posts
  end

  defp check_post_links!(post, slugs) do
    for [_, slug] <- Regex.scan(~r{href="/blog/([a-z0-9-]+)"}, post.html),
        not MapSet.member?(slugs, slug) do
      raise ArgumentError, "#{post.path}: links to /blog/#{slug} but no post has that slug"
    end
  end

  # The temporary allow-list in the renderer cannot outlive the migration of
  # a post it names.
  defp check_unmigrated!(slugs) do
    for slug <- Renderer.unmigrated_posts(), MapSet.member?(slugs, slug) do
      raise ArgumentError,
            "the post \"#{slug}\" is migrated now; remove it from @unmigrated_posts in KanbanWeb.Blog.Renderer"
    end
  end

  defp newlines(text), do: text |> :binary.matches("\n") |> length()
end
