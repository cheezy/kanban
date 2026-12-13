defmodule Kanban.Imports.Text.Adf.Media do
  @moduledoc false
  # Renders `media` nodes (the children of `mediaSingle` and `mediaGroup`,
  # and `mediaInline`) as the line naming the file
  # (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, Appendix B and section 14.3).
  #
  # A node is matched to an attachment by its `alt`, which is the file's name.
  # Media nodes carry no content type, so the name's extension decides between
  # `image` and `file`; with no extension, a node under `mediaSingle` is an
  # image and any other is a file.

  alias Kanban.Imports.Text.Adf.Nodes

  @image_extensions ~w(.png .jpg .jpeg .gif .webp .bmp .svg .heic .heif .tif .tiff .avif)

  @doc """
  Renders one media node. `parent` is the type of the node holding it, or
  `nil`. Returns the line and the counts, with `unmatched_media` raised for a
  node with no name to match.
  """
  @spec render(term(), String.t() | nil, map(), map()) :: {String.t(), map()}
  def render(node, parent, ctx, acc) do
    name = Nodes.string_attr(node, "alt")
    kind = kind(name, parent)

    case external_url(node) do
      nil -> resolve(kind, name, ctx.media, acc)
      url -> {external(kind, name, url), acc}
    end
  end

  defp external_url(node) do
    if Nodes.attr(node, "type") == "external", do: Nodes.string_attr(node, "url")
  end

  defp external(kind, nil, url), do: "[#{kind}](#{url})"
  defp external(kind, name, url), do: "[#{kind}: #{name}](#{url})"

  defp resolve(kind, nil, _media, acc), do: unmatched(kind, acc)
  defp resolve(kind, name, nil, acc), do: {attached(kind, name), acc}

  defp resolve(kind, name, media, acc) when is_map(media) do
    media
    |> Map.get(name)
    |> resolve_entry(kind, name, acc)
  end

  defp resolve_entry(:attached, kind, name, acc), do: {attached(kind, name), acc}

  defp resolve_entry({:link, url}, kind, name, acc) when is_binary(url),
    do: {linked(kind, name, url), acc}

  defp resolve_entry(_missing, kind, _name, acc), do: unmatched(kind, acc)

  defp attached(kind, name), do: "[#{kind}: #{name}] (attached)"

  defp linked(kind, name, url) do
    url =
      url
      |> Nodes.clean()
      |> Nodes.one_line()

    "[#{kind}: #{name}](#{url})"
  end

  defp unmatched(kind, acc), do: {"[#{kind}] (attached)", Nodes.bump(acc, :unmatched_media)}

  defp kind(nil, parent), do: kind_for_parent(parent)

  defp kind(name, parent) do
    extension =
      name
      |> Path.extname()
      |> String.downcase()

    cond do
      extension in @image_extensions -> "image"
      extension != "" -> "file"
      true -> kind_for_parent(parent)
    end
  end

  defp kind_for_parent("mediaSingle"), do: "image"
  defp kind_for_parent(_parent), do: "file"
end
