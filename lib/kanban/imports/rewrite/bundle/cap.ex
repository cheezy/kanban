defmodule Kanban.Imports.Rewrite.Bundle.Cap do
  @moduledoc """
  The 64 KB cap on each item of a rewrite bundle
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 12 and 17). An item is
  capped on its own and never split: the bundle stays one document with one
  hash, and splitting a large epic into chunks for the agent is the import
  plugin's job (section 6A.5).

  Cutting serialised JSON at a byte offset would leave invalid JSON, so an
  item over the cap loses whole entries instead, in this order, until it
  fits: its status transitions, oldest first; then its custom fields,
  largest first; then its comments, oldest first. The entry records what was
  dropped (a count of transitions and the ids of the fields and comments,
  never their text) and is flagged as truncated. The title, description and
  the other fixed parts are never dropped, so an item whose fixed parts are
  over the cap on their own stays over it.
  """

  alias Kanban.Imports.Rewrite.Bundle.Entry

  @cap_bytes 65_536

  @doc "The cap on one encoded item, in bytes."
  @spec cap_bytes() :: pos_integer()
  def cap_bytes, do: @cap_bytes

  @doc "The length in bytes of `entry` encoded as JSON."
  @spec encoded_size(Entry.t()) :: non_neg_integer()
  def encoded_size(entry), do: entry |> Entry.to_json() |> json_size()

  @doc """
  `entry` with whole parts dropped until its encoded size is at most `cap`
  bytes, or with every droppable part dropped when that is not enough. An
  entry already within the cap comes back unchanged.
  """
  @spec fit(Entry.t(), pos_integer()) :: Entry.t()
  def fit(entry, cap \\ @cap_bytes) when is_integer(cap) and cap > 0 do
    case encoded_size(entry) do
      size when size <= cap -> entry
      size -> drop(entry, candidates(entry), size - cap, cap)
    end
  end

  # Drops a batch of candidates whose sizes add up to the excess, then checks
  # again: what the entry records as dropped grows it a little.
  defp drop(entry, [], _excess, _cap), do: entry

  defp drop(entry, candidates, excess, cap) do
    {batch, rest} = take_enough(candidates, excess)
    entry = Enum.reduce(batch, entry, &remove/2)

    case encoded_size(entry) do
      size when size <= cap -> entry
      size -> drop(entry, rest, size - cap, cap)
    end
  end

  # The shortest run of candidates, from the front, whose sizes add up to at
  # least `excess`, and the rest.
  defp take_enough(candidates, excess) do
    short =
      candidates
      |> Enum.map(& &1.bytes)
      |> Enum.scan(&+/2)
      |> Enum.count(&(&1 < excess))

    Enum.split(candidates, short + 1)
  end

  # Every droppable part, in the order it is dropped.
  defp candidates(entry) do
    oldest_first(entry, :transitions) ++
      largest_first(entry, :fields) ++ oldest_first(entry, :comments)
  end

  defp oldest_first(entry, collection) do
    entry
    |> Map.fetch!(collection)
    |> Enum.with_index()
    |> Enum.sort_by(fn {part, index} -> {time_order(part.at), index} end)
    |> Enum.map(fn {part, _index} -> candidate(collection, part) end)
  end

  defp largest_first(entry, collection) do
    entry
    |> Map.fetch!(collection)
    |> Enum.map(&candidate(collection, &1))
    |> Enum.sort_by(&{-&1.bytes, &1.ref})
  end

  # A part with no time counts as the oldest.
  defp time_order(%DateTime{} = at), do: {1, DateTime.to_unix(at, :microsecond)}
  defp time_order(_at), do: {0, 0}

  # The bytes a part takes in its list: its JSON and the comma before it.
  defp candidate(collection, part),
    do: %{collection: collection, ref: part.ref, bytes: json_size(part.json) + 1}

  defp remove(%{collection: collection, ref: ref}, entry) do
    entry
    |> Map.update!(collection, fn parts -> Enum.reject(parts, &(&1.ref == ref)) end)
    |> Map.update!(:dropped, &record(&1, collection, ref))
  end

  defp record(dropped, :transitions, _ref), do: Map.update!(dropped, :transitions, &(&1 + 1))
  defp record(dropped, collection, ref), do: Map.update!(dropped, collection, &(&1 ++ [ref]))

  defp json_size(json), do: json |> Jason.encode_to_iodata!() |> IO.iodata_length()
end
