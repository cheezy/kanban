defmodule KanbanWeb.Blog.Authors.Check do
  @moduledoc """
  The compile-time checks on the author entries in `KanbanWeb.Blog.Authors`
  (W2960). `KanbanWeb.Blog.Authors` calls `build!/2` on its own list when it
  compiles, so an unsafe entry fails the build rather than reaching a page.

  Every link must be an absolute `https://` URL, so an entry cannot point a
  reader at an `http:` or `javascript:` URL. Every avatar must be a file under
  `/images/blog/authors/` that exists in `priv/static/images/blog/authors`, so
  no author page loads a third-party image. The optional `about` text is
  markdown rendered by `KanbanWeb.Blog.Renderer`, the same escaping, link- and
  image-checking renderer as the posts.
  """

  alias KanbanWeb.Blog.Renderer

  @avatar_path ~r{\A/images/blog/authors/[A-Za-z0-9_-]+\.(jpg|jpeg|png|webp)\z}

  @doc """
  Validates `authors`, then adds each one's `about_html`: `nil` without an
  `about`, else the `about` markdown rendered to HTML. Raises
  `ArgumentError` naming the author for any invalid entry.
  """
  @spec build!([map()], Path.t()) :: [map()]
  def build!(authors, avatar_root) do
    authors
    |> validate!(avatar_root)
    |> Enum.map(&Map.put(&1, :about_html, about_html(&1)))
  end

  @doc """
  Raises `ArgumentError` unless every author in `authors` has only `https://`
  links with a host and a label, an avatar under `/images/blog/authors/`
  that exists in `avatar_root`, and an `about` that is absent or a string.
  Returns `authors`.
  """
  @spec validate!([map()], Path.t()) :: [map()]
  def validate!(authors, avatar_root) do
    Enum.each(authors, fn author ->
      Enum.each(author.links, &check_link!(author.id, &1))
      check_avatar!(author.id, author.avatar, avatar_root)
      check_about!(author.id, Map.get(author, :about))
    end)

    authors
  end

  defp check_link!(id, %{label: label, url: url}) when is_binary(label) and is_binary(url) do
    if String.trim(label) == "" do
      raise ArgumentError, "author #{id}: a link has a blank label"
    end

    case URI.parse(url) do
      %URI{scheme: "https", host: host} when is_binary(host) and host != "" -> :ok
      _other -> raise ArgumentError, "author #{id}: link #{inspect(url)} is not an https URL"
    end
  end

  defp check_link!(id, link),
    do: raise(ArgumentError, "author #{id}: malformed link #{inspect(link)}")

  defp check_avatar!(id, avatar, avatar_root) when is_binary(avatar) do
    unless Regex.match?(@avatar_path, avatar) do
      raise ArgumentError,
            "author #{id}: avatar #{inspect(avatar)} must be a file under /images/blog/authors/"
    end

    unless avatar_root |> Path.join(Path.basename(avatar)) |> File.regular?() do
      raise ArgumentError,
            "author #{id}: avatar #{inspect(avatar)} is missing from priv/static/images/blog/authors"
    end

    :ok
  end

  defp check_avatar!(id, _avatar, _avatar_root),
    do: raise(ArgumentError, "author #{id}: missing avatar")

  defp check_about!(_id, nil), do: :ok
  defp check_about!(_id, about) when is_binary(about), do: :ok

  defp check_about!(id, _about),
    do: raise(ArgumentError, "author #{id}: about must be markdown text")

  defp about_html(%{about: about, id: id}) when is_binary(about),
    do: Renderer.render!(about, "authors/#{id}")

  defp about_html(_author), do: nil
end
