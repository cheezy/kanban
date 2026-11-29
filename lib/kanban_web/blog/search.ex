defmodule KanbanWeb.Blog.Search do
  @moduledoc """
  Searching the blog's posts (W2958).

  `plain_text/1` turns a post's rendered HTML into the plain text that
  `KanbanWeb.Blog.Loader` stores in the post's `:text` field at compile time.
  `index/1` normalises every post's searchable text once, also at compile
  time, and `run/2` matches a query against that index per request. They live
  in their own module because `KanbanWeb.Blog` cannot call its own functions
  while it compiles.

  A query is never compiled into a `Regex` and never rendered raw: each word
  is normalised the same way as the posts (`normalize/1`) and matched with
  `String.contains?/2`, so `.*`, `(` or `[` are plain text. `query/1` caps it
  at 100 characters and 10 words so one request cannot be made expensive.
  """

  @max_length 100
  @max_words 10

  @typedoc """
  A post's slug with its normalised title, its description and tags, and all
  of its text. The index holds slugs rather than posts so the compiled module
  does not carry a second copy of every post's HTML.
  """
  @type entry :: {String.t(), %{title: String.t(), meta: String.t(), all: String.t()}}

  @doc """
  The plain text of a post's rendered HTML: every tag dropped, the entities
  decoded and the whitespace collapsed, code blocks included. Label markers
  (`<stride-t:KEY>`, see `KanbanWeb.Blog.Shortcodes`) go first, because some
  sit inside attribute values.

  It runs at compile time over HTML rendered from committed markdown, whose
  raw HTML is escaped, never over request input.
  """
  @spec plain_text(String.t()) :: String.t()
  def plain_text(html) when is_binary(html) do
    html
    |> String.replace(~r/<stride-t:[a-z-]+>/, " ")
    |> String.replace(~r/<[^>]*>/, " ")
    |> decode_entities()
    |> String.split()
    |> Enum.join(" ")
  end

  # One pass, so "&amp;lt;" decodes to the literal text "&lt;".
  defp decode_entities(text) do
    Regex.replace(~r/&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[A-Za-z]+);/, text, &entity/2)
  end

  defp entity(_match, "amp"), do: "&"
  defp entity(_match, "lt"), do: "<"
  defp entity(_match, "gt"), do: ">"
  defp entity(_match, "quot"), do: "\""
  defp entity(_match, "apos"), do: "'"
  defp entity(_match, "nbsp"), do: " "
  defp entity(match, "#x" <> hex), do: codepoint(match, Integer.parse(hex, 16))
  defp entity(match, "#X" <> hex), do: codepoint(match, Integer.parse(hex, 16))
  defp entity(match, "#" <> decimal), do: codepoint(match, Integer.parse(decimal))
  defp entity(match, _name), do: match

  # Only printable codepoints decode; a control character or a surrogate
  # stays as its entity text.
  defp codepoint(_match, {code, ""}) when code in 0x20..0xD7FF or code in 0xE000..0x10FFFF,
    do: <<code::utf8>>

  defp codepoint(match, _other), do: match

  @doc """
  Folds `text` for matching: decomposed with `:unicode` NFD, its combining
  marks dropped, and lowercased, so `Café` and `cafe` are the same.
  """
  @spec normalize(String.t()) :: String.t()
  def normalize(text) when is_binary(text) do
    text
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.downcase()
  end

  @doc """
  The query a request asked for, as shown and searched: at most
  #{@max_length} characters and #{@max_words} words, whitespace collapsed.
  A blank query, or a value that is not a valid string (such as `?q[]=x`), is
  `nil`, which is the normal index. Anything longer is truncated, never
  rejected.
  """
  @spec query(term()) :: String.t() | nil
  def query(term) when is_binary(term) do
    if String.valid?(term) do
      term
      |> String.slice(0, @max_length)
      |> String.split()
      |> Enum.take(@max_words)
      |> Enum.join(" ")
      |> blank_to_nil()
    end
  end

  def query(_term), do: nil

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(query), do: query

  @doc """
  Each post's slug with its normalised searchable text: the title alone, the
  description with the tags, and everything together with the post's `:text`.
  """
  @spec index([map()]) :: [entry()]
  def index(posts) do
    Enum.map(posts, fn post ->
      {post.slug,
       %{
         title: normalize(post.title),
         meta: normalize(Enum.join([post.description | post.tags], "\n")),
         all:
           normalize(Enum.join([post.title, post.description | post.tags] ++ [post.text], "\n"))
       }}
    end)
  end

  @doc """
  The slugs of the posts in `index` containing every word of `query`, in
  their title, description, tags or text. Posts with a word in the title come
  first, then those with one in the description or tags, then body-only
  matches; within a rank they keep the index's order, newest first. A query
  with no words matches every post.
  """
  @spec run([entry()], String.t()) :: [String.t()]
  def run(index, query) when is_binary(query) do
    words = query |> normalize() |> String.split() |> Enum.uniq()

    index
    |> Enum.filter(&matches_all?(&1, words))
    |> Enum.sort_by(&rank(&1, words))
    |> Enum.map(&elem(&1, 0))
  end

  defp matches_all?({_slug, fields}, words),
    do: Enum.all?(words, &String.contains?(fields.all, &1))

  # Every post ranks 2 for a query with no words, so the stable sort keeps
  # the index's order.
  defp rank(_entry, []), do: 2

  defp rank({_slug, fields}, words) do
    cond do
      Enum.any?(words, &String.contains?(fields.title, &1)) -> 0
      Enum.any?(words, &String.contains?(fields.meta, &1)) -> 1
      true -> 2
    end
  end
end
