defmodule Kanban.Imports.Text.Adf do
  @moduledoc """
  Converts an Atlassian document (the format of Jira descriptions and
  comments) to Markdown-flavoured plain text
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, Appendix B and sections 14.1 and
  14.3).

  `to_text/1` returns the text. `convert/2` returns it with the counts the run
  report lists under *repaired*: `unknown_nodes` (nodes Appendix B does not
  name, whose text is kept), `macros` (extensions written as
  `[macro: <key>]`) and `unmatched_media` (media nodes with no file name to
  match, written `[image] (attached)` or `[file] (attached)`).

  The text is not escaped, because Stride shows plain text: a line starting
  with `#`, `-` or `>`, a `|` in a table cell or a `]` in link text is written
  as it is. Blocks are separated by a blank line, list items by a newline, and
  nested lists are indented two spaces per level. A code block's fence is one
  backtick longer than the longest run of backticks in its code, and at least
  three. Every panel, whatever its type, is quoted after `**Note:**`, as
  Appendix B says. A table of more than ten columns is one line per row, and so
  is a table whose merged cells, repeated, would make its text larger than
  `Kanban.Imports.Text.Adf.Table` allows, so untrusted spans cannot inflate a
  small document; its cells are then written once each. A known node missing
  the attribute its text needs (a mention's name, a card's URL, a date's
  timestamp), and any node inside a code block other than text and line
  breaks, is treated as an unknown node. A subtree nested more than 100 nodes
  deep is written as its text joined by spaces and counted as one unknown
  node, because every level of a list or quote re-prefixes the lines below it.

  Media nodes are matched by their `alt`, which is the attachment's file
  name. The `:media` option maps a file name to `:attached`, written
  `[image: <name>] (attached)`, or to `{:link, jira_url}`, written
  `[image: <name>](<jira_url>)`; a name missing from the map is unmatched.
  Without the option, every named file is written as attached.

  The output is valid UTF-8 with no NUL bytes, which the database cannot
  hold. Nothing here raises on a malformed document, logs, fetches a URL, turns
  a value into an atom or produces HTML: the document is untrusted Jira text.
  """

  alias Kanban.Imports.Text.Adf.Inline
  alias Kanban.Imports.Text.Adf.Media
  alias Kanban.Imports.Text.Adf.Nodes
  alias Kanban.Imports.Text.Adf.Table

  @type counts :: %{
          unknown_nodes: non_neg_integer(),
          unmatched_media: non_neg_integer(),
          macros: non_neg_integer()
        }
  @type media_entry :: :attached | {:link, String.t()}
  @type option :: {:media, %{optional(String.t()) => media_entry()} | nil}

  @max_colspan 64
  @max_list_start 1_000_000_000

  @doc """
  Converts a document to text.

      iex> Kanban.Imports.Text.Adf.to_text(%{
      ...>   "type" => "doc",
      ...>   "content" => [%{"type" => "paragraph", "content" => [%{"type" => "text", "text" => "Hi"}]}]
      ...> })
      "Hi"
  """
  @spec to_text(term()) :: String.t()
  def to_text(document) do
    {text, _counts} = convert(document)
    text
  end

  @doc """
  Converts a document to text and counts what it repaired. See the module
  documentation for the `:media` option.
  """
  @spec convert(term(), [option()]) :: {String.t(), counts()}
  def convert(document, opts \\ []) do
    opts = Keyword.validate!(opts, media: nil)
    {text, counts} = root(document, %{media: opts[:media], depth: 0})

    text =
      text
      |> Nodes.clean()
      |> String.trim_trailing()

    {text, counts}
  end

  defp root(nil, _ctx), do: {"", Nodes.zero()}
  defp root(text, _ctx) when is_binary(text), do: {text, Nodes.zero()}

  defp root(%{"type" => "doc"} = doc, ctx),
    do: joined(Nodes.content(doc), "\n\n", ctx, Nodes.zero())

  defp root(%{} = node, ctx), do: joined([node], "\n\n", ctx, Nodes.zero())
  defp root(_other, _ctx), do: {"", Nodes.bump(Nodes.zero(), :unknown_nodes)}

  defp joined(nodes, separator, ctx, acc) do
    {parts, acc} = blocks(nodes, ctx, acc)
    {Enum.join(parts, separator), acc}
  end

  # A run of inline nodes outside a paragraph is written as one.
  defp blocks(nodes, ctx, acc) do
    {parts, acc} =
      nodes
      |> Enum.chunk_by(&Inline.inline?/1)
      |> Enum.flat_map_reduce(acc, &chunk(&1, ctx, &2))

    {Enum.reject(parts, &blank?/1), acc}
  end

  defp chunk([first | _rest] = nodes, ctx, acc) do
    if Inline.inline?(first) do
      {text, acc} = Inline.render(nodes, ctx, acc)
      {[text], acc}
    else
      Enum.map_reduce(nodes, acc, &block(&1, ctx, &2))
    end
  end

  defp blank?(nil), do: true
  defp blank?(text), do: String.trim(text) == ""

  defp block(node, ctx, acc) do
    Nodes.descend(node, ctx, acc, &render_block(Nodes.type(node), node, &1, acc))
  end

  defp render_block("paragraph", node, ctx, acc), do: inline_text(node, ctx, acc)

  defp render_block("heading", node, ctx, acc) do
    {text, acc} = inline_text(node, ctx, acc)
    hashes = node |> Nodes.attr("level") |> heading_level() |> then(&String.duplicate("#", &1))
    {"#{hashes} #{text}", acc}
  end

  defp render_block("bulletList", node, ctx, acc), do: list(node, fn _index -> "- " end, ctx, acc)

  defp render_block("orderedList", node, ctx, acc) do
    start = node |> Nodes.attr("order") |> list_start()
    list(node, fn index -> "#{start + index}. " end, ctx, acc)
  end

  defp render_block("listItem", node, ctx, acc), do: item(node, "- ", ctx, acc)
  defp render_block("taskList", node, ctx, acc), do: list(node, fn _index -> "- " end, ctx, acc)
  defp render_block("taskItem", node, ctx, acc), do: item(node, task_marker(node), ctx, acc)

  defp render_block("decisionList", node, ctx, acc),
    do: list(node, fn _index -> "- " end, ctx, acc)

  defp render_block("decisionItem", node, ctx, acc), do: item(node, "- Decision: ", ctx, acc)
  defp render_block("codeBlock", node, ctx, acc), do: code_block(node, ctx, acc)

  defp render_block("blockquote", node, ctx, acc) do
    {text, acc} = joined(Nodes.content(node), "\n\n", ctx, acc)
    {Nodes.prefix_lines(text, "> ", "> "), acc}
  end

  defp render_block("panel", node, ctx, acc) do
    {text, acc} = joined(Nodes.content(node), "\n\n", ctx, acc)
    quoted = "**Note:** #{text}" |> String.trim_trailing() |> Nodes.prefix_lines("> ", "> ")
    {quoted, acc}
  end

  defp render_block(type, node, ctx, acc)
       when type in ~w(layoutSection layoutColumn bodiedExtension) do
    joined(Nodes.content(node), "\n\n", ctx, acc)
  end

  defp render_block("extension", node, _ctx, acc), do: Inline.macro(node, acc)
  defp render_block("placeholder", _node, _ctx, acc), do: {nil, acc}
  defp render_block("rule", _node, _ctx, acc), do: {"---", acc}
  defp render_block("table", node, ctx, acc), do: table(node, ctx, acc)

  defp render_block(type, node, ctx, acc) when type in ~w(blockCard embedCard),
    do: Inline.card(node, ctx, acc)

  defp render_block(type, node, ctx, acc) when type in ~w(mediaSingle mediaGroup) do
    {lines, acc} =
      node
      |> Nodes.content()
      |> Enum.map_reduce(acc, &media_child(&1, type, ctx, &2))

    {Enum.join(lines, "\n"), acc}
  end

  defp render_block("media", node, ctx, acc), do: Media.render(node, nil, ctx, acc)

  defp render_block(type, node, ctx, acc) when type in ~w(expand nestedExpand) do
    title = node |> Nodes.string_attr("title") |> bold()
    {parts, acc} = blocks(Nodes.content(node), ctx, acc)
    {[title | parts] |> Enum.reject(&is_nil/1) |> Enum.join("\n\n"), acc}
  end

  defp render_block(_unknown, node, ctx, acc) do
    case joined(Nodes.content(node), "\n\n", ctx, Nodes.bump(acc, :unknown_nodes)) do
      {"", acc} -> {Nodes.string_attr(node, "text"), acc}
      result -> result
    end
  end

  # Trailing spaces are dropped, since two of them mean a line break in
  # Markdown.
  defp inline_text(node, ctx, acc) do
    {text, acc} =
      node
      |> Nodes.content()
      |> Inline.render(ctx, acc)

    {String.trim_trailing(text), acc}
  end

  defp heading_level(level) when is_integer(level), do: level |> max(1) |> min(6)
  defp heading_level(_level), do: 1

  defp list_start(order) when is_integer(order) and order >= 0, do: min(order, @max_list_start)
  defp list_start(_order), do: 1

  # A list's children are its items; any other child (a nested task or
  # decision list) is indented under the item before it.
  defp list(node, marker, ctx, acc) do
    {lines, acc} =
      node
      |> Nodes.content()
      |> Enum.with_index()
      |> Enum.map_reduce(acc, fn {child, index}, acc ->
        list_child(child, marker, index, ctx, acc)
      end)

    {lines |> Enum.reject(&is_nil/1) |> Enum.join("\n"), acc}
  end

  defp list_child(child, marker, index, ctx, acc) do
    case Nodes.type(child) do
      "listItem" ->
        item(child, marker.(index), ctx, acc)

      "taskItem" ->
        item(child, task_marker(child), ctx, acc)

      "decisionItem" ->
        item(child, "- Decision: ", ctx, acc)

      _nested ->
        {text, acc} = joined([child], "\n", ctx, acc)
        {Nodes.prefix_lines(text, "  ", "  "), acc}
    end
  end

  defp item(node, marker, ctx, acc) do
    {text, acc} = joined(Nodes.content(node), "\n", ctx, acc)
    {Nodes.prefix_lines(text, marker, "  "), acc}
  end

  defp task_marker(node) do
    if Nodes.attr(node, "state") == "DONE", do: "- [x] ", else: "- [ ] "
  end

  defp code_block(node, ctx, acc) do
    {parts, acc} =
      node
      |> Nodes.content()
      |> Enum.map_reduce(acc, &code_text(&1, ctx, &2))

    code = parts |> Enum.join() |> String.replace_suffix("\n", "")
    fence = Nodes.backtick_fence(code, 3)
    language = code_language(node)

    case code do
      "" -> {"#{fence}#{language}\n#{fence}", acc}
      code -> {"#{fence}#{language}\n#{code}\n#{fence}", acc}
    end
  end

  # Marks are ignored inside code. Any other child keeps its text and is
  # counted as unknown.
  defp code_text(%{"type" => "text", "text" => text}, _ctx, acc) when is_binary(text),
    do: {Nodes.clean(text), acc}

  defp code_text(%{"type" => "hardBreak"}, _ctx, acc), do: {"\n", acc}
  defp code_text(node, ctx, acc), do: Inline.unknown(node, ctx, acc)

  # The language goes on the fence line, so only characters that cannot end
  # the fence or the line are kept.
  defp code_language(node) do
    case Nodes.string_attr(node, "language") do
      nil -> ""
      language -> String.replace(language, ~r/[^A-Za-z0-9_+#.-]/, "")
    end
  end

  defp bold(nil), do: nil
  defp bold(title), do: "**#{title}**"

  defp media_child(child, parent, ctx, acc) do
    if Nodes.type(child) == "media" do
      Media.render(child, parent, ctx, acc)
    else
      joined([child], "\n", ctx, acc)
    end
  end

  defp table(node, ctx, acc) do
    rows = Nodes.content(node)
    count = length(rows)

    {cells, acc} =
      rows
      |> Enum.with_index()
      |> Enum.map_reduce(acc, fn {row, index}, acc -> table_row(row, count - index, ctx, acc) end)

    {Table.render(cells), acc}
  end

  defp table_row(row, rows_left, ctx, acc) do
    cells = if Nodes.type(row) == "tableRow", do: Nodes.content(row), else: [row]
    Enum.map_reduce(cells, acc, &table_cell(&1, rows_left, ctx, &2))
  end

  defp table_cell(cell, rows_left, ctx, acc) do
    nodes =
      if Nodes.type(cell) in ~w(tableCell tableHeader), do: Nodes.content(cell), else: [cell]

    {text, acc} = joined(nodes, " ", ctx, acc)

    {%{
       text: Nodes.one_line(text),
       colspan: cell |> Nodes.attr("colspan") |> span(@max_colspan),
       rowspan: cell |> Nodes.attr("rowspan") |> span(rows_left)
     }, acc}
  end

  defp span(value, max) when is_integer(value) and value > 1, do: min(value, max)
  defp span(_value, _max), do: 1
end
