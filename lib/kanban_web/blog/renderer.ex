defmodule KanbanWeb.Blog.Renderer do
  @moduledoc """
  Renders one blog post's markdown body to HTML (W2950).

  The options match `KanbanWeb.Docs.Renderer`: raw HTML is escaped
  (`render: [escape: true]`, never `unsafe: true`), tables, autolinks and
  strikethrough are on, and every heading gets an id. That renderer is not
  reused, because it requires a level-one heading and rewrites links against
  the docs allow-list; a post's title comes from its front matter instead.

  Every link and image is checked while the document is walked, and anything
  unsafe raises `ArgumentError` naming the post, so a bad post fails the
  build:

    * A link must be `http`, `https` or `mailto`. A site-relative link to
      another Hugo post (`/post/<name>` or `/post/<name>/`) is rewritten to
      `/blog/<slug>`, where the slug is `<name>` with underscores turned into
      hyphens (W2953); `KanbanWeb.Blog.Loader` then fails the build if no
      post has that slug. A post not migrated yet is listed in
      `unmigrated_posts/0` and still links to cheezyworld.ca. Anything else
      (`javascript:`, `data:`, a relative path) raises.
    * An image must be `/img/<file>`, which is rewritten to
      `/images/blog/<file>`, and `<file>` must exist under
      `priv/static/images/blog/` and the image must have alt text. Any other
      source (an external URL, a `data:` URI) raises: the blog serves images
      only from the site itself, so a post can never load third-party
      content or need the Content Security Policy widened.

  Every image is lazy-loaded (`loading="lazy"`, W2951), so a long post does
  not fetch images the reader never scrolls to.

  W2953 adds the Hugo constructs the migrated posts use:

    * The `youtube` and `video` shortcodes (see `KanbanWeb.Blog.Shortcodes`),
      each alone on its own line. Any other `{{< ... >}}` or `{{% ... %}}`
      outside code raises naming the file and line, so nothing Hugo-specific
      reaches a page as text.
    * A code fence's Hugo attributes (```` ```elixir {linenos=inline} ````)
      are dropped, so the block renders as plain code of its language.

  Raw HTML stays escaped, so a shortcode becomes a reserved placeholder
  paragraph while the document is walked and its HTML is put in its place
  after rendering; a post containing the placeholder text itself raises.
  """

  @options [
    extension: [table: true, autolink: true, strikethrough: true, header_id_prefix: ""],
    render: [escape: true]
  ]

  @image_root Path.expand("../../../priv/static/images/blog", __DIR__)
  @video_root Path.expand("../../../priv/static/videos/blog", __DIR__)
  @hugo_site "https://cheezyworld.ca"
  @link_schemes ~w(http https mailto)
  @embed "STRIDE-BLOG-EMBED-"

  # TEMPORARY (W2953): posts the two current posts link to that are not
  # migrated yet, so those links still point at cheezyworld.ca. The second
  # migration task removes this list once every post is here, and
  # KanbanWeb.Blog.Loader fails the build when a listed post is loaded.
  @unmigrated_posts ~w(adopting-ai-driven-development)

  @doc """
  The MDEx options every post is parsed and rendered with.
  """
  @spec options() :: keyword()
  def options, do: @options

  @doc """
  The slugs of posts not migrated yet, whose `/post/` links still go to
  cheezyworld.ca. Temporary: the second migration task empties it.
  """
  @spec unmigrated_posts() :: [String.t()]
  def unmigrated_posts, do: @unmigrated_posts

  @doc """
  Renders `markdown`, the body of the post at `path`, to HTML.

  Options:

    * `:image_root` - the directory images are checked against; defaults to
      `priv/static/images/blog`
    * `:video_root` - the directory videos are checked against; defaults to
      `priv/static/videos/blog`
    * `:line_offset` - the number of lines before `markdown` in its file (the
      front matter), so errors name the file's own line numbers; defaults
      to 0
  """
  @spec render!(String.t(), String.t(), keyword()) :: String.t()
  def render!(markdown, path, opts \\ []) do
    ctx = context(markdown, path, opts)

    {doc, embeds} =
      markdown
      |> MDEx.parse_document!(@options)
      |> MDEx.traverse_and_update([], &embed_node(&1, &2, ctx))

    doc
    |> MDEx.traverse_and_update(&check_node(&1, ctx))
    |> MDEx.to_html!(@options)
    |> lazy_images()
    |> insert_embeds!(embeds, path)
  end

  defp context(markdown, path, opts) do
    if String.contains?(markdown, @embed) do
      raise ArgumentError, "#{path}: contains the reserved text #{@embed}"
    end

    %{
      path: path,
      image_root: Keyword.get(opts, :image_root, @image_root),
      video_root: Keyword.get(opts, :video_root, @video_root),
      line_offset: Keyword.get(opts, :line_offset, 0),
      lines: String.split(markdown, ~r/\r?\n/)
    }
  end

  # Raw HTML is escaped (render: [escape: true]), so a literal `<img ` in a
  # post body comes out as `&lt;img` and only the image nodes checked by
  # check_node/2 render as a real `<img ` tag here.
  defp lazy_images(html), do: String.replace(html, "<img ", ~s(<img loading="lazy" ))

  # A paragraph that is a whole top-level line holding a supported shortcode
  # becomes a placeholder paragraph. The shortcode is read from the raw line,
  # because markdown would turn `_x_` in an id into emphasis.
  defp embed_node(
         %MDEx.Paragraph{sourcepos: %MDEx.Sourcepos{start: {line, 1}, end: {line, _}}} = node,
         embeds,
         ctx
       ) do
    case ctx |> raw_line(line) |> KanbanWeb.Blog.Shortcodes.parse!(location(ctx, line)) do
      :none ->
        {node, embeds}

      shortcode ->
        check_video!(shortcode, ctx, line)
        n = length(embeds)

        {%MDEx.Paragraph{nodes: [%MDEx.Text{literal: "#{@embed}#{n}"}]},
         [{n, shortcode} | embeds]}
    end
  end

  defp embed_node(node, embeds, _ctx), do: {node, embeds}

  defp check_video!({:video, file}, ctx, line) do
    # The file name matched a strict pattern with no directory part.
    unless ctx.video_root |> Path.join(file) |> File.regular?() do
      raise ArgumentError,
            "#{location(ctx, line)}: video \"/img/#{file}\" is missing from priv/static/videos/blog/"
    end
  end

  defp check_video!(_shortcode, _ctx, _line), do: :ok

  defp insert_embeds!(html, embeds, path) do
    Enum.reduce(embeds, html, fn {n, shortcode}, html ->
      placeholder = "<p>#{@embed}#{n}</p>"

      unless String.contains?(html, placeholder) do
        raise ArgumentError, "#{path}: could not place shortcode #{n + 1}"
      end

      String.replace(html, placeholder, KanbanWeb.Blog.Shortcodes.snippet(shortcode))
    end)
  end

  defp check_node(%MDEx.Link{url: url} = link, ctx),
    do: %{link | url: link_url!(url, ctx.path)}

  defp check_node(%MDEx.Image{url: url} = image, ctx),
    do: %{image | url: image_url!(image, url, ctx.path, ctx.image_root)}

  # Hugo attributes such as `{linenos=inline hl_lines=[8]}` are dropped.
  defp check_node(%MDEx.CodeBlock{info: info} = block, _ctx) when is_binary(info),
    do: %{block | info: info |> String.split("{", parts: 2) |> hd() |> String.trim()}

  defp check_node(%MDEx.HtmlBlock{literal: literal} = node, ctx),
    do: check_shortcodes!(node, literal, ctx)

  defp check_node(%type{} = node, ctx)
       when type in [MDEx.Paragraph, MDEx.Heading, MDEx.TableCell],
       do: check_shortcodes!(node, inline_source(node), ctx)

  defp check_node(node, _ctx), do: node

  # Every supported shortcode was replaced above, so any `{{<` or `{{%` left
  # outside code is a shortcode the blog does not support.
  defp check_shortcodes!(node, text, ctx) do
    if String.contains?(text, ["{{<", "{{%"]) do
      raise ArgumentError,
            "#{location(ctx, shortcode_line(node, ctx))}: unsupported Hugo shortcode; only " <>
              ~s({{< youtube ID >}} and {{< video "/img/<file>.mp4" >}}, each alone on its own ) <>
              "line, are supported"
    end

    node
  end

  defp shortcode_line(%{sourcepos: %MDEx.Sourcepos{start: {first, _}, end: {last, _}}}, ctx) do
    Enum.find(first..last//1, first, fn line ->
      String.contains?(raw_line(ctx, line), ["{{<", "{{%"])
    end)
  end

  # The text and raw HTML of a block's inline content, leaving out inline
  # code, so `{{<x>}}` (split into text and an HTML node) is still seen.
  defp inline_source(%MDEx.Code{}), do: ""
  defp inline_source(%MDEx.Text{literal: literal}), do: literal
  defp inline_source(%MDEx.HtmlInline{literal: literal}), do: literal

  defp inline_source(%{nodes: nodes}) when is_list(nodes),
    do: Enum.map_join(nodes, &inline_source/1)

  defp inline_source(_node), do: ""

  defp raw_line(ctx, line), do: Enum.at(ctx.lines, line - 1, "")

  defp location(ctx, line), do: "#{ctx.path}:#{line + ctx.line_offset}"

  defp link_url!(url, path) do
    cond do
      allowed_scheme?(url) -> url
      name = post_name(url) -> post_url(name)
      true -> raise ArgumentError, "#{path}: link #{inspect(url)} is not http(s) or mailto"
    end
  end

  defp post_name(url) do
    case Regex.run(~r{\A/post/([a-z0-9_-]+)/?\z}, url, capture: :all_but_first) do
      [name] -> name
      nil -> nil
    end
  end

  defp post_url(name) do
    slug = String.replace(name, "_", "-")

    if slug in @unmigrated_posts,
      do: "#{@hugo_site}/post/#{name}/",
      else: "/blog/" <> slug
  end

  defp allowed_scheme?(url) do
    case URI.parse(url) do
      %URI{scheme: scheme} when is_binary(scheme) -> String.downcase(scheme) in @link_schemes
      _uri -> false
    end
  end

  defp image_url!(image, url, path, image_root) do
    file = image_file!(url, path)

    # The file name matched a strict pattern with no directory part above.
    unless image_root |> Path.join(file) |> File.regular?() do
      raise ArgumentError,
            "#{path}: image #{inspect(url)} is missing from priv/static/images/blog/"
    end

    if image |> plain_text() |> String.trim() == "" do
      raise ArgumentError, "#{path}: image #{inspect(url)} has no alt text"
    end

    "/images/blog/" <> file
  end

  defp image_file!(url, path) do
    case Regex.run(~r{\A/img/([A-Za-z0-9_-]+\.(?:png|jpe?g|gif|webp))\z}, url,
           capture: :all_but_first
         ) do
      [file] ->
        file

      nil ->
        raise ArgumentError,
              "#{path}: image #{inspect(url)} is not a local /img/ image; only images served by this site are allowed"
    end
  end

  defp plain_text(%{literal: literal}) when is_binary(literal), do: literal
  defp plain_text(%{nodes: nodes}) when is_list(nodes), do: Enum.map_join(nodes, &plain_text/1)
  defp plain_text(_node), do: ""
end
