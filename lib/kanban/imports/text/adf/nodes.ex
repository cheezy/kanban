defmodule Kanban.Imports.Text.Adf.Nodes do
  @moduledoc false
  # Shared helpers for reading Atlassian document format nodes, which are
  # decoded JSON with string keys. Nothing here raises on a malformed node:
  # a missing or wrongly typed field reads as `nil` or `[]`.

  @zero %{unknown_nodes: 0, unmatched_media: 0, macros: 0}

  # Each level of a list, quote or panel prefixes every line below it, so the
  # cost grows with depth times size. Past this many nested nodes a subtree is
  # written by `flat/2` instead, keeping the work linear in the document.
  @max_depth 100

  @doc "How deep nodes may nest before their subtree is written flat."
  @spec max_depth() :: pos_integer()
  def max_depth, do: @max_depth

  @doc """
  Renders `node` with `render` one level deeper, or flat once the context is
  at `max_depth/0`.
  """
  @spec descend(term(), map(), map(), (map() -> {String.t() | nil, map()})) ::
          {String.t() | nil, map()}
  def descend(node, %{depth: depth}, acc, _render) when depth >= @max_depth, do: flat(node, acc)
  def descend(_node, %{depth: depth} = ctx, _acc, render), do: render.(%{ctx | depth: depth + 1})

  @doc "The counts every conversion starts from."
  @spec zero() :: Kanban.Imports.Text.Adf.counts()
  def zero, do: @zero

  @doc "Adds one to a count."
  @spec bump(map(), atom()) :: map()
  def bump(acc, key), do: Map.update!(acc, key, &(&1 + 1))

  @doc "The node's type when it is a string, else `nil`."
  @spec type(term()) :: String.t() | nil
  def type(%{"type" => type}) when is_binary(type), do: type
  def type(_node), do: nil

  @doc "The node's child list, or `[]` when it has none or it is not a list."
  @spec content(term()) :: list()
  def content(%{"content" => content}) when is_list(content), do: content
  def content(_node), do: []

  @doc "The raw value of one attribute, or `nil`."
  @spec attr(term(), String.t()) :: term()
  def attr(%{"attrs" => %{} = attrs}, key), do: Map.get(attrs, key)
  def attr(_node, _key), do: nil

  @doc """
  A string attribute, cleaned and folded onto one line, or `nil` when it is
  missing, not a string or blank.
  """
  @spec string_attr(term(), String.t()) :: String.t() | nil
  def string_attr(node, key) do
    node
    |> attr(key)
    |> present_line()
  end

  defp present_line(value) when is_binary(value) do
    line =
      value
      |> clean()
      |> one_line()

    if String.trim(line) == "", do: nil, else: line
  end

  defp present_line(_value), do: nil

  @doc """
  A subtree nested past the depth limit: the text of its `text` nodes joined
  by spaces, collected in one pass, and counted under `unknown_nodes`.
  """
  @spec flat(term(), map()) :: {String.t(), map()}
  def flat(node, acc) do
    text =
      node
      |> collect_text([])
      |> Enum.reverse()
      |> Enum.join(" ")

    {text, bump(acc, :unknown_nodes)}
  end

  defp collect_text(%{"type" => "text", "text" => text}, found) when is_binary(text),
    do: [clean(text) | found]

  defp collect_text(node, found) do
    node
    |> content()
    |> Enum.reduce(found, &collect_text/2)
  end

  @doc "Removes invalid UTF-8 and NUL bytes, which the database cannot hold."
  @spec clean(String.t()) :: String.t()
  def clean(text) when is_binary(text) do
    text
    |> String.replace_invalid("")
    |> String.replace(<<0>>, "")
  end

  @doc "Folds line breaks into spaces."
  @spec one_line(String.t()) :: String.t()
  def one_line(text), do: String.replace(text, ["\r\n", "\r", "\n"], " ")

  @doc """
  Prefixes the first line of `text` with `first` and every other line with
  `rest`. A blank line gets the prefix without its trailing spaces, so a
  quoted blank line is `>` and an indented one is empty.
  """
  @spec prefix_lines(String.t(), String.t(), String.t()) :: String.t()
  def prefix_lines(text, first, rest) do
    [head | tail] = String.split(text, "\n")

    [prefix_line(head, first) | Enum.map(tail, &prefix_line(&1, rest))]
    |> Enum.join("\n")
  end

  defp prefix_line("", prefix), do: String.trim_trailing(prefix)
  defp prefix_line(line, prefix), do: prefix <> line

  @doc """
  A run of backticks one longer than the longest run inside `text`, and at
  least `min` long, so the text can never close its own fence.
  """
  @spec backtick_fence(String.t(), pos_integer()) :: String.t()
  def backtick_fence(text, min) do
    longest =
      ~r/`+/
      |> Regex.scan(text)
      |> Enum.map(fn [run] -> byte_size(run) end)
      |> Enum.max(fn -> 0 end)

    String.duplicate("`", max(min, longest + 1))
  end
end
