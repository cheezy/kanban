defmodule Kanban.Imports.Rewrite.SourceIds do
  @moduledoc """
  Content-derived source ids for the lines and paragraphs of one issue in a
  rewrite bundle (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 6A.5 and
  decision 22). The coverage map cites these ids, so they must survive edits
  elsewhere in the issue.

  Each acceptance-criteria line, checklist item, description paragraph and
  comment paragraph gets an id made of a prefix (`ac:`, `checklist:`, `para:`
  or `comment:<comment id>:`) and the first 12 hex characters of the SHA-256
  of its normalised text (`normalise/1`: Unicode NFC, whitespace collapsed,
  trimmed, lowercased). The id never depends on where the text sits, so it
  stays the same when other lines are added, removed or moved before it, and
  changes only when its own text changes. When the same normalised text
  repeats under the same prefix in one issue, the first occurrence keeps the
  plain id and the later ones get `-2`, `-3` and so on.

  Prose is split into paragraphs on blank lines (`paragraphs/1`), the block
  separator `Kanban.Imports.Text.Adf` writes. A line or paragraph that
  normalises to nothing gets no id.

  SourceIds is a pure function over strings. Issue text is untrusted Jira
  text: it is hashed and compared, never turned into an atom.
  """

  alias Kanban.Imports.Rewrite

  @id_hex_length 12

  @typedoc "A source id, such as `ac:3f9a1c2b7d0e` or `comment:10231:7be2d4c0a913-2`."
  @type id :: String.t()

  @typedoc "One cited line or paragraph: its id and its text as it appears, trimmed."
  @type entry :: %{id: id(), text: String.t()}

  @typedoc "A comment of the issue: its Jira comment id and its body."
  @type comment :: %{id: String.t() | non_neg_integer(), body: String.t() | nil}

  @typedoc "The text of one issue. Every key is optional."
  @type issue :: %{
          optional(:acceptance_criteria) => [String.t()],
          optional(:checklist) => [String.t()],
          optional(:description) => String.t() | nil,
          optional(:comments) => [comment()]
        }

  @doc """
  The ids of every line and paragraph of `issue`, in order: acceptance
  criteria, checklist items, description paragraphs, then each comment's
  paragraphs. Repeats of the same id within the issue are numbered.

      iex> [%{id: "ac:" <> _, text: "Users can export"}, %{id: second}, %{id: third}] =
      ...>   SourceIds.for_issue(%{acceptance_criteria: ["Users can export", "Done", "done"]})
      iex> third == second <> "-2"
      true
  """
  @spec for_issue(issue()) :: [entry()]
  def for_issue(issue) when is_map(issue) do
    issue
    |> sources()
    |> Enum.reject(fn {_prefix, text} -> normalise(text) == "" end)
    |> Enum.map(fn {prefix, text} -> {base_id(prefix, text), String.trim(text)} end)
    |> number_repeats()
  end

  @doc """
  The id of `text` under `prefix`, before any repeat number.

      iex> SourceIds.base_id("ac:", "  Users  CAN export ") == SourceIds.base_id("ac:", "users can export")
      true
  """
  @spec base_id(String.t(), String.t()) :: id()
  def base_id(prefix, text) when is_binary(prefix) and is_binary(text) do
    hash = text |> normalise() |> Rewrite.sha256_hex()
    prefix <> binary_part(hash, 0, @id_hex_length)
  end

  @doc """
  The normalised form of `text` that ids are hashed from: Unicode NFC,
  every run of whitespace collapsed to one space, trimmed and lowercased.

      iex> SourceIds.normalise("  Ship\\n  IT ")
      "ship it"
  """
  @spec normalise(String.t()) :: String.t()
  def normalise(text) when is_binary(text) do
    text
    |> String.normalize(:nfc)
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.downcase()
  end

  @doc """
  The paragraphs of prose `text`, split on blank lines, each trimmed, with
  empty ones dropped. `nil` has none.

      iex> SourceIds.paragraphs("One\\n \\nTwo\\nstill two\\n")
      ["One", "Two\\nstill two"]
  """
  @spec paragraphs(String.t() | nil) :: [String.t()]
  def paragraphs(nil), do: []

  def paragraphs(text) when is_binary(text) do
    text
    |> String.split(~r/\r?\n\s*\n/u)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(normalise(&1) == ""))
  end

  # Every line and paragraph of the issue as {prefix, text}, in id order.
  defp sources(issue) do
    acceptance_criteria = issue |> Map.get(:acceptance_criteria, []) |> tagged("ac:")
    checklist = issue |> Map.get(:checklist, []) |> tagged("checklist:")
    description = issue |> Map.get(:description) |> prose("para:")
    comments = issue |> Map.get(:comments, []) |> Enum.flat_map(&comment_prose/1)

    acceptance_criteria ++ checklist ++ description ++ comments
  end

  defp comment_prose(%{id: comment_id, body: body})
       when is_binary(comment_id) or is_integer(comment_id) do
    prose(body, "comment:#{comment_id}:")
  end

  defp prose(text, prefix), do: text |> paragraphs() |> tagged(prefix)

  defp tagged(texts, prefix), do: Enum.map(texts, &{prefix, &1})

  defp number_repeats(pairs) do
    {entries, _seen} =
      Enum.map_reduce(pairs, %{}, fn {id, text}, seen ->
        count = Map.get(seen, id, 0) + 1
        {%{id: numbered(id, count), text: text}, Map.put(seen, id, count)}
      end)

    entries
  end

  defp numbered(id, 1), do: id
  defp numbered(id, count), do: "#{id}-#{count}"
end
